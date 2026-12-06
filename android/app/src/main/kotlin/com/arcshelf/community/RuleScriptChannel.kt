package com.arcshelf.community

import android.content.*
import android.os.*
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.concurrent.*
import java.util.concurrent.atomic.AtomicBoolean

/** One bounded queue and a short-lived isolated worker; HTML never travels in Binder parcels. */
internal class RuleScriptChannel(context: Context, messenger: BinaryMessenger) {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "arcshelf/rule_script")
    private val tasks = ThreadPoolExecutor(1, 1, 20, TimeUnit.SECONDS, ArrayBlockingQueue(8), ThreadPoolExecutor.AbortPolicy())
    private val writers = Executors.newSingleThreadExecutor()
    private val deadlines = ScheduledThreadPoolExecutor(1).apply { removeOnCancelPolicy = true }
    private val lock = Any()
    private var remote: IBinder? = null
    private var connection: ServiceConnection? = null
    private var idle: ScheduledFuture<*>? = null

    init {
        tasks.allowCoreThreadTimeOut(true)
        channel.setMethodCallHandler { call, result ->
            if (call.method != "evaluate") { result.notImplemented(); return@setMethodCallHandler }
            val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
            val payload = JSONObject(args).toString().toByteArray(Charsets.UTF_8)
            if (payload.size > RuleScriptService.LIMIT) { result.error("rule_size", "规则页面超过 8 MiB", null); return@setMethodCallHandler }
            try { tasks.execute { execute(payload, result) } }
            catch (_: RejectedExecutionException) { result.error("rule_busy", "规则执行繁忙，请稍后重试", null) }
        }
    }
    private fun worker(): IBinder {
        val connected = CountDownLatch(1)
        synchronized(lock) {
            idle?.cancel(false); idle = null
            remote?.let { if (it.isBinderAlive) return it }
            disconnectLocked()
            val next = object : ServiceConnection {
                override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                    synchronized(lock) { if (connection === this) remote = binder }
                    connected.countDown()
                }
                override fun onServiceDisconnected(name: ComponentName) { synchronized(lock) { if (connection === this) remote = null }; connected.countDown() }
                override fun onNullBinding(name: ComponentName) { connected.countDown() }
                override fun onBindingDied(name: ComponentName) { synchronized(lock) { if (connection === this) remote = null }; connected.countDown() }
            }
            connection = next
            if (!app.bindService(Intent(app, RuleScriptService::class.java), next, Context.BIND_AUTO_CREATE)) {
                connection = null; throw IllegalStateException("规则进程不可用")
            }
        }
        if (!connected.await(4, TimeUnit.SECONDS)) throw IllegalStateException("规则进程启动超时")
        return synchronized(lock) { remote ?: throw IllegalStateException("规则进程连接失败") }
    }
    private fun disconnectLocked() {
        val old = connection
        connection = null; remote = null
        if (old != null) try { app.unbindService(old) } catch (_: Exception) {}
    }
    private fun execute(payload: ByteArray, result: MethodChannel.Result) {
        val finished = AtomicBoolean(false)
        var timed: ScheduledFuture<*>? = null
        var incoming: ParcelFileDescriptor? = null
        var output: ParcelFileDescriptor? = null
        try {
            val binder = worker()
            timed = deadlines.schedule({
                if (!finished.get()) {
                    val cancel = Parcel.obtain()
                    try { cancel.writeInterfaceToken(RuleScriptService.DESCRIPTOR); binder.transact(2, cancel, null, IBinder.FLAG_ONEWAY) }
                    catch (_: Exception) {} finally { cancel.recycle() }
                    try { incoming?.close(); output?.close() } catch (_: Exception) {}
                    synchronized(lock) { if (remote === binder) disconnectLocked() }
                }
            }, 6, TimeUnit.SECONDS)
            val pipe = ParcelFileDescriptor.createPipe()
            incoming = pipe[0]
            writers.execute {
                try { ParcelFileDescriptor.AutoCloseOutputStream(pipe[1]).use { it.write(payload) } }
                catch (_: Exception) { try { pipe[1].close() } catch (_: Exception) {} }
            }
            val data = Parcel.obtain(); val reply = Parcel.obtain()
            try {
                data.writeInterfaceToken(RuleScriptService.DESCRIPTOR); data.writeParcelable(pipe[0], 0)
                if (!binder.transact(1, data, reply, 0)) throw IllegalStateException("规则接口不兼容")
                reply.readException()
                @Suppress("DEPRECATION")
                output = reply.readParcelable(RuleScriptChannel::class.java.classLoader)
            } finally { data.recycle(); reply.recycle(); pipe[0].close(); incoming = null }
            val descriptor = output ?: throw IllegalStateException("规则没有返回数据")
            val value = ParcelFileDescriptor.AutoCloseInputStream(descriptor).use { RuleScriptService.read(it) }
            if (value.isEmpty()) throw IllegalStateException("规则进程未返回完整内容")
            if (finished.compareAndSet(false, true)) main.post { result.success(value) }
        } catch (error: Throwable) {
            if (finished.compareAndSet(false, true)) main.post { result.error("rule_error", error.message ?: "规则脚本执行失败", null) }
        } finally {
            finished.set(true); timed?.cancel(false)
            try { incoming?.close(); output?.close() } catch (_: Exception) {}
            synchronized(lock) {
                idle?.cancel(false)
                idle = deadlines.schedule({ synchronized(lock) { disconnectLocked() } }, 15, TimeUnit.SECONDS)
            }
        }
    }
}
