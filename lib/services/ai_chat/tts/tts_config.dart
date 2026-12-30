import 'dart:convert';

/// MiniMax TTS 配置（客户端持有、客户端上传、客户端直连 MiniMax）。
///
/// 配置不存服务端：每次语音合成通过参数显式传给 TTS 客户端（"ctx 传递"模式，
/// 参考仓库里 LLM 配置按请求透传的设计），不读全局单例。
///
/// 字段含义（与 voice 参考脚本一致）：
///  - [tokenPlanKey] MiniMax TokenPlan 订阅密钥（sk-cp-...）：优先使用，走套餐额度
///  - [apiKey]       MiniMax 按量付费 API Key（sk-api-...）：订阅密钥失败时回退
///  - [baseUrl]      接口域名，默认 https://api.minimax.cn
///  - [model]        speech-2.8-hd / speech-2.8-turbo
///  - [voiceId]      音色 ID（系统音色或克隆音色）
///  - [enabled]      是否开启语音合成（实时朗读回复）
///  - [backgroundOutput] 是否开启后台语音输出：开启后语音链路交给 Android
///    前台服务（媒体播放类型）承载，退出 App 仍会继续播报当前回复
class TtsConfig {
  final bool enabled;
  final bool backgroundOutput;
  final String tokenPlanKey;
  final String apiKey;
  final String baseUrl;
  final String model;
  final String voiceId;

  static const String defaultBaseUrl = 'https://api.minimax.cn';
  static const String defaultModel = 'speech-2.8-hd';
  static const List<String> availableModels = [
    'speech-2.8-hd',
    'speech-2.8-turbo',
  ];

  const TtsConfig({
    this.enabled = false,
    this.backgroundOutput = false,
    this.tokenPlanKey = '',
    this.apiKey = '',
    this.baseUrl = defaultBaseUrl,
    this.model = defaultModel,
    this.voiceId = '',
  });

  /// 是否具备合成条件：开关打开 + 有音色 + 至少一把 Key。
  bool get canSynthesize =>
      enabled &&
      voiceId.trim().isNotEmpty &&
      (tokenPlanKey.trim().isNotEmpty || apiKey.trim().isNotEmpty);

  /// 归一化后的 baseUrl（去尾斜杠，空则用默认域名）。
  String get normalizedBaseUrl {
    final v = baseUrl.trim();
    if (v.isEmpty) return defaultBaseUrl;
    return v.endsWith('/') ? v.substring(0, v.length - 1) : v;
  }

  String get normalizedModel => model.trim().isEmpty ? defaultModel : model.trim();

  /// 按优先级排列的可用密钥（TokenPlan 订阅 Key → 按量付费 API Key）。
  List<String> get orderedKeys {
    final keys = <String>[];
    final sub = tokenPlanKey.trim();
    final api = apiKey.trim();
    if (sub.isNotEmpty) keys.add(sub);
    if (api.isNotEmpty && api != sub) keys.add(api);
    return keys;
  }

  TtsConfig copyWith({
    bool? enabled,
    bool? backgroundOutput,
    String? tokenPlanKey,
    String? apiKey,
    String? baseUrl,
    String? model,
    String? voiceId,
  }) {
    return TtsConfig(
      enabled: enabled ?? this.enabled,
      backgroundOutput: backgroundOutput ?? this.backgroundOutput,
      tokenPlanKey: tokenPlanKey ?? this.tokenPlanKey,
      apiKey: apiKey ?? this.apiKey,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
      voiceId: voiceId ?? this.voiceId,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'enabled': enabled,
      'backgroundOutput': backgroundOutput,
      'tokenPlanKey': tokenPlanKey,
      'apiKey': apiKey,
      'baseUrl': baseUrl,
      'model': model,
      'voiceId': voiceId,
    };
  }

  factory TtsConfig.fromJson(Map<String, dynamic> json) {
    return TtsConfig(
      enabled: json['enabled'] as bool? ?? false,
      backgroundOutput: json['backgroundOutput'] as bool? ?? false,
      tokenPlanKey: json['tokenPlanKey'] as String? ?? '',
      apiKey: json['apiKey'] as String? ?? '',
      baseUrl: json['baseUrl'] as String? ?? defaultBaseUrl,
      model: json['model'] as String? ?? defaultModel,
      voiceId: json['voiceId'] as String? ?? '',
    );
  }

  static String encode(TtsConfig config) => jsonEncode(config.toJson());

  static TtsConfig decode(String jsonString) =>
      TtsConfig.fromJson(jsonDecode(jsonString));
}
