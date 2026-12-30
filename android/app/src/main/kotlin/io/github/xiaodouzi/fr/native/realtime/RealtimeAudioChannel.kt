package io.github.xiaodouzi.fr.native.realtime

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import android.os.Process
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.ArrayDeque

/**
 * 实时通话下行 PCM 播放通道（Android AudioTrack 流式写入）。
 *
 * 火山 Seeduplex 全双工下行音频为 24000Hz / 单声道 / PCM16 小端，delta 以流式
 * 事件不断到达。这里在原生侧维护一条阻塞写队列：
 *  - Dart 侧每收到一个 delta 就 write 一次（直接入队，不等播完）；
 *  - 播放线程用 WRITE_BLOCKING 把数据灌进 AudioTrack，按实时速率消费；
 *  - flush() 用于打断（客户端打断 / 新一轮回复）：清空队列 + AudioTrack
 *    pause/flush/play，立即静音并丢弃尚未播放的旧音频；
 *  - stop() 释放 AudioTrack 与播放线程。
 *
 * 使用 USAGE_VOICE_COMMUNICATION / CONTENT_TYPE_SPEECH：与 record 的
 * voiceCommunication 录音源 + MODE_IN_COMMUNICATION + 扬声器外放配合，
 * 让系统的声学回声消除（AEC）拿到正确的参考信号，减少外放时模型听到自己。
 *
 * 通话保活：start() 成功开启播放后同步拉起 [RealtimeCallService]（麦克风类型
 * 前台服务 + PARTIAL_WAKE_LOCK），stop() 时关闭——App 退到后台/锁屏后仍能
 * 保持 WebSocket 连接并继续采集麦克风；minimizeApp 供 Dart 在通话中按返回键
 * 时把任务切到后台而不销毁 Flutter 引擎。
 */
class RealtimeAudioChannel(
    messenger: BinaryMessenger,
    private val context: Context? = null,
    private val onMinimizeApp: (() -> Boolean)? = null,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val NAME = "io.github.xiaodouzi.fr/realtime_audio"
        private const val TAG = "RealtimeAudio"
        private const val WRITE_CONTINUE = 0
        private const val WRITE_ABANDON = 1
        private const val WRITE_EXIT = 2
    }

    private val channel = MethodChannel(messenger, NAME).apply {
        setMethodCallHandler(this@RealtimeAudioChannel)
    }

    private val lock = Object()
    private val queue = ArrayDeque<ByteArray>()

    /** 每次 flush/stop 自增；播放线程用它判断手里正在写的分片是否已过期。 */
    private var generation = 0
    private var running = false
    private var worker: Thread? = null
    private var currentTrack: AudioTrack? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "start" -> {
                    val sampleRate = call.argument<Int>("sampleRate") ?: 24000
                    start(sampleRate)
                    context?.let { RealtimeCallService.start(it) }
                    result.success(true)
                }
                "write" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null || bytes.isEmpty()) {
                        result.success(false)
                    } else {
                        submit(bytes)
                        result.success(true)
                    }
                }
                "flush" -> {
                    flush()
                    result.success(true)
                }
                "stop" -> {
                    stop()
                    context?.let { RealtimeCallService.stop(it) }
                    result.success(true)
                }
                "minimizeApp" -> {
                    result.success(onMinimizeApp?.invoke() ?: false)
                }
                else -> result.notImplemented()
            }
        } catch (e: Throwable) {
            result.error("RealtimeAudioError", e.message ?: e.toString(), null)
        }
    }

    @Synchronized
    private fun start(sampleRate: Int) {
        stop()
        val channelConfig = AudioFormat.CHANNEL_OUT_MONO
        val encoding = AudioFormat.ENCODING_PCM_16BIT
        val minBuffer = AudioTrack.getMinBufferSize(sampleRate, channelConfig, encoding)
        if (minBuffer <= 0) {
            throw IllegalStateException("无效的音频配置: sampleRate=$sampleRate")
        }
        // 低延迟优先：minBuffer 通常约 80ms，足够吸收 Dart 事件循环的抖动。
        val bufferSize = maxOf(minBuffer, 4096)
        val track = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
            val format = AudioFormat.Builder()
                .setEncoding(encoding)
                .setSampleRate(sampleRate)
                .setChannelMask(channelConfig)
                .build()
            AudioTrack.Builder()
                .setAudioAttributes(attrs)
                .setAudioFormat(format)
                .setBufferSizeInBytes(bufferSize)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
        } else {
            @Suppress("DEPRECATION")
            AudioTrack(
                AudioManager.STREAM_VOICE_CALL,
                sampleRate,
                channelConfig,
                encoding,
                bufferSize,
                AudioTrack.MODE_STREAM
            )
        }
        if (track.state != AudioTrack.STATE_INITIALIZED) {
            track.release()
            throw IllegalStateException("AudioTrack 初始化失败")
        }
        try {
            track.play()
        } catch (e: Throwable) {
            track.release()
            throw e
        }
        synchronized(lock) {
            generation += 1
            queue.clear()
            running = true
            currentTrack = track
            worker = Thread({ playbackLoop(track) }, "RealtimeAudioTrack").also { it.start() }
        }
    }

    private fun submit(bytes: ByteArray) {
        synchronized(lock) {
            if (!running) return
            queue.addLast(bytes)
            lock.notifyAll()
        }
    }

    private fun flush() {
        synchronized(lock) {
            queue.clear()
            generation += 1
            val track = currentTrack ?: return
            try {
                track.pause()
                track.flush()
                track.play()
            } catch (e: Throwable) {
                android.util.Log.w(TAG, "flush 失败: ${e.message}")
            }
        }
    }

    @Synchronized
    private fun stop() {
        val oldWorker: Thread?
        val oldTrack: AudioTrack?
        synchronized(lock) {
            running = false
            generation += 1
            queue.clear()
            oldWorker = worker
            oldTrack = currentTrack
            worker = null
            currentTrack = null
            // pause 会让阻塞中的 AudioTrack.write 立即返回，避免 join 卡住主线程
            try {
                oldTrack?.pause()
            } catch (_: Throwable) {
            }
            lock.notifyAll()
        }
        if (oldWorker != null && oldWorker !== Thread.currentThread()) {
            try {
                oldWorker.join(1000)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            }
        }
        try {
            oldTrack?.flush()
            oldTrack?.release()
        } catch (_: Throwable) {
        }
    }

    private fun playbackLoop(track: AudioTrack) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
        try {
            while (true) {
                val chunk: ByteArray
                val chunkGen: Int
                synchronized(lock) {
                    while (running && queue.isEmpty()) {
                        try {
                            lock.wait()
                        } catch (_: InterruptedException) {
                            return
                        }
                    }
                    if (!running) return
                    chunk = queue.removeFirst()
                    chunkGen = generation
                }
                var offset = 0
                while (offset < chunk.size) {
                    val state = writeState(chunkGen)
                    if (state == WRITE_EXIT) return
                    if (state == WRITE_ABANDON) break
                    val written = track.write(chunk, offset, chunk.size - offset, AudioTrack.WRITE_BLOCKING)
                    if (written <= 0) break
                    offset += written
                }
            }
        } catch (e: Throwable) {
            android.util.Log.w(TAG, "播放线程退出: ${e.message}")
        }
    }

    private fun writeState(chunkGen: Int): Int = synchronized(lock) {
        when {
            !running -> WRITE_EXIT
            generation != chunkGen -> WRITE_ABANDON
            else -> WRITE_CONTINUE
        }
    }
}