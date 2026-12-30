// AI 语音聊天端点模型（对应后端 `/api/v1/ai/voice/*`）。

/// SSE 流式事件。
class VoiceChatStreamEvent {
  /// session | delta | done | error
  final String type;
  final int? sessionId;
  final int? messageId;
  final String? delta;
  final String? error;

  const VoiceChatStreamEvent({
    required this.type,
    this.sessionId,
    this.messageId,
    this.delta,
    this.error,
  });

  factory VoiceChatStreamEvent.fromData(String? event, Map<String, dynamic> data) {
    final type = (event != null && event.isNotEmpty)
        ? event
        : (data['type'] as String? ?? 'delta');
    int? asInt(dynamic v) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    return VoiceChatStreamEvent(
      type: type,
      sessionId: asInt(data['sessionId']),
      messageId: asInt(data['messageId']),
      delta: data['delta'] as String?,
      error: data['error'] as String?,
    );
  }

  @override
  String toString() =>
      'VoiceChatStreamEvent($type, session=$sessionId, msg=$messageId, '
      'deltaLen=${delta?.length ?? 0}, error=$error)';
}

class VoiceChatSession {
  final int id;
  final String title;
  final String createdAt;
  final String updatedAt;

  const VoiceChatSession({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
  });

  factory VoiceChatSession.fromJson(Map<String, dynamic> json) =>
      VoiceChatSession(
        id: (json['id'] as num?)?.toInt() ?? 0,
        title: json['title'] as String? ?? '',
        createdAt: json['createdAt'] as String? ?? '',
        updatedAt: json['updatedAt'] as String? ?? '',
      );
}

class VoiceChatSessionListResponse {
  final List<VoiceChatSession> sessions;

  /// 下一页游标；空 = 没有更多（服务端 keyset 游标分页）。
  final String nextCursor;

  /// 是否还有下一页。
  final bool hasMore;

  const VoiceChatSessionListResponse({
    required this.sessions,
    this.nextCursor = '',
    this.hasMore = false,
  });

  factory VoiceChatSessionListResponse.fromJson(Map<String, dynamic> json) {
    final raw = json['sessions'];
    final list = raw is List
        ? raw
            .whereType<Map>()
            .map((e) => VoiceChatSession.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <VoiceChatSession>[];
    final nextCursor = json['nextCursor'] as String? ?? '';
    return VoiceChatSessionListResponse(
      sessions: list,
      nextCursor: nextCursor,
      hasMore: json['hasMore'] as bool? ?? nextCursor.isNotEmpty,
    );
  }
}

class VoiceChatMessage {
  final int id;
  final String role;
  final String content;
  final String createdAt;

  const VoiceChatMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.createdAt,
  });

  factory VoiceChatMessage.fromJson(Map<String, dynamic> json) =>
      VoiceChatMessage(
        id: (json['id'] as num?)?.toInt() ?? 0,
        role: json['role'] as String? ?? '',
        content: json['content'] as String? ?? '',
        createdAt: json['createdAt'] as String? ?? '',
      );
}

class VoiceChatMessagesResponse {
  final int sessionId;
  final List<VoiceChatMessage> messages;

  const VoiceChatMessagesResponse({
    required this.sessionId,
    required this.messages,
  });

  factory VoiceChatMessagesResponse.fromJson(Map<String, dynamic> json) {
    final raw = json['messages'];
    final list = raw is List
        ? raw
            .whereType<Map>()
            .map((e) => VoiceChatMessage.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <VoiceChatMessage>[];
    return VoiceChatMessagesResponse(
      sessionId: (json['sessionId'] as num?)?.toInt() ?? 0,
      messages: list,
    );
  }
}

class VoiceChatDeleteResponse {
  final bool success;

  const VoiceChatDeleteResponse({required this.success});

  factory VoiceChatDeleteResponse.fromJson(Map<String, dynamic> json) =>
      VoiceChatDeleteResponse(success: json['success'] as bool? ?? false);
}
