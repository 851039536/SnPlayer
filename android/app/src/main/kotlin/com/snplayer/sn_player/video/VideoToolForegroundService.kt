package com.snplayer.sn_player.video

import android.app.Notification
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
import android.util.Log

/**
 * 视频工具任务保活前台服务：
 * - 任务执行期间（解密源、原生转换/流拷贝、重加密提交）持有 CPU 部分唤醒锁，
 *   息屏或切后台时 CPU 不休眠，处理不暂停；
 * - 前台服务提升进程优先级，降低息屏后长任务被系统冻结或回收的概率；
 * - 任务结束（成功/失败/取消）由 Dart 侧关闭，Activity 销毁时也会停掉。
 */
class VideoToolForegroundService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        acquireWakeLock()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = buildNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            // 前台服务启动失败：明确停掉服务并记录，不假装已保活
            Log.e(TAG, "startForeground 失败，停止保活服务", e)
            releaseWakeLock()
            stopSelf()
            return START_NOT_STICKY
        }
        acquireWakeLock()
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        if (instance === this) {
            instance = null
        }
        lastText = DEFAULT_TEXT
        lastProgressPercent = -1
        releaseWakeLock()
        super.onDestroy()
    }

    /** 通知权限刚授予/进度更新后刷新通知 */
    private fun refreshNotification() {
        try {
            val manager = getSystemService(NotificationManager::class.java)
            manager?.notify(NOTIFICATION_ID, buildNotification())
        } catch (e: Exception) {
            Log.w(TAG, "刷新通知失败", e)
        }
    }

    private fun acquireWakeLock() {
        val existing = wakeLock
        if (existing != null && existing.isHeld) {
            return
        }
        try {
            val powerManager = getSystemService(PowerManager::class.java) ?: return
            val lock = powerManager.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                WAKE_LOCK_TAG
            )
            lock.setReferenceCounted(false)
            lock.acquire()
            wakeLock = lock
        } catch (_: Exception) {
            // 拿不到唤醒锁时仅失去息屏保活，不影响任务执行
        }
    }

    private fun releaseWakeLock() {
        val lock = wakeLock ?: return
        wakeLock = null
        try {
            if (lock.isHeld) {
                lock.release()
            }
        } catch (_: Exception) {
            // 忽略释放异常
        }
    }

    @Suppress("DEPRECATION")
    private fun buildNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val contentIntent = launchIntent?.let {
            PendingIntent.getActivity(
                this,
                0,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            if (manager != null && manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "视频处理任务",
                    NotificationManager.IMPORTANCE_DEFAULT
                )
                channel.setShowBadge(false)
                channel.setSound(null, null)
                channel.enableVibration(false)
                manager.createNotificationChannel(channel)
            }
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        val percent = lastProgressPercent.coerceIn(-1, 100)
        val text = lastText
        builder
            // 必须使用带透明通道的纯图标；mipmap/ic_launcher 自适应图标作为小图标
            // 在部分 ROM 上会导致 startForeground 失败（前台服务退化/被杀）
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(if (percent >= 0) "视频处理中 $percent%" else "视频处理中")
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setProgress(100, if (percent >= 0) percent else 0, percent < 0)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
        if (contentIntent != null) {
            builder.setContentIntent(contentIntent)
        }
        return builder.build()
    }

    companion object {
        private const val TAG = "VideoToolForeground"
        private const val CHANNEL_ID = "video_tool_task_v2"
        private const val NOTIFICATION_ID = 4101
        private const val WAKE_LOCK_TAG = "SnPlayer:VideoToolTask"

        private const val DEFAULT_TEXT = "SnPlayer 正在处理视频，息屏不影响进度"

        @Volatile
        private var instance: VideoToolForegroundService? = null

        @Volatile
        private var lastText: String = DEFAULT_TEXT

        /** -1 表示不定进度；0..100 表示百分比 */
        @Volatile
        private var lastProgressPercent: Int = -1

        /** 任务运行中且通知权限刚授予时刷新常驻通知（未运行时无操作） */
        fun refreshNotification(context: Context) {
            val service = instance ?: return
            try {
                service.refreshNotification()
            } catch (e: Exception) {
                Log.w(TAG, "刷新通知失败", e)
            }
        }

        /** 更新阶段文案与进度；服务尚未 onCreate 时先缓存，启动后立即生效 */
        fun updateTaskNotification(text: String?, progressPercent: Int?) {
            if (!text.isNullOrEmpty()) {
                lastText = text
            }
            lastProgressPercent = progressPercent?.coerceIn(0, 100) ?: -1
            val service = instance ?: return
            try {
                service.refreshNotification()
            } catch (e: Exception) {
                Log.w(TAG, "更新通知失败", e)
            }
        }
    }
}
