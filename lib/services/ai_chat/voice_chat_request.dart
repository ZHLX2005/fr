import 'tts/tts_config.dart';

/// 一次语音聊天请求的完整快照。
///
/// 主 isolate 与后台前台服务 isolate 之间通过 JSON 传递它（不共享内存）：
///  - [token]：业务后端 Bearer（OIDC 登录换来的本系统 JWT）
///  - [baseUrl]：业务后端地址（devctr）
///  - LLM 配置（apiKey / model / llmBaseUrl / type）：客户端上传，服务端不落库
///  - [tts]：TTS 配置（MiniMax 密钥 / baseURL / 模型 / 音色），同样客户端上传
class VoiceChatRequest {
  final String baseUrl;
  final String token;
  final String prompt;
  final String? sessionId;
  final bool regenerate;
  final String apiKey;
  final String model;
  final String llmBaseUrl;
  final String type;
  final TtsConfig tts;

  const VoiceChatRequest({
    required this.baseUrl,
    required this.token,
    required this.prompt,
    this.sessionId,
    this.regenerate = false,
    required this.apiKey,
    this.model = '',
    this.llmBaseUrl = '',
    this.type = 'claude',
    this.tts = const TtsConfig(),
  });

  /// 发给后端 `/api/v1/ai/voice/chat/stream` 的请求体。
  Map<String, dynamic> toSseBody() => {
        'prompt': prompt,
        if (sessionId != null && sessionId!.isNotEmpty) 'sessionId': sessionId,
        if (regenerate) 'regenerate': true,
        'apiKey': apiKey,
        if (model.isNotEmpty) 'model': model,
        if (llmBaseUrl.isNotEmpty) 'baseURL': llmBaseUrl,
        if (type.isNotEmpty) 'type': type,
      };

  Map<String, dynamic> toMap() => {
        'baseUrl': baseUrl,
        'token': token,
        'prompt': prompt,
        'sessionId': sessionId,
        'regenerate': regenerate,
        'apiKey': apiKey,
        'model': model,
        'llmBaseUrl': llmBaseUrl,
        'type': type,
        'tts': tts.toJson(),
      };

  factory VoiceChatRequest.fromMap(Map<String, dynamic> map) {
    final ttsRaw = map['tts'];
    return VoiceChatRequest(
      baseUrl: map['baseUrl'] as String? ?? '',
      token: map['token'] as String? ?? '',
      prompt: map['prompt'] as String? ?? '',
      sessionId: map['sessionId'] as String?,
      regenerate: map['regenerate'] as bool? ?? false,
      apiKey: map['apiKey'] as String? ?? '',
      model: map['model'] as String? ?? '',
      llmBaseUrl: map['llmBaseUrl'] as String? ?? '',
      type: map['type'] as String? ?? 'claude',
      tts: ttsRaw is Map
          ? TtsConfig.fromJson(Map<String, dynamic>.from(ttsRaw))
          : const TtsConfig(),
    );
  }
}
