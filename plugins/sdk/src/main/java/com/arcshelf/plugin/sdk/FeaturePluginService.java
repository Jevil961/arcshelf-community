package com.arcshelf.plugin.sdk;

import android.content.Intent;
import android.os.IBinder;
import org.json.JSONObject;
import java.util.*;
import java.util.concurrent.*;

/** Feature API 1. Long work is polled through bounded, caller-owned jobs. */
public abstract class FeaturePluginService extends SourcePluginService {
    public static final String ACTION = "com.arcshelf.plugin.FEATURE_V1";
    private final ThreadPoolExecutor workers = new ThreadPoolExecutor(2,2,20,TimeUnit.SECONDS,new ArrayBlockingQueue<>(16),new ThreadPoolExecutor.AbortPolicy());
    private final ScheduledExecutorService deadlines = Executors.newSingleThreadScheduledExecutor();
    private final ConcurrentHashMap<String,Job> jobs = new ConcurrentHashMap<>();
    { workers.allowCoreThreadTimeOut(true); }
    @Override protected int maxRequestChars() { return 196608; }
    protected abstract JSONObject executeAction(String action, JSONObject parameters, JSONObject context, Progress progress) throws Exception;
    public interface Progress {
        void update(double value, String message) throws InterruptedException;
        void checkCancelled() throws InterruptedException;
    }
    private static final class Job {
        final int uid; final long created = System.currentTimeMillis();
        volatile String state="queued", message="等待执行"; volatile double progress=0;
        volatile JSONObject result; volatile FutureTask<Void> future; volatile ScheduledFuture<?> deadline;
        Job(int uid) {this.uid=uid;}
        synchronized JSONObject snapshot(String id) throws Exception {
            return new JSONObject().put("job_id",id).put("state",state).put("progress",progress).put("message",message).put("result",result);
        }
        synchronized void cancel() { if (state.equals("completed") || state.equals("failed") || state.equals("cancelled")) return; state="cancelled"; message="已取消"; if(future!=null) future.cancel(true); if(deadline!=null)deadline.cancel(false); }
    }
    @Override protected final Object executeRequest(String source, String method, JSONObject args) throws Exception {
        if (!"feature".equals(source) || args==null) throw new IllegalArgumentException("Unsupported feature request");
        final int uid=callingHostUid();
        final long now=System.currentTimeMillis();
        jobs.entrySet().removeIf(e -> {if(now-e.getValue().created>15*60*1000) {e.getValue().cancel();return true;}return false;});
        if ("start".equals(method)) {
            if(jobs.size()>=64) jobs.entrySet().removeIf(e -> Arrays.asList("completed","failed","cancelled").contains(e.getValue().state));
            if(jobs.size()>=64) throw new IllegalStateException("功能任务过多，请稍后重试");
            String action=args.getString("action");
            if(!action.matches("[a-z][a-z0-9_.-]{0,79}")) throw new IllegalArgumentException("Invalid action");
            String id=UUID.randomUUID().toString(); final Job job=new Job(uid);
            JSONObject parameters=args.optJSONObject("parameters"), context=args.optJSONObject("context");
            FutureTask<Void> task=new FutureTask<>(() -> {
                synchronized(job) {if(job.state.equals("cancelled")) return null;job.state="running";job.message="正在处理";}
                try {
                    JSONObject value=executeAction(action,parameters==null?new JSONObject():parameters,context==null?new JSONObject():context,new Progress(){
                        public void checkCancelled() throws InterruptedException {if(Thread.currentThread().isInterrupted() || job.state.equals("cancelled")) throw new InterruptedException("Cancelled");}
                        public void update(double value,String message) throws InterruptedException {checkCancelled();if(!Double.isFinite(value)||value<0||value>1) throw new IllegalArgumentException("Invalid progress");synchronized(job){if(!job.state.equals("running"))return;job.progress=value;job.message=message==null?"正在处理":message.substring(0,Math.min(message.length(),200));}}
                    });
                    if(value==null || value.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8).length>2*1024*1024) throw new IllegalArgumentException("功能结果过大");
                    synchronized(job) {if(!job.state.equals("cancelled")){job.result=value;job.progress=1;job.state="completed";job.message="完成";}}
                } catch(InterruptedException e) {job.cancel();Thread.currentThread().interrupt();}
                catch(Exception e) {synchronized(job){if(!job.state.equals("cancelled")){job.state="failed";job.message=e.getMessage()==null?"功能执行失败":e.getMessage().substring(0,Math.min(e.getMessage().length(),300));}}}
                if(job.deadline!=null)job.deadline.cancel(false);
                return null;
            });
            job.future=task;jobs.put(id,job);
            int timeout=args.optInt("timeout_seconds",60);
            if(timeout<10 || timeout>300) {jobs.remove(id);throw new IllegalArgumentException("Invalid timeout");}
            try{workers.execute(task);}catch(RejectedExecutionException e){jobs.remove(id);throw new IllegalStateException("功能插件繁忙，请稍后重试");}
            synchronized(job) {
                job.deadline=deadlines.schedule(job::cancel,timeout,TimeUnit.SECONDS);
                if(Arrays.asList("completed","failed","cancelled").contains(job.state))job.deadline.cancel(false);
            }
            return job.snapshot(id);
        }
        String id=args.getString("job_id");Job job=jobs.get(id);
        if(job==null || job.uid!=uid) throw new SecurityException("任务已失效，请重新运行");
        if("cancel".equals(method)) {job.cancel();return job.snapshot(id);}
        if("poll".equals(method)) return job.snapshot(id);
        throw new IllegalArgumentException("Unsupported feature operation");
    }
    @Override public IBinder onBind(Intent intent) { return ACTION.equals(intent.getAction())?super.onBind(new Intent(PluginWire.ACTION)):null; }
    @Override public void onDestroy() {for(Job job:jobs.values())job.cancel();jobs.clear();workers.shutdownNow();deadlines.shutdownNow();super.onDestroy();}
}
