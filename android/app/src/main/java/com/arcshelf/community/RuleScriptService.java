package com.arcshelf.community;

import android.app.Service;
import android.content.Intent;
import android.os.*;
import org.json.JSONObject;
import org.jsoup.Jsoup;
import org.jsoup.nodes.Element;
import org.mozilla.javascript.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;

/** Private isolated-UID process. No network, file, Android or Java bridge is exposed. */
public final class RuleScriptService extends Service {
    static final String DESCRIPTOR = "com.arcshelf.community.RuleScript.v1";
    static final int LIMIT = 8 * 1024 * 1024;
    private final ThreadPoolExecutor worker = new ThreadPoolExecutor(1,1,20,TimeUnit.SECONDS,
            new ArrayBlockingQueue<>(4),new ThreadPoolExecutor.AbortPolicy());
    private final Binder binder = new Binder() {
        @Override protected boolean onTransact(int code, Parcel input, Parcel output, int flags) throws RemoteException {
            if (code == INTERFACE_TRANSACTION) { output.writeString(DESCRIPTOR); return true; }
            input.enforceInterface(DESCRIPTOR);
            if (Binder.getCallingUid() != getApplicationInfo().uid) throw new SecurityException("Private rule worker");
            if (code == 2) { android.os.Process.killProcess(android.os.Process.myPid()); return true; }
            if (code != 1) return super.onTransact(code,input,output,flags);
            ParcelFileDescriptor incoming = input.readParcelable(getClass().getClassLoader());
            if (incoming == null) throw new IllegalArgumentException("Missing rule pipe");
            try {
                ParcelFileDescriptor[] outgoing = ParcelFileDescriptor.createPipe();
                try { worker.execute(() -> {
                    try (InputStream stream = new ParcelFileDescriptor.AutoCloseInputStream(incoming);
                         OutputStream sink = new ParcelFileDescriptor.AutoCloseOutputStream(outgoing[1])) {
                        JSONObject response;
                        try { response = new JSONObject(evaluate(new JSONObject(read(stream)))); }
                        catch (Throwable error) {
                            response = new JSONObject();
                            Throwable cause = error;
                            for (int depth=0; depth<8 && cause.getCause()!=null && cause.getCause()!=cause; depth++) cause=cause.getCause();
                            String message = cause.getClass().getSimpleName() + ": " + Objects.toString(cause.getMessage(), "脚本执行失败");
                            response.put("ok",false).put("error",message.substring(0,Math.min(message.length(),300)));
                        }
                        byte[] bytes=response.toString().getBytes(StandardCharsets.UTF_8);
                        if (bytes.length > LIMIT) throw new IOException("Rule output exceeds 8 MiB");
                        sink.write(bytes);
                    } catch (Throwable ignored) { try { outgoing[1].closeWithError("Rule worker failed"); } catch (Exception closed) {} }
                }); } catch (RejectedExecutionException error) {
                    incoming.close(); outgoing[0].close(); outgoing[1].close(); throw new IllegalStateException("规则执行繁忙，请重试");
                }
                output.writeNoException(); output.writeParcelable(outgoing[0],Parcelable.PARCELABLE_WRITE_RETURN_VALUE);
                outgoing[0].close(); return true;
            } catch (IOException error) { throw new IllegalStateException(error); }
        }
    };
    @Override public IBinder onBind(Intent intent) { return binder; }
    @Override public void onDestroy() { worker.shutdownNow(); super.onDestroy(); }

    static String read(InputStream input) throws IOException {
        ByteArrayOutputStream bytes=new ByteArrayOutputStream(); byte[] buffer=new byte[16384]; int count;
        while((count=input.read(buffer))>=0) {
            if(bytes.size()+count>LIMIT) throw new IOException("Rule input exceeds 8 MiB");
            bytes.write(buffer,0,count);
        }
        return bytes.toString("UTF-8");
    }
    static String evaluate(JSONObject request) {
        String code=request.optString("script");
        if(code.length()>65536) throw new IllegalArgumentException("Script exceeds 64 KiB");
        final long deadline=System.nanoTime()+TimeUnit.SECONDS.toNanos(2);
        ContextFactory factory=new ContextFactory() {
            @Override protected Context makeContext() {
                Context context=super.makeContext();
                context.setLanguageVersion(Context.VERSION_ES6); context.setOptimizationLevel(-1);
                context.setMaximumInterpreterStackDepth(256); context.setInstructionObserverThreshold(10000);
                context.setClassShutter(name -> false);
                return context;
            }
            @Override protected void observeInstructionCount(Context context,int count) {
                if(Thread.currentThread().isInterrupted() || System.nanoTime()>deadline) throw new Error("规则脚本超过 2 秒执行时限");
            }
        };
        return factory.call(context -> {
            ScriptableObject scope=context.initSafeStandardObjects();
            String document=request.optString("result");
            for(String key:new String[]{"result","baseUrl","key"}) ScriptableObject.putProperty(scope,key,request.optString(key));
            ScriptableObject.putProperty(scope,"page",request.optInt("page",1));
            ScriptableObject.putProperty(scope,"source",context.newObject(scope));
            ScriptableObject bridge=(ScriptableObject)context.newObject(scope);
            function(bridge,"getString",args -> String.join("\n",select(document,args.length==0 ? "" : Context.toString(args[0]))));
            function(bridge,"getStringList",args -> {
                List<String> values=select(document,args.length==0 ? "" : Context.toString(args[0]));
                ScriptableObject array=(ScriptableObject)context.newArray(scope,values.toArray());
                function(array,"size",unused -> values.size());
                function(array,"get",index -> index.length==0 ? "" : values.get((int)Context.toNumber(index[0])));
                return array;
            });
            function(bridge,"base64Decode",args -> new String(android.util.Base64.decode(Context.toString(args[0]),android.util.Base64.DEFAULT),StandardCharsets.UTF_8));
            function(bridge,"base64Encode",args -> android.util.Base64.encodeToString(Context.toString(args[0]).getBytes(StandardCharsets.UTF_8),android.util.Base64.NO_WRAP));
            function(bridge,"log",args -> "");
            scope.defineProperty("java",bridge,ScriptableObject.READONLY|ScriptableObject.PERMANENT);
            Object result=context.evaluateString(scope,code,"user-rule",1,null);
            ScriptableObject.putProperty(scope,"__arcResult",result == Undefined.instance ? null : result);
            Object json=context.evaluateString(scope,"JSON.stringify({ok:true,value:__arcResult})","rule-output",1,null);
            return Context.toString(json);
        });
    }
    private interface Action { Object call(Object[] args); }
    private static void function(ScriptableObject object,String name,Action action) {
        object.defineProperty(name,new BaseFunction() {
            @Override public Object call(Context context,Scriptable scope,Scriptable self,Object[] args) { return action.call(args); }
        },ScriptableObject.READONLY|ScriptableObject.PERMANENT);
    }
    private static List<String> select(String document,String rawRule) {
        String rule=rawRule.replaceFirst("^@css:","").replaceFirst("^@@","");
        int at=rule.lastIndexOf('@');
        String attribute=at<0 ? "text" : rule.substring(at+1);
        String selector=at<0 ? rule : rule.substring(0,at);
        if(selector.isEmpty()) selector="body";
        List<String> values=new ArrayList<>();
        for(Element element:Jsoup.parse(document).select(selector)) {
            if(values.size()>=20000) throw new IllegalArgumentException("Too many selected elements");
            values.add(attribute.equals("text") ? element.text() : attribute.equals("html") ? element.html() : attribute.equals("outerHtml") ? element.outerHtml() : element.attr(attribute));
        }
        return values;
    }
}
