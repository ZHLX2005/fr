import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'realtime_audio_io.dart';
import 'realtime_call_config.dart';
import 'realtime_transport.dart';

/// 一次实时通话的生命周期状态。
enum RealtimeCallStatus {
  /// 尚未发起（或已清空对话回到初始态）
  idle,

  /// WebSocket 连接 + session.create 握手阶段
  connecting,

  /// 会话已建立（可通话）
  active,

  /// 正在优雅关闭（已发 session.close，等待 session.closed / 超时兜底）
  closing,

  /// 已结束（正常挂断或异常中断）
  ended,
}

/// 会话建立后的对话阶段（驱动状态气泡与占位文案）。
enum RealtimeCallPhase {
  none,
  listening,
  muted,
  thinking,
  speaking,
}

/// 一轮问答（用户 ASR 文本 + 模型回复文本 + 用量摘要）。
class RealtimeCallTurn {
  RealtimeCallTurn({
    this.userText = '',
    this.assistantText = '',
    this.usageSummary = '',
  });

  String userText;
  String assistantText;
  String usageSummary;
  bool done = false;
}

/// 火山 Seeduplex 全双工实时语音会话。
///
/// 负责协议层全流程（纯 Dart，可注入依赖做单测）：
///  1. 连接 `wss://.../api/v3/duplex/realtime/dialogue`（`X-Api-Key`）→ `session.create`
///  2. `session.created` 后：启动 20ms 定速上行帧泵（640 字节/帧，缺数据发静音帧保活）、
///     开麦（16k PCM16 流式采集）、开播放通道（24k PCM16 流式播放）
///  3. 下行事件：ASR 字幕、模型文本、音频 delta → 播放；`response.done` 结算用量
///  4. 打断：`response.cancel` + 清空播放缓冲；麦克风静音：`input_audio_mute.commit` /
///     `input_audio_unmute.commit`；强制判停：`input_audio_buffer.commit`
///  5. 挂断：先发 `session.close` 并等 `session.closed`（否则服务端报 ContextCanceled）
///
/// 协议参考：https://docs.volcengine.com/docs/6561/2549778
class RealtimeCallSession extends ChangeNotifier {
  RealtimeCallSession({
    required this.config,
    RealtimeTransport? transport,
    RealtimeMic? mic,
    RealtimeSpeaker? speaker,
    this.frameInterval = const Duration(milliseconds: 20),
    this.connectTimeout = const Duration(seconds: 15),
    this.closeTimeout = const Duration(seconds: 3),
    this.speakerSampleRate = outputSampleRate,
    this.maxMicBufferBytes = 32000,
    DateTime Function()? clock,
  })  : _transport = transport ?? createRealtimeTransport(),
        _mic = mic ?? RecordRealtimeMic(),
        _speaker = speaker ?? NativeRealtimeSpeaker(),
        _clock = clock ?? DateTime.now;

  /// 上行：16kHz / int16 / 单声道，20ms 一帧 = 640 字节（协议硬性节奏要求）。
  static const int inputSampleRate = 16000;
  static const int inputFrameBytes = 640;
  static const int inputFrameMs = 20;

  /// 下行：24kHz / int16（pcm_s16le）/ 单声道。
  static const int outputSampleRate = 24000;

  final RealtimeCallConfig config;
  final RealtimeTransport _transport;
  final RealtimeMic _mic;
  final RealtimeSpeaker _speaker;
  final DateTime Function() _clock;
  final Duration frameInterval;
  final Duration connectTimeout;
  final Duration closeTimeout;
  final int speakerSampleRate;

  /// 上行 PCM 缓冲上限（约 1 秒）：超出丢最旧数据，避免设备卡顿时延迟滚雪球。
  final int maxMicBufferBytes;

  RealtimeCallStatus _status = RealtimeCallStatus.idle;
  RealtimeCallPhase _phase = RealtimeCallPhase.none;
  bool _micMuted = false;
  bool _exitIntentHint = false;
  String? _errorMessage;
  String? _sessionId;
  final List<RealtimeCallTurn> _turns = [];
  RealtimeCallTurn? _currentTurn;
  Duration _elapsed = Duration.zero;
  int _totalTokens = 0;
  double _micLevel = 0;

  StreamSubscription<dynamic>? _msgSub;
  Timer? _connectTimer;
  Timer? _frameTimer;
  Timer? _callTimer;
  Completer<void>? _closedCompleter;
  Future<void>? _closingFuture;
  DateTime? _startedAt;
  bool _transportConnected = false;
  bool _speakerAvailable = false;
  bool _disposed = false;
  int _lastLevelNotifyMs = 0;

  final List<Uint8List> _pcmChunks = [];
  int _pcmBuffered = 0;
  static final Uint8List _silenceFrame = Uint8List(inputFrameBytes);

  // ── 只读状态 ────────────────────────────────────────────────────────────

  RealtimeCallStatus get status => _status;
  RealtimeCallPhase get phase => _phase;
  bool get micMuted => _micMuted;
  bool get exitIntentHint => _exitIntentHint;
  String? get errorMessage => _errorMessage;
  String? get sessionId => _sessionId;
  Duration get elapsed => _elapsed;
  int get totalTokens => _totalTokens;
  double get micLevel => _micLevel;

  /// 是否处于一次通话中（连接中 / 通话中 / 关闭中）。
  bool get isActive =>
      _status == RealtimeCallStatus.connecting ||
      _status == RealtimeCallStatus.active ||
      _status == RealtimeCallStatus.closing;

  UnmodifiableListView<RealtimeCallTurn> get turns =>
      UnmodifiableListView(_turns);

  /// 状态气泡文案（对齐官方 Web Demo 的措辞）。
  String get statusLabel {
    switch (_status) {
      case RealtimeCallStatus.idle:
        return '未连接';
      case RealtimeCallStatus.connecting:
        return '连接中…';
      case RealtimeCallStatus.closing:
        return '正在关闭…';
      case RealtimeCallStatus.ended:
        return _errorMessage != null ? '通话已中断' : '通话已结束';
      case RealtimeCallStatus.active:
        switch (_phase) {
          case RealtimeCallPhase.listening:
            return '正在听…';
          case RealtimeCallPhase.muted:
            return '麦克风已关';
          case RealtimeCallPhase.thinking:
            return '正在思考…';
          case RealtimeCallPhase.speaking:
            return '正在回复…';
          case RealtimeCallPhase.none:
            return '已连接';
        }
    }
  }

  // ── 通话控制 ────────────────────────────────────────────────────────────

  /// 建立连接并创建会话。重复调用（非 idle 状态）会被忽略。
  Future<void> connect() async {
    if (_disposed || _status != RealtimeCallStatus.idle) return;
    _resetForNewCall();

    final validationError = config.validate();
    if (validationError != null) {
      _errorMessage = validationError;
      _setStatus(RealtimeCallStatus.ended);
      return;
    }

    final uri = Uri.tryParse(config.normalizedEndpoint);
    if (uri == null ||
        (uri.scheme != 'wss' && uri.scheme != 'ws') ||
        uri.host.isEmpty) {
      _errorMessage = 'WebSocket 地址不合法，需以 ws:// 或 wss:// 开头';
      _setStatus(RealtimeCallStatus.ended);
      return;
    }

    _setStatus(RealtimeCallStatus.connecting);
    try {
      await _transport.connect(uri, {'X-Api-Key': config.apiKey.trim()});
    } catch (e) {
      _fail('连接失败：${_friendlyError(e)}');
      return;
    }
    if (_disposed) {
      await _transport.close();
      return;
    }
    _transportConnected = true;
    _msgSub = _transport.messages.listen(
      _onMessage,
      onError: (Object e) {
        _handleDisconnect('连接异常：${_friendlyError(e)}');
      },
      onDone: () {
        _handleDisconnect('连接已断开');
      },
    );
    _sendRaw(config.buildSessionCreatePayload());
    _connectTimer = Timer(connectTimeout, () {
      if (_status == RealtimeCallStatus.connecting) {
        _fail('连接超时：未收到 session.created');
      }
    });
  }

  /// 开关麦克风静音：静音发 `input_audio_mute.commit` 并停止上行帧；
  /// 恢复发 `input_audio_unmute.commit` 并恢复上行帧（否则服务端会超时）。
  void setMicMuted(bool muted) {
    if (_disposed || _status != RealtimeCallStatus.active) return;
    if (_micMuted == muted) return;
    _micMuted = muted;
    _pcmChunks.clear();
    _pcmBuffered = 0;
    _micLevel = 0;
    _sendRaw({
      'type': muted ? 'input_audio_mute.commit' : 'input_audio_unmute.commit',
    });
    _setPhase(muted ? RealtimeCallPhase.muted : RealtimeCallPhase.listening);
  }

  void toggleMicMuted() => setMicMuted(!_micMuted);

  /// 强制判停：确认音频 query 发送完毕，模型迟迟不回复时使用。
  void forceCommit() {
    if (_disposed || _status != RealtimeCallStatus.active) return;
    _pcmChunks.clear();
    _pcmBuffered = 0;
    _sendRaw({'type': 'input_audio_buffer.commit'});
  }

  /// 打断当前回复：请求服务端取消 + 立即清空本地播放缓冲。
  void interrupt() {
    if (_disposed || _status != RealtimeCallStatus.active) return;
    _sendRaw({'type': 'response.cancel'});
    unawaited(_flushSpeaker());
    final turn = _currentTurn;
    if (turn != null && !turn.done) {
      turn.done = true;
      _currentTurn = null;
    }
    _setPhase(_micMuted ? RealtimeCallPhase.muted : RealtimeCallPhase.listening);
  }

  /// 挂断：先发 `session.close` 等 `session.closed`，再关 WebSocket。
  Future<void> hangUp() {
    if (_status == RealtimeCallStatus.idle || _status == RealtimeCallStatus.ended) {
      return Future.value();
    }
    return _closeSession(sendClose: true);
  }

  /// 清空已结束通话的对话记录（通话中不允许清空）。
  void clearTurns() {
    if (_disposed || isActive) return;
    _turns.clear();
    _currentTurn = null;
    _errorMessage = null;
    _exitIntentHint = false;
    _elapsed = Duration.zero;
    _totalTokens = 0;
    _sessionId = null;
    _status = RealtimeCallStatus.idle;
    _phase = RealtimeCallPhase.none;
    _notify();
  }

  // ── 内部实现 ────────────────────────────────────────────────────────────

  void _resetForNewCall() {
    _errorMessage = null;
    _exitIntentHint = false;
    _sessionId = null;
    _turns.clear();
    _currentTurn = null;
    _elapsed = Duration.zero;
    _totalTokens = 0;
    _micMuted = false;
    _micLevel = 0;
    _pcmChunks.clear();
    _pcmBuffered = 0;
    _transportConnected = false;
    _speakerAvailable = false;
    _closingFuture = null;
    _closedCompleter = null;
  }

  void _sendRaw(Map<String, dynamic> event) {
    try {
      _transport.send(jsonEncode(event));
    } catch (e) {
      debugPrint('发送实时通话事件失败: $e');
    }
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  void _setStatus(RealtimeCallStatus status) {
    if (_status == status) return;
    _status = status;
    _notify();
  }

  void _setPhase(RealtimeCallPhase phase) {
    if (_phase == phase) return;
    _phase = phase;
    _notify();
  }

  void _handleDisconnect(String message) {
    if (_disposed || _status == RealtimeCallStatus.ended) return;
    if (_status == RealtimeCallStatus.idle) return;
    final closed = _closedCompleter;
    if (closed != null && !closed.isCompleted) closed.complete();
    if (_status == RealtimeCallStatus.closing) {
      // 正在优雅关闭时链路断开 = 正常收尾，交给 hangUp 的等待逻辑继续
      return;
    }
    _errorMessage ??= message;
    _transportConnected = false;
    unawaited(_closeSession(sendClose: false));
  }

  Future<void> _fail(String message) async {
    if (_status == RealtimeCallStatus.ended) return;
    _errorMessage = message;
    _connectTimer?.cancel();
    _connectTimer = null;
    await _closeSession(sendClose: _transportConnected);
  }

  Future<void> _closeSession({required bool sendClose}) {
    if (_status == RealtimeCallStatus.ended) return Future.value();
    final existing = _closingFuture;
    if (existing != null) return existing;
    final future = _doCloseSession(sendClose: sendClose);
    _closingFuture = future;
    return future;
  }

  Future<void> _doCloseSession({required bool sendClose}) async {
    final wasConnected = _transportConnected;
    _setStatus(RealtimeCallStatus.closing);
    _connectTimer?.cancel();
    _connectTimer = null;
    _stopFramePump();
    _callTimer?.cancel();
    _callTimer = null;
    _pcmChunks.clear();
    _pcmBuffered = 0;
    _micLevel = 0;

    try {
      await _mic.stop();
    } catch (e) {
      debugPrint('停止实时通话麦克风失败: $e');
    }
    await _flushSpeaker();
    try {
      await _speaker.stop();
    } catch (e) {
      debugPrint('停止实时通话播放器失败: $e');
    }
    _speakerAvailable = false;

    if (sendClose && wasConnected && _msgSub != null) {
      final closed = _closedCompleter ??= Completer<void>();
      _sendRaw({'type': 'session.close'});
      try {
        await closed.future.timeout(closeTimeout);
      } on TimeoutException {
        // 等不到 session.closed 也强制收尾，避免页面卡在「正在关闭…」
      }
    }
    final sub = _msgSub;
    _msgSub = null;
    // 不等待 cancel 的 Future：某些事件循环（如测试假时钟）下取消订阅的
    // Future 可能要等控制器收尾才完成，而这里只需停止接收后续事件。
    if (sub != null) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
    try {
      await _transport.close();
    } catch (_) {}
    _transportConnected = false;
    _closingFuture = null;
    _closedCompleter = null;
    _setPhase(RealtimeCallPhase.none);
    _setStatus(RealtimeCallStatus.ended);
  }

  Future<void> _flushSpeaker() async {
    if (!_speakerAvailable) return;
    try {
      await _speaker.flush();
    } catch (e) {
      debugPrint('实时通话清空播放缓冲失败: $e');
    }
  }

  // ── 下行事件 ────────────────────────────────────────────────────────────

  void _onMessage(dynamic raw) {
    if (_disposed) return;
    Map<String, dynamic> event;
    try {
      final Object? decoded =
          raw is String ? jsonDecode(raw) : jsonDecode(utf8.decode(raw as List<int>));
      if (decoded is! Map) return;
      event = Map<String, dynamic>.from(decoded);
    } catch (e) {
      debugPrint('实时通话下行事件解析失败: $e');
      return;
    }
    final type = event['type']?.toString() ?? '';
    switch (type) {
      case 'session.created':
        unawaited(_handleSessionCreated(event));
      case 'session.updated':
        break;
      case 'session.closed':
        _handleSessionClosed();
      case 'conversation.item.input_audio_transcription.started':
        _handleAsrStarted();
      case 'conversation.item.input_audio_transcription.delta':
        _setUserText(_extractEventText(event));
      case 'conversation.item.input_audio_transcription.completed':
        _setUserText(_extractEventText(event));
        if (_status == RealtimeCallStatus.active) {
          _setPhase(RealtimeCallPhase.thinking);
        }
      case 'conversation.item.input_audio_transcription.failed':
        if (_status == RealtimeCallStatus.active) {
          _setPhase(_micMuted ? RealtimeCallPhase.muted : RealtimeCallPhase.listening);
        }
      case 'response.output_text.delta':
        _appendAssistantText(_extractEventText(event));
      case 'response.output_text.done':
        _finishAssistantText(_extractEventText(event));
      case 'response.output_audio.started':
        unawaited(_flushSpeaker());
        if (_status == RealtimeCallStatus.active) {
          _setPhase(RealtimeCallPhase.speaking);
        }
      case 'response.output_audio.delta':
        _handleOutputAudioDelta(event);
      case 'response.output_audio.done':
        _handleOutputAudioDone(event);
      case 'response.done':
        _handleResponseDone(event);
      case 'response.canceled':
        _handleResponseCanceled();
      case 'response.function_call_arguments.done':
        // 未声明 tools 时不会触发；留作日志便于排查
        debugPrint('实时通话收到未处理的函数调用: ${event['name'] ?? event['items']}');
      case 'error':
        _handleServerError(event);
      default:
        debugPrint('实时通话未识别的下行事件: $type');
    }
  }

  Future<void> _handleSessionCreated(Map<String, dynamic> event) async {
    _connectTimer?.cancel();
    _connectTimer = null;
    if (_disposed || _status != RealtimeCallStatus.connecting) return;
    final session = event['session'];
    if (session is Map && session['id'] != null) {
      _sessionId = session['id'].toString();
    }
    _startedAt = _clock();
    _callTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final startedAt = _startedAt;
      if (startedAt == null) return;
      _elapsed = _clock().difference(startedAt);
      _notify();
    });
    _setStatus(RealtimeCallStatus.active);

    // 先起静音帧泵保活：等用户授权麦克风期间也不能让上行音频断流
    _startFramePump();

    var micOk = false;
    try {
      micOk = await _mic.start(_onMicData);
    } catch (e) {
      debugPrint('启动实时通话麦克风失败: $e');
      micOk = false;
    }
    if (_disposed || _status != RealtimeCallStatus.active) return;
    if (!micOk) {
      _micMuted = true;
      _sendRaw({'type': 'input_audio_mute.commit'});
      _setPhase(RealtimeCallPhase.muted);
    }

    // 播放通道放在开麦之后：record 已把音频模式切到通话模式 + 扬声器外放
    try {
      await _speaker.start(sampleRate: speakerSampleRate);
      _speakerAvailable = true;
    } catch (e) {
      final message = e is UnsupportedError
          ? (e.message ?? '$e')
          : '音频输出初始化失败：${_friendlyError(e)}';
      await _fail(message);
      return;
    }
    if (_disposed || _status != RealtimeCallStatus.active) return;
    if (!micOk) {
      _setPhase(RealtimeCallPhase.muted);
    } else {
      _setPhase(RealtimeCallPhase.listening);
    }
  }

  void _handleSessionClosed() {
    final closed = _closedCompleter;
    if (closed != null && !closed.isCompleted) closed.complete();
    if (_status != RealtimeCallStatus.closing && _status != RealtimeCallStatus.ended) {
      // 服务端主动关闭（如异常/释放连接）：本端也收尾，保留已累计的对话
      _errorMessage ??= '会话已被服务端关闭';
      unawaited(_closeSession(sendClose: false));
    }
  }

  // ── 对话轮次 ────────────────────────────────────────────────────────────

  RealtimeCallTurn _ensureTurn() {
    final existing = _currentTurn;
    if (existing != null && !existing.done) return existing;
    final turn = RealtimeCallTurn();
    _turns.add(turn);
    _currentTurn = turn;
    return turn;
  }

  void _beginTurn() {
    final existing = _currentTurn;
    if (existing != null && !existing.done) existing.done = true;
    final turn = RealtimeCallTurn();
    _turns.add(turn);
    _currentTurn = turn;
  }

  void _handleAsrStarted() {
    if (_status != RealtimeCallStatus.active) return;
    // 全双工下用户开口 = 打断模型播报：立刻停掉本地还在播的旧音频
    unawaited(_flushSpeaker());
    _beginTurn();
    _phase = _micMuted ? RealtimeCallPhase.muted : RealtimeCallPhase.listening;
    _notify();
  }

  void _setUserText(String text) {
    if (_status != RealtimeCallStatus.active || text.isEmpty) return;
    _ensureTurn().userText = text;
    _notify();
  }

  void _appendAssistantText(String delta) {
    if (_status != RealtimeCallStatus.active || delta.isEmpty) return;
    final turn = _ensureTurn();
    turn.assistantText += delta;
    if (_phase != RealtimeCallPhase.speaking) {
      _phase = RealtimeCallPhase.speaking;
    }
    _notify();
  }

  void _finishAssistantText(String text) {
    if (_status != RealtimeCallStatus.active) return;
    final turn = _ensureTurn();
    if (text.isNotEmpty) turn.assistantText = text;
    _notify();
  }

  void _handleOutputAudioDelta(Map<String, dynamic> event) {
    if (_status != RealtimeCallStatus.active || !_speakerAvailable) return;
    final data = event['delta'] ?? event['audio'];
    if (data is! String || data.isEmpty) return;
    Uint8List pcm;
    try {
      pcm = base64Decode(data);
    } catch (e) {
      debugPrint('实时通话音频 delta 解码失败: $e');
      return;
    }
    if (pcm.isEmpty) return;
    unawaited(_writeSpeaker(pcm));
  }

  Future<void> _writeSpeaker(Uint8List pcm) async {
    if (!_speakerAvailable) return;
    try {
      await _speaker.write(pcm);
    } catch (e) {
      debugPrint('实时通话写入播放缓冲失败: $e');
    }
  }

  void _handleOutputAudioDone(Map<String, dynamic> event) {
    if (event['status_code']?.toString() == '20000002') {
      // 模型识别到用户退出意图
      _exitIntentHint = true;
      _notify();
    }
  }

  void _handleResponseDone(Map<String, dynamic> event) {
    if (_status != RealtimeCallStatus.active) return;
    final usage = _extractUsage(event);
    if (usage != null) {
      final summary = _summarizeUsage(usage);
      final total = _totalTokensOf(usage);
      if (total != null && total > 0) _totalTokens += total;
      final turn = _currentTurn ?? _ensureTurn();
      if (summary.isNotEmpty) turn.usageSummary = summary;
    }
    final turn = _currentTurn;
    if (turn != null) {
      turn.done = true;
      _currentTurn = null;
    }
    _phase = _micMuted ? RealtimeCallPhase.muted : RealtimeCallPhase.listening;
    _notify();
  }

  void _handleResponseCanceled() {
    if (_status != RealtimeCallStatus.active) return;
    final turn = _currentTurn;
    if (turn != null) {
      turn.done = true;
      _currentTurn = null;
    }
    _phase = _micMuted ? RealtimeCallPhase.muted : RealtimeCallPhase.listening;
    _notify();
  }

  void _handleServerError(Map<String, dynamic> event) {
    final code = event['code'] ??
        event['status_code'] ??
        (event['error'] is Map ? (event['error'] as Map)['code'] : null);
    final message = event['message'] ??
        event['error_message'] ??
        (event['error'] is Map
            ? (event['error'] as Map)['message']
            : (event['error'] is String ? event['error'] : null));
    final parts = <String>[];
    if (code != null && '$code'.trim().isNotEmpty) parts.add('错误码 $code');
    if (message != null && '$message'.trim().isNotEmpty) parts.add('$message');
    final detail = parts.isEmpty ? event.toString() : parts.join('：');
    // 鉴权/参数类错误重试无意义；统一报错并收尾，让用户看到原因
    unawaited(_fail('服务端错误：$detail'));
  }

  String _extractEventText(Map<String, dynamic> event) {
    for (final key in const ['text', 'delta', 'transcript', 'content']) {
      final value = event[key];
      if (value is String && value.isNotEmpty) return value;
      if (value is Map) {
        final nested = value['text'] ?? value['transcript'];
        if (nested is String && nested.isNotEmpty) return nested;
      }
    }
    return '';
  }

  Map<String, dynamic>? _extractUsage(dynamic node, [int depth = 0]) {
    if (depth > 4 || node is! Map) return null;
    final usage = node['usage'];
    if (usage is Map) return Map<String, dynamic>.from(usage);
    for (final value in node.values) {
      final found = _extractUsage(value, depth + 1);
      if (found != null) return found;
    }
    return null;
  }

  Map<String, num> _flattenNumbers(dynamic node, [String prefix = '', int depth = 0]) {
    final out = <String, num>{};
    if (depth > 4 || node is! Map) return out;
    node.forEach((key, value) {
      final name = prefix.isEmpty ? '$key' : '$prefix.$key';
      if (value is num) {
        out[name] = value;
      } else if (value is Map) {
        out.addAll(_flattenNumbers(value, name, depth + 1));
      }
    });
    return out;
  }

  String _summarizeUsage(Map<String, dynamic> usage) {
    final flat = _flattenNumbers(usage);
    const preferred = [
      'total_tokens',
      'input_tokens',
      'output_tokens',
      'text_tokens',
      'audio_tokens',
    ];
    final picked = <String, num>{};
    for (final name in preferred) {
      for (final entry in flat.entries) {
        if ((entry.key == name || entry.key.endsWith('.$name')) &&
            !picked.containsKey(name)) {
          picked[name] = entry.value;
          break;
        }
      }
    }
    if (picked.isEmpty) {
      for (final entry in flat.entries.take(4)) {
        picked[entry.key] = entry.value;
      }
    }
    return picked.entries.map((e) => '${e.key}=${e.value}').join(' · ');
  }

  int? _totalTokensOf(Map<String, dynamic> usage) {
    final flat = _flattenNumbers(usage);
    for (final name in const ['total_tokens', 'totalTokens', 'total']) {
      for (final entry in flat.entries) {
        if (entry.key == name || entry.key.endsWith('.$name')) {
          return entry.value.round();
        }
      }
    }
    final input = flat.entries
        .where((e) => e.key == 'input_tokens' || e.key.endsWith('.input_tokens'))
        .map((e) => e.value)
        .firstOrNull;
    final output = flat.entries
        .where((e) => e.key == 'output_tokens' || e.key.endsWith('.output_tokens'))
        .map((e) => e.value)
        .firstOrNull;
    if (input != null || output != null) {
      return ((input ?? 0) + (output ?? 0)).round();
    }
    return null;
  }

  // ── 上行音频 ────────────────────────────────────────────────────────────

  void _startFramePump() {
    _frameTimer ??= Timer.periodic(frameInterval, (_) => _sendInputFrame());
  }

  void _stopFramePump() {
    _frameTimer?.cancel();
    _frameTimer = null;
  }

  void _sendInputFrame() {
    if (_disposed || _status != RealtimeCallStatus.active || _micMuted) return;
    final frame = _takeFrame() ?? _silenceFrame;
    _sendRaw({
      'type': 'input_audio_buffer.append',
      'audio': base64Encode(frame),
    });
  }

  void _onMicData(Uint8List chunk) {
    if (_disposed || _status != RealtimeCallStatus.active || _micMuted) return;
    if (chunk.isEmpty) return;
    _appendMicBytes(chunk);
    final level = _peakOf(chunk);
    final nowMs = _clock().millisecondsSinceEpoch;
    if ((level - _micLevel).abs() >= 0.06 && nowMs - _lastLevelNotifyMs >= 80) {
      _micLevel = level;
      _lastLevelNotifyMs = nowMs;
      _notify();
    }
  }

  void _appendMicBytes(Uint8List bytes) {
    _pcmChunks.add(bytes);
    _pcmBuffered += bytes.length;
    while (_pcmBuffered > maxMicBufferBytes && _pcmChunks.isNotEmpty) {
      final dropped = _pcmChunks.removeAt(0);
      _pcmBuffered -= dropped.length;
    }
  }

  Uint8List? _takeFrame() {
    if (_pcmBuffered < inputFrameBytes) return null;
    final frame = Uint8List(inputFrameBytes);
    var offset = 0;
    while (offset < inputFrameBytes && _pcmChunks.isNotEmpty) {
      final chunk = _pcmChunks.first;
      final take = (inputFrameBytes - offset).clamp(0, chunk.length);
      frame.setRange(offset, offset + take, chunk);
      offset += take;
      _pcmBuffered -= take;
      if (take == chunk.length) {
        _pcmChunks.removeAt(0);
      } else {
        _pcmChunks[0] = Uint8List.sublistView(chunk, take);
      }
    }
    return frame;
  }

  double _peakOf(Uint8List pcm16) {
    final bytes = ByteData.sublistView(pcm16);
    var peak = 0;
    for (var i = 0; i + 1 < pcm16.length; i += 2) {
      final sample = bytes.getInt16(i, Endian.little).abs();
      if (sample > peak) peak = sample;
    }
    return (peak / 32768.0).clamp(0.0, 1.0);
  }

  String _friendlyError(Object error) {
    if (error is UnsupportedError) return error.message ?? '$error';
    var text = '$error';
    for (final prefix in const [
      'WebSocketChannelException: ',
      'WebSocketException: ',
      'Exception: ',
    ]) {
      if (text.startsWith(prefix)) text = text.substring(prefix.length);
    }
    return text.trim();
  }

  @override
  void dispose() {
    _disposed = true;
    _connectTimer?.cancel();
    _connectTimer = null;
    _stopFramePump();
    _callTimer?.cancel();
    _callTimer = null;
    final closed = _closedCompleter;
    if (closed != null && !closed.isCompleted) closed.complete();
    final sub = _msgSub;
    _msgSub = null;
    unawaited(sub?.cancel());
    unawaited(_mic.stop().then<void>((_) {}, onError: (Object _) {}));
    unawaited(_speaker.stop().then<void>((_) {}, onError: (Object _) {}));
    unawaited(_transport.close().then<void>((_) {}, onError: (Object _) {}));
    super.dispose();
  }
}