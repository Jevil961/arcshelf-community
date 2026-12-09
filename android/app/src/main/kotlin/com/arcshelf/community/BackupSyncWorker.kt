package com.arcshelf.community

import android.content.Context
import android.net.ConnectivityManager
import android.os.Handler
import android.os.Looper
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

object BackupScheduler {
    const val CHANNEL = "arcshelf/backup_scheduler"
    fun attach(context: Context, engine: FlutterEngine, complete: ((Boolean) -> Unit)? = null) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "unmetered" -> result.success(!(context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager).isActiveNetworkMetered)
                "schedule" -> {
                    if (call.argument<Boolean>("enabled") == true) {
                        val request = PeriodicWorkRequestBuilder<BackupSyncWorker>(1, TimeUnit.HOURS)
                            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).setRequiresBatteryNotLow(true).setRequiresStorageNotLow(true).build()).build()
                        WorkManager.getInstance(context).enqueueUniquePeriodicWork("arcshelf-webdav-sync", ExistingPeriodicWorkPolicy.KEEP, request)
                    } else WorkManager.getInstance(context).cancelUniqueWork("arcshelf-webdav-sync")
                    result.success(true)
                }
                "workerComplete" -> { complete?.invoke(call.argument<Boolean>("success") == true); result.success(true) }
                else -> result.notImplemented()
            }
        }
    }
}

/** Bounded, resumable background work; never requests an exemption/wake lock. */
class BackupSyncWorker(context: Context, parameters: WorkerParameters) : Worker(context, parameters) {
    private val main = Handler(Looper.getMainLooper())
    private var owned: FlutterEngine? = null
    private var documents: DocumentStorageChannel? = null
    private var channel: MethodChannel? = null
    override fun doWork(): Result {
        val done = CountDownLatch(1)
        val success = AtomicBoolean(false)
        main.post {
            try {
                val current = FlutterEngineCache.getInstance().get("arcshelf-main")
                if (current != null) {
                    channel = MethodChannel(current.dartExecutor.binaryMessenger, BackupScheduler.CHANNEL)
                    channel!!.invokeMethod("runSync", null, object : MethodChannel.Result {
                        override fun success(result: Any?) { success.set(result == true); done.countDown() }
                        override fun error(code: String, message: String?, details: Any?) { done.countDown() }
                        override fun notImplemented() { done.countDown() }
                    })
                } else {
                    val loader = FlutterInjector.instance().flutterLoader()
                    loader.startInitialization(applicationContext)
                    loader.ensureInitializationComplete(applicationContext, null)
                    val engine = FlutterEngine(applicationContext)
                    owned = engine
                    channel = MethodChannel(engine.dartExecutor.binaryMessenger, BackupScheduler.CHANNEL)
                    BackupScheduler.attach(applicationContext, engine) { ok -> success.set(ok); done.countDown() }
                    documents = DocumentStorageChannel(applicationContext, engine.dartExecutor.binaryMessenger)
                    engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "arcShelfSyncWorker"))
                }
            } catch (_: Exception) { done.countDown() }
        }
        val completed = try { done.await(8, TimeUnit.MINUTES) }
            catch (_: InterruptedException) { Thread.currentThread().interrupt(); false }
        if (!completed) main.post { channel?.invokeMethod("cancelSync", null) }
        main.postDelayed({ documents?.close(); owned?.destroy(); owned = null }, if (completed) 250 else 1500)
        return if (completed && success.get()) Result.success() else Result.retry()
    }
    override fun onStopped() { main.post { channel?.invokeMethod("cancelSync", null) }; super.onStopped() }
}
