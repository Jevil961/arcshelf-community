package com.arcshelf.community

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import java.util.concurrent.TimeUnit

/**
 * Keeps user-initiated offline downloads alive while the screen is off and
 * exposes progress/cancellation through an Android foreground notification.
 *
 * The service deliberately does not perform network or file operations. Those
 * stay in the existing Dart download executor so its path validation, partial
 * chapter commit and cancellation rules remain the single source of truth.
 */
class DownloadForegroundService : Service() {
    companion object {
        private const val CHANNEL_ACTIVE = "arcshelf_downloads"
        private const val CHANNEL_FINISHED = "arcshelf_download_results"
        private const val NOTIFICATION_ACTIVE = 4101
        private const val NOTIFICATION_FINISHED = 4102

        private const val ACTION_UPDATE = "com.arcshelf.community.download.UPDATE"
        private const val ACTION_CANCEL = "com.arcshelf.community.download.CANCEL"
        private const val ACTION_PAUSE = "com.arcshelf.community.download.PAUSE"
        private const val ACTION_RESUME = "com.arcshelf.community.download.RESUME"
        private const val ACTION_STOP = "com.arcshelf.community.download.STOP"

        private const val EXTRA_TASK_ID = "task_id"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_DETAIL = "detail"
        private const val EXTRA_PROGRESS = "progress"
        private const val EXTRA_INDETERMINATE = "indeterminate"
        private const val EXTRA_ACTIVE_COUNT = "active_count"
        private const val EXTRA_SUCCESS = "success"
        private const val EXTRA_PAUSED = "paused"

        @Volatile
        private var instance: DownloadForegroundService? = null

        @Volatile
        var actionListener: ((String, String) -> Unit)? = null

        fun ensureChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ACTIVE,
                    "离线下载",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "显示离线章节下载进度"
                    setShowBadge(false)
                },
            )
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_FINISHED,
                    "下载结果",
                    NotificationManager.IMPORTANCE_DEFAULT,
                ).apply {
                    description = "显示离线下载完成或失败结果"
                },
            )
        }

        fun startOrUpdate(
            context: Context,
            taskId: String,
            title: String,
            detail: String,
            progress: Int,
            indeterminate: Boolean,
            activeCount: Int,
        ) {
            ensureChannels(context)
            val intent = Intent(context, DownloadForegroundService::class.java).apply {
                action = ACTION_UPDATE
                putExtra(EXTRA_TASK_ID, taskId)
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_DETAIL, detail)
                putExtra(EXTRA_PROGRESS, progress.coerceIn(0, 100))
                putExtra(EXTRA_INDETERMINATE, indeterminate)
                putExtra(EXTRA_ACTIVE_COUNT, activeCount.coerceAtLeast(1))
            }
            if (instance == null) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } else {
                context.startService(intent)
            }
        }

        fun stop(
            context: Context,
            title: String,
            detail: String,
            success: Boolean,
            taskId: String = "",
            paused: Boolean = false,
        ) {
            val current = instance
            if (current == null) {
                context.stopService(Intent(context, DownloadForegroundService::class.java))
                return
            }
            context.startService(
                Intent(context, DownloadForegroundService::class.java).apply {
                    action = ACTION_STOP
                    putExtra(EXTRA_TITLE, title)
                    putExtra(EXTRA_DETAIL, detail)
                    putExtra(EXTRA_SUCCESS, success)
                    putExtra(EXTRA_TASK_ID, taskId)
                    putExtra(EXTRA_PAUSED, paused)
                },
            )
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var foregroundStarted = false

    override fun onCreate() {
        super.onCreate()
        instance = this
        ensureChannels(this)
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = power.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "$packageName:offline-download",
        ).apply {
            setReferenceCounted(false)
            acquire(TimeUnit.HOURS.toMillis(6))
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_CANCEL -> {
                val taskId = intent.getStringExtra(EXTRA_TASK_ID).orEmpty()
                if (taskId.isNotEmpty()) actionListener?.invoke("cancel", taskId)
            }
            ACTION_PAUSE -> {
                val taskId = intent.getStringExtra(EXTRA_TASK_ID).orEmpty()
                if (taskId.isNotEmpty()) actionListener?.invoke("pause", taskId)
            }
            ACTION_RESUME -> {
                val taskId = intent.getStringExtra(EXTRA_TASK_ID).orEmpty()
                if (taskId.isNotEmpty()) actionListener?.invoke("resume", taskId)
            }
            ACTION_STOP -> finishAndStop(intent)
            else -> showProgress(intent)
        }
        // A restarted native service would not have a matching Dart executor.
        // Never restart it into a misleading permanent notification.
        return START_NOT_STICKY
    }

    private fun showProgress(intent: Intent?) {
        val taskId = intent?.getStringExtra(EXTRA_TASK_ID).orEmpty()
        val title = intent?.getStringExtra(EXTRA_TITLE).orEmpty().ifBlank { "正在下载" }
        val detail = intent?.getStringExtra(EXTRA_DETAIL).orEmpty().ifBlank { "准备中…" }
        val progress = intent?.getIntExtra(EXTRA_PROGRESS, 0)?.coerceIn(0, 100) ?: 0
        val indeterminate = intent?.getBooleanExtra(EXTRA_INDETERMINATE, true) ?: true
        val activeCount = intent?.getIntExtra(EXTRA_ACTIVE_COUNT, 1)?.coerceAtLeast(1) ?: 1

        val cancelIntent = PendingIntent.getService(
            this,
            taskId.hashCode(),
            Intent(this, DownloadForegroundService::class.java).apply {
                action = ACTION_CANCEL
                putExtra(EXTRA_TASK_ID, taskId)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val pauseIntent = PendingIntent.getService(
            this,
            taskId.hashCode() xor 0x51A7,
            Intent(this, DownloadForegroundService::class.java).apply {
                action = ACTION_PAUSE
                putExtra(EXTRA_TASK_ID, taskId)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val contentIntent = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(
                this,
                0,
                it.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val displayTitle = if (activeCount > 1) "$title（共 $activeCount 个任务）" else title
        val notification = NotificationCompat.Builder(this, CHANNEL_ACTIVE)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(displayTitle)
            .setContentText(detail)
            .setStyle(NotificationCompat.BigTextStyle().bigText(detail))
            .setContentIntent(contentIntent)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setProgress(100, progress, indeterminate)
            .addAction(0, "暂停", pauseIntent)
            .addAction(0, "取消", cancelIntent)
            .build()

        if (!foregroundStarted) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ACTIVE,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                )
            } else {
                startForeground(NOTIFICATION_ACTIVE, notification)
            }
            foregroundStarted = true
        } else {
            NotificationManagerCompat.from(this).notify(NOTIFICATION_ACTIVE, notification)
        }
    }

    private fun finishAndStop(intent: Intent) {
        val title = intent.getStringExtra(EXTRA_TITLE).orEmpty().ifBlank { "下载结束" }
        val detail = intent.getStringExtra(EXTRA_DETAIL).orEmpty()
        val success = intent.getBooleanExtra(EXTRA_SUCCESS, false)
        val paused = intent.getBooleanExtra(EXTRA_PAUSED, false)
        val taskId = intent.getStringExtra(EXTRA_TASK_ID).orEmpty()
        val contentIntent = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(
                this,
                1,
                it.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val builder = NotificationCompat.Builder(this, CHANNEL_FINISHED)
            .setSmallIcon(
                if (success) android.R.drawable.stat_sys_download_done
                else android.R.drawable.stat_notify_error,
            )
            .setContentTitle(title)
            .setContentText(detail)
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
        if (paused && taskId.isNotEmpty()) {
            val resumeIntent = PendingIntent.getService(
                this,
                taskId.hashCode() xor 0x7E51,
                Intent(this, DownloadForegroundService::class.java).apply {
                    action = ACTION_RESUME
                    putExtra(EXTRA_TASK_ID, taskId)
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            builder.addAction(0, "继续", resumeIntent)
        }
        val notification = builder.build()
        if (foregroundStarted) stopForeground(STOP_FOREGROUND_REMOVE)
        foregroundStarted = false
        NotificationManagerCompat.from(this).notify(NOTIFICATION_FINISHED, notification)
        stopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // A foreground download remains user-visible after the recent-task
        // card is dismissed. Android force-stop is still final.
        super.onTaskRemoved(rootIntent)
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Android 15 limits dataSync foreground services to six background hours.
        actionListener?.invoke("cancel", "*")
        stopSelf(startId)
    }

    override fun onDestroy() {
        instance = null
        if (wakeLock?.isHeld == true) wakeLock?.release()
        wakeLock = null
        if (foregroundStarted) stopForeground(STOP_FOREGROUND_REMOVE)
        foregroundStarted = false
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
