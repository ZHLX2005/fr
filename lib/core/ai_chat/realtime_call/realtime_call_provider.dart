import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'realtime_audio_io.dart';
import 'realtime_call_config.dart';
import 'realtime_call_session.dart';
import 'realtime_transport.dart';

/// 实时通话 Provider：持有火山 Seeduplex 配置（本机持久化）与当前/最近一次通话会话。
///
/// 会话对象由 `RealtimeCallSession` 承担协议与音频；Provider 负责：
///  - 从 SharedPreferences 加载/保存 [RealtimeCallConfig]（键 `realtime_call_config`）
///  - 创建并持有会话、把会话变化转发给界面
///  - 暴露通话控制入口（静音 / 强制判停 / 打断 / 挂断 / 清空对话）
class RealtimeCallProvider extends ChangeNotifier {
  static const String prefsKey = 'realtime_call_config';

  RealtimeCallConfig _config = const RealtimeCallConfig();
  bool _isLoading = true;
  RealtimeCallSession? _session;
  bool _disposed = false;

  final RealtimeTransport Function() _transportFactory;
  final RealtimeMic Function() _micFactory;
  final RealtimeSpeaker Function() _speakerFactory;

  RealtimeCallProvider({
    RealtimeTransport Function()? transportFactory,
    RealtimeMic Function()? micFactory,
    RealtimeSpeaker Function()? speakerFactory,
  })  : _transportFactory = transportFactory ?? createRealtimeTransport,
        _micFactory = micFactory ?? RecordRealtimeMic.new,
        _speakerFactory = speakerFactory ?? defaultRealtimeSpeaker {
    _load();
  }

  RealtimeCallConfig get config => _config;
  bool get isLoading => _isLoading;

  /// 当前（或最近一次）通话会话；尚未发起过通话时为 null。
  RealtimeCallSession? get session => _session;

  /// 是否正在通话/连接/关闭中。
  bool get isInCall => _session?.isActive ?? false;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw != null && raw.isNotEmpty) {
        _config = RealtimeCallConfig.decode(raw);
      }
    } catch (e) {
      debugPrint('加载实时通话设置失败: $e');
    }
    _isLoading = false;
    _safeNotify();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, RealtimeCallConfig.encode(_config));
    } catch (e) {
      debugPrint('保存实时通话设置失败: $e');
    }
  }

  /// 保存配置（设置页调用）。通话中修改下次通话生效。
  Future<void> updateConfig(RealtimeCallConfig newConfig) async {
    _config = newConfig;
    await _persist();
    _safeNotify();
  }

  /// 发起一次新通话；上一通已结束的会话会被替换。
  Future<void> startCall() async {
    if (isInCall) return;
    final previous = _session;
    if (previous != null) {
      previous.removeListener(_onSessionChanged);
      previous.dispose();
    }
    final session = RealtimeCallSession(
      config: _config,
      transport: _transportFactory(),
      mic: _micFactory(),
      speaker: _speakerFactory(),
    );
    _session = session;
    session.addListener(_onSessionChanged);
    _safeNotify();
    await session.connect();
  }

  void _onSessionChanged() {
    _safeNotify();
  }

  void toggleMute() => _session?.toggleMicMuted();

  void setMicMuted(bool muted) => _session?.setMicMuted(muted);

  /// 强制判停（input_audio_buffer.commit）。
  void forceCommit() => _session?.forceCommit();

  /// 打断当前回复（response.cancel + 清空播放缓冲）。
  void interrupt() => _session?.interrupt();

  /// 挂断（session.close → session.closed → 关闭连接）。
  Future<void> hangUp() async {
    await _session?.hangUp();
  }

  /// 清空已结束通话的对话展示（通话中无效）。
  void clearTurns() => _session?.clearTurns();

  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final session = _session;
    _session = null;
    if (session != null) {
      session.removeListener(_onSessionChanged);
      session.dispose();
    }
    super.dispose();
  }
}