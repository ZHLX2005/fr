import 'package:http/http.dart' as http;

import '../../api_client.dart';
import '../../api_config.dart';
import '../../api_response.dart';
import '../../token/token_manager.dart';
import 'voice_chat_models.dart';
import 'voice_chat_sse.dart';

export 'voice_chat_models.dart';
export 'voice_chat_sse.dart' show VoiceChatHttpException;

/// AI 语音聊天助手端点（后端 `/api/v1/ai/voice/*`）。
///
///  - `chatStream`：SSE 流式对话（服务端按登录用户持久化会话历史）
///  - `listSessions` / `messages` / `deleteSession`：会话管理（走统一 ApiClient）
///
/// SSE 需要边收边解析，不能走 [ApiClient] 的整包 JSON 链路；这里自持流式
/// http 客户端并手动带 `Authorization: Bearer <业务 JWT>`（401 时用
/// [TokenManager.tryRefresh] 静默重铸一次后重试）。
class VoiceChatEndpoint {
  final ApiConfig _config;
  final ApiClient _client;
  final TokenManager _tokens;
  final http.Client Function() _streamClientFactory;

  VoiceChatEndpoint({
    required ApiConfig config,
    required ApiClient client,
    required TokenManager tokens,
    http.Client Function()? streamClientFactory,
  })  : _config = config,
        _client = client,
        _tokens = tokens,
        _streamClientFactory = streamClientFactory ?? http.Client.new;

  /// 当前业务 token（后台前台服务模式需要把 token 一并交给后台 isolate）。
  Future<String?> readAccessToken() => _tokens.accessToken;

  String get baseUrl => _config.baseUrl;

  /// 发起一次流式对话。
  ///
  /// 事件顺序：session（会话 ID）→ delta…（文本增量）→ done / error。
  Stream<VoiceChatStreamEvent> chatStream({
    required String prompt,
    String? sessionId,
    bool regenerate = false,
    required String apiKey,
    String? model,
    String? baseUrl,
    String type = 'claude',
  }) async* {
    final body = <String, dynamic>{
      'prompt': prompt,
      if (sessionId != null && sessionId.isNotEmpty) 'sessionId': sessionId,
      if (regenerate) 'regenerate': true,
      'apiKey': apiKey,
      if (model != null && model.isNotEmpty) 'model': model,
      if (baseUrl != null && baseUrl.isNotEmpty) 'baseURL': baseUrl,
      if (type.isNotEmpty) 'type': type,
    };
    final token = await _tokens.accessToken ?? '';
    try {
      // 注意：不能用 yield* 直接透传 —— async* 里子流的错误不会在 yield*
      // 处抛出，这里用 await for 把 HTTP 错误接进 catch 才能做 401 重试。
      await for (final ev in streamVoiceChatSse(
        baseUrl: _config.baseUrl,
        token: token,
        body: body,
        clientFactory: _streamClientFactory,
      )) {
        yield ev;
      }
    } on VoiceChatHttpException catch (e) {
      if (e.statusCode != 401) rethrow;
      final refreshed = await _tokens.tryRefresh();
      if (!refreshed) rethrow;
      final newToken = await _tokens.accessToken ?? '';
      await for (final ev in streamVoiceChatSse(
        baseUrl: _config.baseUrl,
        token: newToken,
        body: body,
        clientFactory: _streamClientFactory,
      )) {
        yield ev;
      }
    }
  }

  Future<ApiResponse<VoiceChatSessionListResponse>> listSessions({
    int limit = 50,
    String? cursor,
  }) {
    final query = <String>['limit=$limit'];
    if (cursor != null && cursor.isNotEmpty) {
      query.add('cursor=${Uri.encodeQueryComponent(cursor)}');
    }
    return _client.request<VoiceChatSessionListResponse>(
      method: 'GET',
      path: '/api/v1/ai/voice/sessions?${query.join('&')}',
      fromJson: (json) => VoiceChatSessionListResponse.fromJson(json),
    );
  }

  Future<ApiResponse<VoiceChatMessagesResponse>> messages(
    int sessionId, {
    int limit = 200,
  }) =>
      _client.request<VoiceChatMessagesResponse>(
        method: 'GET',
        path: '/api/v1/ai/voice/sessions/$sessionId/messages?limit=$limit',
        fromJson: (json) => VoiceChatMessagesResponse.fromJson(json),
      );

  Future<ApiResponse<VoiceChatDeleteResponse>> deleteSession(int sessionId) =>
      _client.request<VoiceChatDeleteResponse>(
        method: 'DELETE',
        path: '/api/v1/ai/voice/sessions/$sessionId',
        fromJson: (json) => VoiceChatDeleteResponse.fromJson(json),
      );
}
