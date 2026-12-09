import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../api_client.dart';
import 'ai_chat_models.dart';

/// Agent 聊天 Provider - 管理事件记录 Agent 的状态
class AgentChatProvider with ChangeNotifier {
  static const String _messagesKey = 'agent_chat_messages';
  static const String _settingsKey = 'ai_chat_settings'; // 复用 AI Chat 的设置
  static const String _sessionIdKey = 'agent_session_id';

  List<AIChatMessage> _messages = [];
  AISettings _settings = AISettings();
  bool _isLoading = false;
  String? _error;
  String _sessionId = '';

  List<AIChatMessage> get messages => _messages;
  AISettings get settings => _settings;
  bool get isLoading => _isLoading;
  String? get error => _error;
  bool get isConfigured => _settings.isConfigured;
  String get sessionId => _sessionId;

  AgentChatProvider() {
    _loadSettings();
    _loadMessages();
    _loadSessionId();
  }

  // 加载设置（复用 AIChatProvider 的设置）
  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonString = prefs.getString(_settingsKey);
      if (jsonString != null && jsonString.isNotEmpty) {
        _settings = AISettings.decode(jsonString);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('加载 Agent 设置失败: $e');
    }
  }

  // 加载保存的消息
  Future<void> _loadMessages() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonString = prefs.getString(_messagesKey);
      if (jsonString != null && jsonString.isNotEmpty) {
        _messages = AIChatMessage.decodeList(jsonString);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('加载 Agent 聊天消息失败: $e');
    }
  }

  // 保存消息到本地
  Future<void> _saveMessages() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_messagesKey, AIChatMessage.encodeList(_messages));
    } catch (e) {
      debugPrint('保存 Agent 聊天消息失败: $e');
    }
  }

  // 加载或生成会话ID
  Future<void> _loadSessionId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var sessionId = prefs.getString(_sessionIdKey) ?? '';
      if (sessionId.isEmpty) {
        sessionId = _generateSessionId();
        await prefs.setString(_sessionIdKey, sessionId);
      }
      _sessionId = sessionId;
      debugPrint('Agent sessionId: $_sessionId');
    } catch (e) {
      _sessionId = _generateSessionId();
    }
  }

  // 手动设置会话ID
  Future<void> setSessionId(String sessionId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (sessionId.isEmpty) {
        sessionId = _generateSessionId();
      }
      await prefs.setString(_sessionIdKey, sessionId);
      _sessionId = sessionId;
      notifyListeners();
      debugPrint('Agent sessionId 更新为: $_sessionId');
    } catch (e) {
      debugPrint('保存 sessionId 失败: $e');
    }
  }

  String _generateSessionId() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return 'agent_${now}_${_messages.length}';
  }

  // 发送事件并获取 Agent 响应
  Future<void> sendEvent(String eventDescription) async {
    if (!_settings.isConfigured) {
      _error = '请先配置 API Key';
      notifyListeners();
      return;
    }

    // 添加用户消息
    final userMessage = AIChatMessage.user(eventDescription);
    _messages.add(userMessage);
    notifyListeners();
    await _saveMessages();

    await _requestReply(eventDescription);
  }

  /// 发起一次 Agent 请求：追加 loading 气泡 → 调 API → 用响应（或错误文案）
  /// 替换 loading 气泡。sendEvent 与 [regenerate] 共用这条通路。
  Future<void> _requestReply(String content) async {
    // 添加 loading 消息
    final loadingMessage = AIChatMessage.loading();
    _messages.add(loadingMessage);

    _isLoading = true;
    _error = null;
    notifyListeners();

    await _saveMessages();

    try {
      // 调用后端 Event Record API
      final response = await _callEventRecordAPI(content);

      // 移除 loading 消息
      _messages.remove(loadingMessage);

      if (response != null) {
        // 添加 Agent 响应消息
        final assistantMessage = AIChatMessage.assistant(response);
        _messages.add(assistantMessage);
      } else {
        // 添加错误消息
        final errorMessage = AIChatMessage.assistant(
          '抱歉，请求失败，请检查 API Key 或网络设置',
        );
        _messages.add(errorMessage);
      }
    } catch (e) {
      // 移除 loading 消息
      _messages.remove(loadingMessage);

      final errorMessage = AIChatMessage.assistant('请求出错: $e');
      _messages.add(errorMessage);
      _error = e.toString();
    }

    _isLoading = false;
    notifyListeners();
    await _saveMessages();
  }

  /// 重新生成指定助手回复（对齐 pi 第 17 次复评 P-5 的招牌动作）：
  /// 删掉该助手气泡，复用它前一条用户消息的原文重新请求——**不**重复追加
  /// 一条一模一样的用户气泡。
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
    _messages.removeAt(idx);
    notifyListeners();
    await _saveMessages();
    await _requestReply(prompt);
  }

  /// 点赞/点踩助手回复（反馈第 11 轮：气泡工具栏）。再点同值即取消；
  /// null 直接清空。评价随消息一起持久化。
  Future<void> setFeedback(String messageId, String? value) async {
    final idx = _messages.indexWhere((m) => m.id == messageId);
    if (idx < 0) return;
    final current = _messages[idx];
    final next = value != null && current.feedback == value ? null : value;
    _messages[idx] = AIChatMessage(
      id: current.id,
      role: current.role,
      content: current.content,
      timestamp: current.timestamp,
      feedback: next,
    );
    notifyListeners();
    await _saveMessages();
  }

  // 调用后端 Event Record API
  Future<String?> _callEventRecordAPI(String eventDescription) async {
    try {
      final url = Uri.parse('${ApiService.baseUrl}/api/v1/ai/event/record');

      final body = {
        'apiKey': _settings.apiKey,
        'eventDescription': eventDescription,
        'sessionId': _sessionId,
        'db': {
          'host': _settings.dbHost,
          'port': _settings.dbPort,
          'database': _settings.dbName,
          'user': _settings.dbUser,
          'password': _settings.dbPassword,
          'type': _settings.dbType,
        },
      };

      final response = await http
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 180));

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        if (json['data'] != null) {
          return json['data']['content'] as String?;
        }
      }

      debugPrint(
        'Event Record API 响应: ${response.statusCode} - ${response.body}',
      );
      return null;
    } catch (e) {
      debugPrint('Event Record API 调用失败: $e');
      return null;
    }
  }

  // 清空聊天记录
  Future<void> clearMessages() async {
    _messages.clear();
    await _saveMessages();
    notifyListeners();
  }

  // 删除单条消息
  Future<void> deleteMessage(String id) async {
    _messages.removeWhere((m) => m.id == id);
    await _saveMessages();
    notifyListeners();
  }

  // 刷新设置（当 AIChatProvider 设置更新时调用）
  Future<void> refreshSettings() async {
    await _loadSettings();
  }
}
