import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/goframe/ai/voice_chat_endpoint.dart';
import '../background/voice_background_bridge.dart';
import 'ai_chat_models.dart';
import 'tts/speech_player.dart';
import 'tts/tts_config.dart';
import 'voice_chat_pipeline.dart';
import 'voice_chat_request.dart';

/// 语音聊天 Provider（原 Agent 页面背后的状态机，已彻底重构为普通多轮聊天）。
///
/// 职责：
///  - 本地持久化消息（展示用），服务端持久化会话与历史（续聊依据）
///  - SSE 流式接收助手回复，边收边渲染
///  - 助手回复按句切分 → MiniMax TTS 合成 → 顺序播报（配置由客户端持有并随
///    每次请求传入，服务端不接触 TTS 密钥）
///  - 后台语音输出开关：开启后把整轮流水线交给 Android 前台服务 isolate，
///    退出 App 后仍会继续播报当前回复
class AgentChatProvider with ChangeNotifier {
  static const String _messagesKey = 'agent_chat_messages';
  static const String _settingsKey = 'ai_chat_settings'; // 复用 AI 聊天设置
  static const String _ttsKey = 'ai_tts_settings'; // TTS 配置
  static const String _sessionIdKey = 'agent_session_id';

  static const int _sessionsPageSize = 30;

  final VoiceChatEndpoint? _endpoint;

  /// 可注入的语音播报器（测试用；生产为 null，由 pipeline 按需创建）。
  final VoiceSpeechPlayer? _speechPlayer;

  List<AIChatMessage> _messages = [];
  AISettings _settings = AISettings();
  TtsConfig _ttsSettings = const TtsConfig();
  bool _isLoading = false;
  bool _isSpeaking = false;
  String? _error;
  String _sessionId = '';
  bool _settingsLoaded = false;

  // 服务端会话列表（游标分页：首屏 + 加载更多）
  List<VoiceChatSession> _sessions = [];
  String _sessionsNextCursor = '';
  bool _sessionsHasMore = false;
  bool _sessionsLoading = false;
  bool _sessionsLoadingMore = false;
  String? _sessionsError;

  /// 当前正在朗读的助手消息 id（工具栏点「朗读」后置上，播完清空）。
  String? _speakingMessageId;

  VoiceChatPipeline? _pipeline;
  StreamSubscription<Map<String, dynamic>>? _bgSub;

  AgentChatProvider({VoiceChatEndpoint? endpoint, VoiceSpeechPlayer? speechPlayer})
      : _endpoint = endpoint,
        _speechPlayer = speechPlayer {
    _loadSettings();
    _loadTtsSettings();
    _loadMessages();
    _loadSessionId();
  }

  List<AIChatMessage> get messages => _messages;
  AISettings get settings => _settings;
  TtsConfig get ttsSettings => _ttsSettings;
  bool get isLoading => _isLoading;
  bool get isSpeaking => _isSpeaking;
  String? get error => _error;
  bool get isConfigured => _settings.isConfigured;
  String get sessionId => _sessionId;
  bool get settingsLoaded => _settingsLoaded;

  // ---- 会话列表（游标分页）----

  List<VoiceChatSession> get sessions => _sessions;
  bool get hasMoreSessions => _sessionsHasMore;
  bool get sessionsLoading => _sessionsLoading;
  bool get sessionsLoadingMore => _sessionsLoadingMore;
  String? get sessionsError => _sessionsError;

  /// 该消息是否正在被朗读（工具栏扬声器按钮的选中态）。
  bool isSpeakingMessage(String messageId) =>
      _speakingMessageId == messageId && _isSpeaking;

  /// 刷新会话列表首页（最近活跃倒序）。
  Future<void> refreshSessions() async {
    final ep = _endpoint;
    if (ep == null || _sessionsLoading) return;
    _sessionsLoading = true;
    notifyListeners();
    try {
      final res = await ep.listSessions(limit: _sessionsPageSize);
      if (res.isSuccess && res.data != null) {
        _sessions = res.data!.sessions;
        _sessionsNextCursor = res.data!.nextCursor;
        _sessionsHasMore = res.data!.hasMore;
        _sessionsError = null;
      } else {
        _sessionsError = res.message.isNotEmpty ? res.message : '加载会话列表失败';
      }
    } catch (e) {
      _sessionsError = '$e';
      debugPrint('[voice-chat] refresh sessions failed: $e');
    } finally {
      _sessionsLoading = false;
      notifyListeners();
    }
  }

  /// 按游标加载下一页会话，追加到列表尾部（按 id 去重）。
  Future<void> loadMoreSessions() async {
    final ep = _endpoint;
    if (ep == null ||
        !_sessionsHasMore ||
        _sessionsLoading ||
        _sessionsLoadingMore) {
      return;
    }
    _sessionsLoadingMore = true;
    notifyListeners();
    try {
      final res = await ep.listSessions(
        limit: _sessionsPageSize,
        cursor: _sessionsNextCursor,
      );
      if (res.isSuccess && res.data != null) {
        final existing = _sessions.map((s) => s.id).toSet();
        _sessions = [
          ..._sessions,
          ...res.data!.sessions.where((s) => !existing.contains(s.id)),
        ];
        _sessionsNextCursor = res.data!.nextCursor;
        _sessionsHasMore = res.data!.hasMore;
        _sessionsError = null;
      } else {
        _sessionsError = res.message.isNotEmpty ? res.message : '加载更多会话失败';
      }
    } catch (e) {
      _sessionsError = '$e';
      debugPrint('[voice-chat] load more sessions failed: $e');
    } finally {
      _sessionsLoadingMore = false;
      notifyListeners();
    }
  }

  /// 进入某个历史会话：从服务端拉取消息并替换本地列表，后续续聊沿用该 sessionId。
  Future<void> openSession(int sessionId) async {
    final ep = _endpoint;
    if (ep == null) return;
    if (_isLoading) await stop();
    await _stopAudio();
    try {
      final res = await ep.messages(sessionId);
      if (!res.isSuccess || res.data == null) {
        _error = res.message.isNotEmpty ? res.message : '加载会话失败';
        notifyListeners();
        return;
      }
      _sessionId = '$sessionId';
      await _saveSessionId();
      _messages = [
        for (final m in res.data!.messages)
          AIChatMessage(
            id: 'srv-${m.id}',
            role: m.role == 'user' ? 'user' : 'assistant',
            content: m.content,
            timestamp: DateTime.tryParse(m.createdAt)?.toLocal() ?? DateTime.now(),
          ),
      ];
      _error = null;
      await _saveMessages();
      notifyListeners();
    } catch (e) {
      _error = '$e';
      debugPrint('[voice-chat] open session failed: $e');
      notifyListeners();
    }
  }

  /// 新建空白会话（左上角「新建会话」）：保留服务端旧会话在列表里，只切到新会话。
  Future<void> newSession() async {
    await stop();
    _messages.clear();
    _sessionId = '';
    _error = null;
    await _saveSessionId();
    await _saveMessages();
    notifyListeners();
  }

  /// 删除一条服务端会话；若删的是当前会话则同时清空当前对话。
  Future<void> deleteSession(int sessionId) async {
    final ep = _endpoint;
    if (ep == null) return;
    if (_sessionId == '$sessionId') {
      await stop();
      _messages.clear();
      _sessionId = '';
      await _saveSessionId();
      await _saveMessages();
    }
    try {
      await ep.deleteSession(sessionId);
    } catch (e) {
      debugPrint('[voice-chat] delete session failed: $e');
    }
    _sessions.removeWhere((s) => s.id == sessionId);
    notifyListeners();
    unawaited(refreshSessions());
  }

  /// 工具栏「朗读」：朗读某条助手回复；再点同一按钮则停止播报。
  Future<void> speakMessage(String messageId) async {
    final idx = _messages.indexWhere((m) => m.id == messageId);
    if (idx < 0) return;
    final content = _messages[idx].content.trim();
    if (content.isEmpty) return;
    if (isSpeakingMessage(messageId)) {
      await _stopAudio();
      _speakingMessageId = null;
      _setSpeaking(false);
      notifyListeners();
      return;
    }
    if (_isLoading) {
      _error = '正在生成回复，请稍候';
      notifyListeners();
      return;
    }
    if (!_ttsSettings.canSynthesize) {
      _error = '请先在设置中开启语音合成并配置音色与密钥';
      notifyListeners();
      return;
    }
    await _stopAudio();
    _speakingMessageId = messageId;
    final pipeline = _ensurePipeline();
    unawaited(() async {
      try {
        await pipeline.speak(content, _ttsSettings);
      } catch (e) {
        debugPrint('[voice-chat] speak message failed: $e');
        _error = '$e';
      } finally {
        if (_speakingMessageId == messageId) {
          _speakingMessageId = null;
          _setSpeaking(false);
          notifyListeners();
        }
      }
    }());
  }

  // ---- 配置加载 ----

  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_settingsKey);
      if (raw != null && raw.isNotEmpty) {
        _settings = AISettings.decode(raw);
      }
    } catch (e) {
      debugPrint('加载 Agent 设置失败: $e');
    } finally {
      _settingsLoaded = true;
      notifyListeners();
    }
  }

  Future<void> _loadTtsSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_ttsKey);
      if (raw != null && raw.isNotEmpty) {
        _ttsSettings = TtsConfig.decode(raw);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('加载 TTS 设置失败: $e');
    }
  }

  /// 设置页保存后刷新（AIChatProvider 更新了 SharedPreferences）。
  Future<void> refreshSettings() async {
    await _loadSettings();
    await _loadTtsSettings();
  }

  /// 更新 TTS 配置（设置页或快捷开关调用）。
  Future<void> updateTtsSettings(TtsConfig config) async {
    _ttsSettings = config;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_ttsKey, TtsConfig.encode(config));
    } catch (e) {
      debugPrint('保存 TTS 设置失败: $e');
    }
    notifyListeners();
  }

  // ---- 本地消息 / 会话持久化 ----

  Future<void> _loadMessages() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_messagesKey);
      if (raw != null && raw.isNotEmpty) {
        _messages = AIChatMessage.decodeList(raw);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('加载 Agent 聊天消息失败: $e');
    }
  }

  Future<void> _saveMessages() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_messagesKey, AIChatMessage.encodeList(_messages));
    } catch (e) {
      debugPrint('保存 Agent 聊天消息失败: $e');
    }
  }

  Future<void> _loadSessionId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final sid = prefs.getString(_sessionIdKey) ?? '';
      if (sid.isNotEmpty) {
        _sessionId = sid;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('加载 sessionId 失败: $e');
    }
  }

  Future<void> _saveSessionId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_sessionIdKey, _sessionId);
    } catch (e) {
      debugPrint('保存 sessionId 失败: $e');
    }
  }

  // ---- 发送 / 生成 ----

  Future<void> sendEvent(String content) async {
    final text = content.trim();
    if (text.isEmpty || _isLoading) return;
    if (!_settings.isConfigured) {
      _error = '请先配置 API Key';
      notifyListeners();
      return;
    }
    await _stopAudio();

    final userMessage = AIChatMessage.user(text);
    _messages.add(userMessage);
    notifyListeners();
    await _saveMessages();

    await _requestReply(
      prompt: text,
      regenerate: false,
    );
  }

  /// 重新生成指定助手回复：删掉该气泡及其后的消息，复用它前面那条用户消息。
  ///
  /// 有服务端会话时走 `regenerate=true`（服务端重答最后一条用户消息，不重复
  /// 落库用户消息）；没有会话（纯本地旧消息）时按普通新消息重发。
  Future<void> regenerate(String assistantId) async {
    if (_isLoading) return;
    final idx = _messages.indexWhere((m) => m.id == assistantId);
    if (idx < 0) return;
    String? prompt;
    for (var i = idx - 1; i >= 0; i--) {
      final m = _messages[i];
      if (m.role == 'user' && m.content.isNotEmpty) {
        prompt = m.content;
        break;
      }
    }
    if (prompt == null) return;

    await _stopAudio();
    _messages.removeRange(idx, _messages.length);
    notifyListeners();
    await _saveMessages();

    final canRegenerateOnServer = _sessionId.isNotEmpty;
    await _requestReply(
      prompt: canRegenerateOnServer ? '' : prompt,
      regenerate: canRegenerateOnServer,
    );
  }

  /// 停止生成 + 停止朗读。
  Future<void> stop() async {
    final loading = _messages.lastIndexWhere((m) => m.isLoading);
    await _stopAudio();
    if (loading >= 0) {
      final m = _messages[loading];
      _messages[loading] = m.copyWith(isLoading: false);
    }
    _isLoading = false;
    _speakingMessageId = null;
    _setSpeaking(false);
    notifyListeners();
    await _saveMessages();
  }

  Future<void> _requestReply({
    required String prompt,
    required bool regenerate,
  }) async {
    if (_endpoint == null) {
      _error = '未连接语音聊天服务';
      final msg = AIChatMessage.assistant('请求失败：未连接语音聊天服务');
      _messages.add(msg);
      notifyListeners();
      await _saveMessages();
      return;
    }

    final loadingMessage = AIChatMessage.loading();
    _messages.add(loadingMessage);
    _isLoading = true;
    _error = null;
    notifyListeners();
    await _saveMessages();

    _cancelSubscriptions();

    final useBackground = _shouldUseBackground();
    if (useBackground) {
      final ok = await _startBackgroundReply(
        prompt: prompt,
        regenerate: regenerate,
      );
      if (ok) return;
      // 后台服务起不来 → 退化为进程内对话（仍会播报，只是不防杀进程）
    }

    final pipeline = _ensurePipeline();
    final req = VoiceChatRequest(
      baseUrl: _endpoint.baseUrl,
      token: '',
      prompt: prompt,
      sessionId: _sessionId.isEmpty ? null : _sessionId,
      regenerate: regenerate,
      apiKey: _settings.apiKey,
      model: _settings.model,
      llmBaseUrl: _settings.baseURL,
      type: _settings.type,
      tts: _ttsSettings,
    );
    unawaited(pipeline.run(req).catchError((Object e) {
      _onVoiceEvent({'type': 'error', 'error': '$e'});
    }));
  }

  bool _shouldUseBackground() {
    if (kIsWeb) return false;
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    final t = _ttsSettings;
    return t.enabled && t.backgroundOutput && t.canSynthesize;
  }

  Future<bool> _startBackgroundReply({
    required String prompt,
    required bool regenerate,
  }) async {
    final ep = _endpoint;
    if (ep == null) return false;
    try {
      await VoiceBackgroundBridge.instance.ensureReady(const Duration(seconds: 10));
      final token = await ep.readAccessToken() ?? '';
      final req = VoiceChatRequest(
        baseUrl: ep.baseUrl,
        token: token,
        prompt: prompt,
        sessionId: _sessionId.isEmpty ? null : _sessionId,
        regenerate: regenerate,
        apiKey: _settings.apiKey,
        model: _settings.model,
        llmBaseUrl: _settings.baseURL,
        type: _settings.type,
        tts: _ttsSettings,
      );
      _bgSub = VoiceBackgroundBridge.instance.events.listen(_onVoiceEvent);
      await VoiceBackgroundBridge.instance.start(req);
      return true;
    } catch (e) {
      debugPrint('[voice-chat] 后台语音启动失败，降级为前台: $e');
      _bgSub?.cancel();
      _bgSub = null;
      return false;
    }
  }

  VoiceChatPipeline _ensurePipeline() {
    return _pipeline ??= VoiceChatPipeline(
      onEvent: _onVoiceEvent,
      speechPlayer: _speechPlayer,
      streamFactory: (req) {
        final ep = _endpoint;
        if (ep == null) {
          return Stream<VoiceChatStreamEvent>.error(StateError('未配置语音聊天端点'));
        }
        return ep.chatStream(
          prompt: req.prompt,
          sessionId: req.sessionId,
          regenerate: req.regenerate,
          apiKey: req.apiKey,
          model: req.model,
          baseUrl: req.llmBaseUrl,
          type: req.type,
        );
      },
    );
  }

  /// 统一处理前台流水线与后台 isolate 回传的事件。
  void _onVoiceEvent(Map<String, dynamic> e) {
    final type = e['type'] as String? ?? '';
    switch (type) {
      case 'session':
        final sid = e['sessionId']?.toString() ?? '';
        if (sid.isNotEmpty && sid != _sessionId) {
          _sessionId = sid;
          unawaited(_saveSessionId());
        }
        break;
      case 'delta':
        _appendDelta(e['delta'] as String? ?? '');
        break;
      case 'done':
        _completeReply(error: null);
        break;
      case 'error':
        _completeReply(error: e['error'] as String? ?? '请求失败');
        break;
      case 'speaking':
        final speaking = e['speaking'] == true;
        _setSpeaking(speaking);
        if (!speaking) _speakingMessageId = null;
        break;
      case 'tts_error':
        debugPrint('[voice-chat] tts error: ${e['error']}');
        break;
    }
  }

  void _appendDelta(String delta) {
    if (delta.isEmpty) return;
    final idx = _messages.lastIndexWhere((m) => m.isLoading);
    if (idx >= 0) {
      final m = _messages[idx];
      _messages[idx] = m.copyWith(content: m.content + delta);
    } else {
      _messages.add(AIChatMessage.assistant(delta));
    }
    notifyListeners();
  }

  void _completeReply({String? error}) {
    final idx = _messages.lastIndexWhere((m) => m.isLoading);
    if (idx >= 0) {
      final m = _messages[idx];
      var content = m.content;
      if (content.isEmpty && error != null) {
        content = '请求失败: $error';
      }
      _messages[idx] = m.copyWith(content: content, isLoading: false);
    } else if (error != null) {
      _messages.add(AIChatMessage.assistant('请求失败: $error'));
    }
    _error = error;
    _isLoading = false;
    if (error != null) {
      _bgSub?.cancel();
      _bgSub = null;
    }
    notifyListeners();
    unawaited(_saveMessages());
    if (error == null) {
      unawaited(refreshSessions());
    }
  }

  void _setSpeaking(bool v) {
    if (_isSpeaking == v) return;
    _isSpeaking = v;
    notifyListeners();
  }

  void _cancelSubscriptions() {
    _bgSub?.cancel();
    _bgSub = null;
  }

  Future<void> _stopAudio() async {
    if (_bgSub != null) {
      VoiceBackgroundBridge.instance.stop();
      _bgSub?.cancel();
      _bgSub = null;
    }
    _speakingMessageId = null;
    _setSpeaking(false);
    await _pipeline?.stop();
  }

  /// 点赞/点踩（再点同值即取消）。
  Future<void> setFeedback(String messageId, String? value) async {
    final idx = _messages.indexWhere((m) => m.id == messageId);
    if (idx < 0) return;
    final current = _messages[idx];
    final next = value != null && current.feedback == value ? null : value;
    _messages[idx] = current.copyWith(feedback: next, clearFeedback: next == null);
    notifyListeners();
    await _saveMessages();
  }

  /// 清空聊天记录：同时开始一个新服务端会话（旧会话尽力删除）。
  Future<void> clearMessages() async {
    await stop();
    final oldSession = int.tryParse(_sessionId);
    if (oldSession != null && oldSession > 0 && _endpoint != null) {
      try {
        await _endpoint.deleteSession(oldSession);
      } catch (e) {
        debugPrint('删除服务端会话失败: $e');
      }
    }
    _messages.clear();
    _sessionId = '';
    await _saveSessionId();
    await _saveMessages();
    notifyListeners();
    unawaited(refreshSessions());
  }

  Future<void> deleteMessage(String id) async {
    _messages.removeWhere((m) => m.id == id);
    await _saveMessages();
    notifyListeners();
  }

  @override
  void dispose() {
    _cancelSubscriptions();
    _pipeline?.dispose();
    super.dispose();
  }
}
