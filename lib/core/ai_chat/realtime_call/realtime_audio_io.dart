import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';

/// 上行麦克风：16kHz / 单声道 / PCM16 小端原始字节流。
abstract class RealtimeMic {
  /// 请求权限并开始采集；返回 false 表示权限被拒或设备不可用。
  Future<bool> start(void Function(Uint8List pcm16) onData);

  Future<void> stop();

  Future<void> dispose();
}

/// 下行喇叭：24kHz / 单声道 / PCM16 小端 → 设备扬声器（支持流式写入与打断清空）。
abstract class RealtimeSpeaker {
  Future<void> start({required int sampleRate});

  Future<void> write(Uint8List pcm16);

  /// 立即丢弃尚未播放的缓冲（客户端打断 / 新一轮回复）。
  Future<void> flush();

  Future<void> stop();
}

/// 基于 record 插件的麦克风实现。
///
/// 参数对齐通话场景：
///  - PCM16 / 16k / 单声道（Seeduplex 上行要求，20ms = 640 字节）
///  - Android 用 voiceCommunication 音源 + MODE_IN_COMMUNICATION + 扬声器外放，
///    并开启系统回声消除/降噪/自动增益，减少外放时模型听到自己的声音
class RecordRealtimeMic implements RealtimeMic {
  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _subscription;

  @override
  Future<bool> start(void Function(Uint8List pcm16) onData) async {
    if (!await _recorder.hasPermission()) return false;
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceCommunication,
          speakerphone: true,
          audioManagerMode: AudioManagerMode.modeInCommunication,
        ),
      ),
    );
    await _subscription?.cancel();
    _subscription = stream.listen(
      onData,
      onError: (Object e) {
        debugPrint('实时通话麦克风流错误: $e');
      },
      cancelOnError: false,
    );
    return true;
  }

  @override
  Future<void> stop() async {
    final sub = _subscription;
    _subscription = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    try {
      await _recorder.stop();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    await stop();
    try {
      await _recorder.dispose();
    } catch (_) {}
  }
}

/// Android 原生 AudioTrack 播放通道（`RealtimeAudioChannel.kt`）。
class NativeRealtimeSpeaker implements RealtimeSpeaker {
  static const MethodChannel _channel =
      MethodChannel('io.github.xiaodouzi.fr/realtime_audio');

  bool _started = false;

  @override
  Future<void> start({required int sampleRate}) async {
    await _channel.invokeMethod<bool>('start', {'sampleRate': sampleRate});
    _started = true;
  }

  @override
  Future<void> write(Uint8List pcm16) async {
    if (!_started || pcm16.isEmpty) return;
    // 只入队不等待：方法通道按发送顺序投递，原生侧用阻塞写按实时速率消费。
    // 不能 await——音频 delta 高频到达，等待会拖慢事件订阅。
    unawaited(
      _channel
          .invokeMethod<bool>('write', {'bytes': pcm16})
          .then<void>((_) {}, onError: (Object e) {
        debugPrint('实时通话音频写入失败: $e');
      }),
    );
  }

  @override
  Future<void> flush() async {
    if (!_started) return;
    try {
      await _channel.invokeMethod<bool>('flush');
    } catch (e) {
      debugPrint('实时通话清空播放缓冲失败: $e');
    }
  }

  @override
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    try {
      await _channel.invokeMethod<bool>('stop');
    } catch (e) {
      debugPrint('实时通话停止播放失败: $e');
    }
  }
}

/// 非 Android 平台占位：原生 PCM 播放通道当前只实现了 Android AudioTrack。
class UnsupportedRealtimeSpeaker implements RealtimeSpeaker {
  @override
  Future<void> start({required int sampleRate}) {
    throw UnsupportedError('实时通话音频输出目前仅支持 Android 设备');
  }

  @override
  Future<void> write(Uint8List pcm16) async {}

  @override
  Future<void> flush() async {}

  @override
  Future<void> stop() async {}
}

/// 当前平台默认的播放实现。
RealtimeSpeaker defaultRealtimeSpeaker() {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return NativeRealtimeSpeaker();
  }
  return UnsupportedRealtimeSpeaker();
}

/// 通话进行中按返回键“退出 App”时，让 Android 主 Activity 退到后台但**不销毁**
/// （保留 Flutter 引擎 → WebSocket、帧泵、录音/播放都继续跑；前台保活服务由
/// 原生 `RealtimeCallService` 维持）。
///
/// 若直接 `SystemNavigator.pop()` finish Activity，FlutterActivity 会销毁引擎，
/// 实时通话立刻断连。返回 true 表示已切到后台；非 Android 或调用失败返回 false。
Future<bool> minimizeAppForBackgroundCall() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    final ok = await const MethodChannel('io.github.xiaodouzi.fr/realtime_audio')
        .invokeMethod<bool>('minimizeApp');
    return ok ?? false;
  } catch (e) {
    debugPrint('实时通话切后台失败: $e');
    return false;
  }
}