import 'dart:convert';

/// AI 聊天消息模型
class AIChatMessage {
  final String id;
  final String role; // 'user' or 'assistant'
  final String content;
  final DateTime timestamp;
  final bool isLoading; // 是否正在加载中

  /// 用户对这条助手回复的评价：'up' / 'down' / null（未评）。
  /// 随消息一起持久化（反馈第 11 轮：气泡工具栏点赞/点踩）。
  final String? feedback;

  AIChatMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.timestamp,
    this.isLoading = false,
    this.feedback,
  });

  static int _idSeq = 0;

  /// 消息唯一 id：毫秒时间戳 + 进程内自增序号。
  /// 纯毫秒时间戳在同毫秒内会串号（用户消息与 loading 气泡背靠背创建
  /// 几乎必然同毫秒），导致反馈/重新生成按 id 命中错误消息。
  static String _nextId() =>
      '${DateTime.now().millisecondsSinceEpoch}_${_idSeq++}';

  factory AIChatMessage.user(String content) {
    return AIChatMessage(
      id: _nextId(),
      role: 'user',
      content: content,
      timestamp: DateTime.now(),
    );
  }

  factory AIChatMessage.assistant(String content) {
    return AIChatMessage(
      id: _nextId(),
      role: 'assistant',
      content: content,
      timestamp: DateTime.now(),
    );
  }

  factory AIChatMessage.loading() {
    return AIChatMessage(
      id: _nextId(),
      role: 'assistant',
      content: '',
      timestamp: DateTime.now(),
      isLoading: true,
    );
  }

  AIChatMessage copyWith({
    String? id,
    String? role,
    String? content,
    DateTime? timestamp,
    bool? isLoading,
    String? feedback,
    bool clearFeedback = false,
  }) {
    return AIChatMessage(
      id: id ?? this.id,
      role: role ?? this.role,
      content: content ?? this.content,
      timestamp: timestamp ?? this.timestamp,
      isLoading: isLoading ?? this.isLoading,
      feedback: clearFeedback ? null : (feedback ?? this.feedback),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'role': role,
      'content': content,
      'timestamp': timestamp.toIso8601String(),
      'isLoading': isLoading,
      if (feedback != null) 'feedback': feedback,
    };
  }

  factory AIChatMessage.fromJson(Map<String, dynamic> json) {
    return AIChatMessage(
      id: json['id'] as String,
      role: json['role'] as String,
      content: json['content'] as String,
      timestamp: DateTime.parse(json['timestamp'] as String),
      isLoading: json['isLoading'] as bool? ?? false,
      feedback: json['feedback'] as String?,
    );
  }

  static String encodeList(List<AIChatMessage> messages) {
    return jsonEncode(messages.map((e) => e.toJson()).toList());
  }

  static List<AIChatMessage> decodeList(String jsonString) {
    final List<dynamic> jsonList = jsonDecode(jsonString);
    return jsonList.map((e) => AIChatMessage.fromJson(e)).toList();
  }
}

/// AI 设置模型（仅 LLM 供应商配置；全部由客户端上传，服务端不落库）。
///
/// 已移除旧的数据库连接配置（dbHost/dbPort/...）——那是运动事件记录 Agent
/// 时代遗留的 SQL 工具配置，该链路已下线。
class AISettings {
  final String apiKey;
  final String model;
  final String baseURL;
  final String type;

  AISettings({
    this.apiKey = '',
    this.model = '',
    this.baseURL = '',
    this.type = 'claude',
  });

  bool get isConfigured => apiKey.isNotEmpty;

  AISettings copyWith({
    String? apiKey,
    String? model,
    String? baseURL,
    String? type,
  }) {
    return AISettings(
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
      baseURL: baseURL ?? this.baseURL,
      type: type ?? this.type,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'apiKey': apiKey,
      'model': model,
      'baseURL': baseURL,
      'type': type,
    };
  }

  factory AISettings.fromJson(Map<String, dynamic> json) {
    return AISettings(
      apiKey: json['apiKey'] as String? ?? '',
      model: json['model'] as String? ?? '',
      baseURL: json['baseURL'] as String? ?? '',
      type: json['type'] as String? ?? 'claude',
    );
  }

  static String encode(AISettings settings) {
    return jsonEncode(settings.toJson());
  }

  static AISettings decode(String jsonString) {
    return AISettings.fromJson(jsonDecode(jsonString));
  }
}
