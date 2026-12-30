package io.github.xiaodouzi.fr.native.realtime

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat

/**
 * 实时通话前台保活服务（foregroundServiceType="microphone"）。
 *
 * 为什么需要：实时通话的 WebSocket、20ms 上行帧泵、麦克风采集（record）与
 * AudioTrack 播放在主进程/主 Flutter isolate 里跑。App 退到后台或锁屏后：
 *  - Android 14+ 没有 microphone 类型前台服务的应用，系统会把麦克风输入静音；
 *  - 没有前台服务 + 唤醒锁时，进程会被 ROM / Doze 冻结或回收，WebSocket 随之中断。
 *
 * 生命周期跟随实时通话的播放通道：RealtimeAudioChannel.start() 成功后启动，
 * stop()（挂断 / 异常收尾）时停止，常驻通知随之移除。
 */
class RealtimeCallService : Service() {

    companion object {
        private const val TAG = "RealtimeCallService"
        private const val CHANNEL_ID = "realtime_call"
        private const val NOTIF_ID = 2001
        private const val WAKE_LOCK_TAG = "xiaodouzi:realtime_call"
        private const val ACTION_START = "io.github.xiaodouzi.fr.realtime.ACTION_START"
        private const val ACTION_STOP = "io.github.xiaodouzi.fr.realtime.ACTION_STOP"

        /** 通话开始（且已获录音权限）时启动前台保活；失败只降级，不影响通话本身。 */
        fun start(context: Context) {
            val app = context.applicationContext
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                app.checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
                PackageManager.PERMISSION_GRANTED
            ) {
                Log.w(TAG, "未授予 RECORD_AUDIO，跳过实时通话前台服务")
                return
            }
            val intent = Intent(app, RealtimeCallService::class.java).setAction(ACTION_START)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    app.startForegroundService(intent)
                } else {
                    app.startService(intent)
                }
            } catch (e: Throwable) {
                // Android 12+ 后台启动前台服务限制 / Android 14 无 while-in-use 权限
                Log.w(TAG, "启动实时通话前台服务失败: ${e.message}")
            }
        }

        /** 通话结束 / 挂断 / 异常收尾时关闭前台服务并移除通知。 */
        fun stop(context: Context) {
            val app = context.applicationContext
            try {
                app.stopService(Intent(app, RealtimeCallService::class.java))
            } catch (e: Throwable) {
                Log.w(TAG, "停止实时通话前台服务失败: ${e.message}")
            }
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 系统重启服务时 intent 为 null：不该无条件复活一条没有通话的常驻通知
        if (intent == null || intent.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            ensureChannel()
            val notification = buildNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIF_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                )
            } else {
                startForeground(NOTIF_ID, notification)
            }
            acquireWakeLock()
        } catch (e: Throwable) {
            Log.w(TAG, "实时通话进入前台失败: ${e.message}")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 从最近任务划掉 App 时 Activity / Flutter 引擎已销毁，会话不可能继续，
        // 不要留下一条“通话进行中”的僵尸通知。
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseWakeLock()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Throwable) {
        }
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG).apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (e: Throwable) {
            Log.w(TAG, "获取通话唤醒锁失败: ${e.message}")
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Throwable) {
        }
        wakeLock = null
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "实时通话",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            setShowBadge(false)
            description = "实时通话进行中的常驻通知"
        }
        nm.createNotificationChannel(channel)
    }

    private fun buildNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("实时通话进行中")
            .setContentText("正在与豆包实时语音通话 · 点按返回")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
    }
}