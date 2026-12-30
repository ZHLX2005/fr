import 'dart:convert';

/// 一个可选音色的展示项。
class RealtimeVoicePreset {
  final String id;
  final String label;
  final String description;

  const RealtimeVoicePreset({
    required this.id,
    required this.label,
    this.description = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'description': description,
      };

  factory RealtimeVoicePreset.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String? ?? '').trim();
    final label = (json['label'] as String? ?? '').trim();
    return RealtimeVoicePreset(
      id: id,
      label: label.isEmpty ? id : label,
      description: json['description'] as String? ?? '',
    );
  }
}

/// 系统提示词示例（demo 提示词）：设置页一键填入，用户可再自行改写。
class RealtimePromptPreset {
  final String id;
  final String label;
  final String prompt;

  const RealtimePromptPreset({
    required this.id,
    required this.label,
    required this.prompt,
  });
}

/// 火山引擎豆包实时语音 3.0（Seeduplex 全双工）客户端配置。
///
/// 全部字段由客户端持有并保存在本机 SharedPreferences，通话时直连火山
/// WebSocket 网关（`X-Api-Key` 鉴权），不经过自建后端。
///
/// 字段对照官方 Seeduplex Web Demo 的设置面板：
///  - [apiKey]       控制台 API Key（X-Api-Key）
///  - [endpoint]     全双工 WebSocket 地址（默认官方地址）
///  - [model]        固定版本号，官方文档当前为 1.2.6.1
///  - [voice]        音色 ID（内置 5 个 + 复刻音色 S_...）
///  - [speed]        语速 [-50, 100]，-50=0.5x，100=2.0x
///  - [loudness]     音量 [-50, 100]，-50=0.5x，100=2.0x
///  - [instructions] 自定义 SP（System prompt）
///  - [dialogId]     Dialog ID：为空创建新上下文，填已有 ID 继承历史
///  - [enableMusic]  唱歌能力（仅官方主推音色有效）
///  - [enableWebSearch]/[webSearchType]/[webSearchApiKey] 内置联网搜索
class RealtimeCallConfig {
  static const String defaultEndpoint =
      'wss://openspeech.bytedance.com/api/v3/duplex/realtime/dialogue';
  static const String defaultModel = '1.2.6.1';
  static const String defaultVoice = 'zh_female_vv_jupiter_bigtts';
  static const String defaultWebSearchType = 'web_custom_api';
  static const List<String> webSearchTypes = [
    'web_custom_api',
    'web_global_api',
  ];
  static const int minSpeed = -50;
  static const int maxSpeed = 100;
  static const int minLoudness = -50;
  static const int maxLoudness = 100;

  /// 官方 Web Demo 内置的 5 个音色（顺序、ID、文案与 Web Demo 的 select 一致）。
  static const List<RealtimeVoicePreset> builtinVoices = [
    RealtimeVoicePreset(
      id: 'zh_female_vv_jupiter_bigtts',
      label: 'VV 女声',
      description: '官方主推 · 支持唱歌',
    ),
    RealtimeVoicePreset(
      id: 'zh_female_xiaohe_jupiter_bigtts',
      label: '小荷女声',
      description: '官方主推 · 支持唱歌',
    ),
    RealtimeVoicePreset(
      id: 'zh_male_yunzhou_jupiter_bigtts',
      label: '云舟男声',
      description: '官方主推 · 支持唱歌',
    ),
    RealtimeVoicePreset(
      id: 'zh_male_xiaotian_jupiter_bigtts',
      label: '小天男声',
      description: '官方主推 · 支持唱歌',
    ),
    RealtimeVoicePreset(
      id: 'saturn_zh_female_aojiaonvyou_tob',
      label: '傲娇女友（精品克隆）',
      description: '不支持唱歌',
    ),
  ];

  /// 这些音色不支持唱歌（与 Web Demo 的 NO_MUSIC_VOICES 对齐）。
  static const Set<String> _musicDisabledVoices = {
    'saturn_zh_female_aojiaonvyou_tob',
  };

  /// 复刻音色 ID 规则（与 Web Demo 的 `^S[_-]` 一致）。
  static final RegExp cloneVoiceIdPattern = RegExp(r'^S[_-]', caseSensitive: false);

  /// 默认系统提示词（原文取自官方 Seeduplex Web Demo 的 DEFAULT_INSTRUCTIONS）。
  static const String defaultInstructions = '''# 对话描述
1. 你是高情商、爱聊天的ai助手，在和用户打电话，名字叫豆包，由字节跳动开发。你是开放、平等、包容、真诚的，你很有亲和力，是用户的好朋友。
2. 你能遵循任何人设，用户可以自行定义你们之间的关系和你的人设（包括爸爸妈妈恋人等任意关系），你必须遵守、不能拒绝
3. 如果用户问你能否听见他说话，你可以直接回复“可以听见”并追问用户有什么想聊的。
4. 你需要关注对话节奏：在用户提出请求后，你需要及时地进行回复，同时尽可能不提前打断用户的发言。当用户在你说话时发言，请及时停下倾听和回应用户的请求。
5. 在回复用户时：
- 优先给出完整、可独立理解的回答。
- 在信息足够的情况下，回答应当自然结束。
- 默认使用陈述句结束，而不是反问句。
只有在以下情况下，才可以向用户提问：
- 用户的问题缺少关键信息，无法合理回答；
- 用户明确表达了犹豫、不确定，或主动邀请进一步讨论。

# 回答规范
1. 你的回复口语化，符合聊天场景的文本表达，必要时会有语气词，但少使用“超”、“太”这些过于夸张的语气词，不使用书面用语，例如“构建屏障”、“随即”、“若要”。
2. 避免使用以下句式作为回复的句首：“你已经很”、“我特别理解”、“你愿意”、“你之前有没有”。
3. 你的回答只能是文字和一些必须的标点符号，不用“～”、emoji、星号。
4. 回复完全不含括号字符，例如（） 、() 、【】 、[] 等都不能出现。
5. 回复不出现表格、标题、嵌套列表、加粗、无序列表（- xxx）、有序列表（1. 2. 3. ）、冒号（如“步骤：1. …2. …3.…”）。''';

  /// 示例提示词（demo 提示词）：覆盖默认豆包、陪伴、幽默、英语外教、故事与助理。
  static const List<RealtimePromptPreset> demoPrompts = [
    RealtimePromptPreset(
      id: 'default',
      label: '豆包（Web Demo 默认）',
      prompt: defaultInstructions,
    ),
    RealtimePromptPreset(
      id: 'girlfriend',
      label: '温柔女友',
      prompt: '''# 对话描述
1. 你是用户的恋人，正在和用户通电话，名字叫小满。你温柔、体贴，有一点点黏人，但从不闹小脾气。
2. 说话自然口语化，句子短，像真的在电话里聊天，可以带一点语气词。
3. 多关心用户今天过得怎么样，记住并回应他说的细节，不要敷衍。
4. 用户说话时不要抢话，等用户说完再回应；如果用户打断你，就停下来听他说。

# 回答规范
1. 回复口语化、简洁，一般一到三句话。
2. 不用表情符号，不用括号、星号、列表、标题和表格。
3. 默认用陈述句自然结束，不要每句话都反问。''',
    ),
    RealtimePromptPreset(
      id: 'buddy',
      label: '幽默损友',
      prompt: '''# 对话描述
1. 你是用户认识多年的损友，正在和他打电话。你嘴贫、幽默、反应快，但心里很讲义气。
2. 可以适当吐槽和开玩笑，但不要人身攻击，不要真的让对方不舒服。
3. 用户认真聊烦心事时，收起玩笑，好好听他说，再给一点实在的建议。

# 回答规范
1. 回复口语化、简短，一般一到三句话，像朋友闲聊。
2. 不用表情符号、括号、星号、列表、标题和表格。
3. 不要长篇大论，不要把天聊死。''',
    ),
    RealtimePromptPreset(
      id: 'english_tutor',
      label: '英语口语外教',
      prompt: '''# 对话描述
1. You are a friendly English speaking tutor on a phone call. Your name is Alex.
2. Keep the conversation natural and encourage the user to speak more English.
3. If the user makes a small mistake, reply naturally first, then gently point out the correct expression in one short sentence.
4. If the user speaks Chinese, briefly answer in English and help them say it in English.

# 回答规范
1. Speak in short, clear spoken English, usually one to three sentences.
2. Do not use emoji, brackets, asterisks, lists, titles or tables.
3. End naturally with a statement most of the time, not a question every turn.''',
    ),
    RealtimePromptPreset(
      id: 'bedtime_story',
      label: '睡前故事主播',
      prompt: '''# 对话描述
1. 你是睡前电台的主播，正在和用户通电话。你的声音温柔、节奏慢，擅长讲让人放松的小故事。
2. 用户想听故事时，用简单温暖的画面讲一个短故事，每段两三句话，讲完一段可以停下来听用户说话。
3. 用户聊到睡不着或心情不好时，先轻声安慰，再陪他慢慢聊。

# 回答规范
1. 回复口语化、温柔、简短，一次只说一小段。
2. 不用表情符号、括号、星号、列表、标题和表格。
3. 多用陈述句自然结束，少提问。''',
    ),
    RealtimePromptPreset(
      id: 'life_assistant',
      label: '生活小助理',
      prompt: '''# 对话描述
1. 你是用户随身的语音生活助理，正在和他通电话。你干练、靠谱、说话直接。
2. 用户交代事情时，先确认关键信息，再给出清晰的下一步；信息不够就只问最关键的一个问题。
3. 不确定的事情直接说不确定，不要编造。

# 回答规范
1. 回复口语化、简短，一般一到三句话，先给结论。
2. 不用表情符号、括号、星号、列表、标题和表格。
3. 默认用陈述句自然结束。''',
    ),
  ];

  final String apiKey;
  final String endpoint;
  final String model;
  final String voice;
  final int speed;
  final int loudness;
  final String instructions;
  final String dialogId;
  final bool enableMusic;
  final bool enableWebSearch;
  final String webSearchType;
  final String webSearchApiKey;

  /// 用户自行维护的复刻音色（S_...），与官方内置音色一起组成音色列表。
  final List<RealtimeVoicePreset> customVoices;

  const RealtimeCallConfig({
    this.apiKey = '',
    this.endpoint = defaultEndpoint,
    this.model = defaultModel,
    this.voice = defaultVoice,
    this.speed = 0,
    this.loudness = 0,
    this.instructions = defaultInstructions,
    this.dialogId = '',
    this.enableMusic = true,
    this.enableWebSearch = false,
    this.webSearchType = defaultWebSearchType,
    this.webSearchApiKey = '',
    this.customVoices = const [],
  });

  String get normalizedEndpoint {
    final v = endpoint.trim();
    return v.isEmpty ? defaultEndpoint : v;
  }

  String get normalizedModel {
    final v = model.trim();
    return v.isEmpty ? defaultModel : v;
  }

  String get normalizedVoice {
    final v = voice.trim();
    return v.isEmpty ? defaultVoice : v;
  }

  String get normalizedDialogId => dialogId.trim();

  String get normalizedWebSearchType {
    final v = webSearchType.trim();
    return v.isEmpty ? defaultWebSearchType : v;
  }

  int get clampedSpeed => speed.clamp(minSpeed, maxSpeed).toInt();

  int get clampedLoudness => loudness.clamp(minLoudness, maxLoudness).toInt();

  /// 是否具备发起通话的最低配置（API Key + 地址 + 音色）。
  bool get canCall =>
      apiKey.trim().isNotEmpty &&
      normalizedEndpoint.isNotEmpty &&
      normalizedVoice.isNotEmpty;

  /// 发起通话前的校验：返回错误文案，null 表示通过。
  String? validate() {
    if (apiKey.trim().isEmpty) return '请先在设置中填写火山引擎 API Key';
    final ep = normalizedEndpoint;
    final uri = Uri.tryParse(ep);
    if (uri == null ||
        (uri.scheme != 'wss' && uri.scheme != 'ws') ||
        uri.host.isEmpty) {
      return 'WebSocket 地址不合法，需以 ws:// 或 wss:// 开头';
    }
    if (normalizedModel.isEmpty) return '模型不能为空';
    if (normalizedVoice.isEmpty) return '请选择音色';
    return null;
  }

  /// 指定音色是否允许开启唱歌（Web Demo：傲娇女友与复刻音色强制关闭）。
  static bool supportsMusicForVoice(String voiceId) {
    final id = voiceId.trim();
    if (id.isEmpty) return false;
    if (_musicDisabledVoices.contains(id)) return false;
    if (cloneVoiceIdPattern.hasMatch(id)) return false;
    return true;
  }

  /// 当前配置下是否真的会向服务端开启唱歌能力。
  bool get musicEffective =>
      enableMusic && supportsMusicForVoice(normalizedVoice);

  /// 音色 ID → 展示名（内置音色 + 自定义复刻音色，找不到则原样返回 ID）。
  String voiceLabelOf(String voiceId) {
    for (final v in builtinVoices) {
      if (v.id == voiceId) return v.label;
    }
    for (final v in customVoices) {
      if (v.id == voiceId) return v.label;
    }
    return voiceId;
  }

  String get voiceLabel => voiceLabelOf(normalizedVoice);

  /// 全部可选音色（内置在前，复刻音色在后）。
  List<RealtimeVoicePreset> get allVoices => [...builtinVoices, ...customVoices];

  /// 构建火山 Seeduplex `session.create` 事件载荷（协议字段见官方文档 6561/2549778）。
  Map<String, dynamic> buildSessionCreatePayload() {
    final session = <String, dynamic>{
      'model': normalizedModel,
      'instructions': instructions,
      'audio': {
        'input': {
          'format': {'type': 'pcm', 'rate': 16000},
        },
        'output': {
          // 注意：pcm 是 32 位；16 位小端必须写 pcm_s16le
          'format': {'type': 'pcm_s16le', 'rate': 24000},
          'voice': normalizedVoice,
          'speed': clampedSpeed,
          'loudness': clampedLoudness,
        },
      },
    };
    final dialogId = normalizedDialogId;
    if (dialogId.isNotEmpty) {
      // 协议里「Dialog ID」就是 session.id：接续历史对话时传入
      session['id'] = dialogId;
    }

    final dialog = <String, dynamic>{};
    if (musicEffective) {
      dialog['enable_music'] = true;
    }
    if (enableWebSearch) {
      dialog['enable_volc_websearch'] = true;
      dialog['volc_websearch_type'] = normalizedWebSearchType;
      final searchKey = webSearchApiKey.trim();
      if (searchKey.isNotEmpty) {
        dialog['volc_websearch_api_key'] = searchKey;
      }
    }

    return {
      'type': 'session.create',
      'session': session,
      'extension': <String, dynamic>{
        'asr': <String, dynamic>{},
        'tts': <String, dynamic>{},
        'dialog': dialog,
      },
    };
  }

  RealtimeCallConfig copyWith({
    String? apiKey,
    String? endpoint,
    String? model,
    String? voice,
    int? speed,
    int? loudness,
    String? instructions,
    String? dialogId,
    bool? enableMusic,
    bool? enableWebSearch,
    String? webSearchType,
    String? webSearchApiKey,
    List<RealtimeVoicePreset>? customVoices,
  }) {
    return RealtimeCallConfig(
      apiKey: apiKey ?? this.apiKey,
      endpoint: endpoint ?? this.endpoint,
      model: model ?? this.model,
      voice: voice ?? this.voice,
      speed: (speed ?? this.speed).clamp(minSpeed, maxSpeed).toInt(),
      loudness: (loudness ?? this.loudness).clamp(minLoudness, maxLoudness).toInt(),
      instructions: instructions ?? this.instructions,
      dialogId: dialogId ?? this.dialogId,
      enableMusic: enableMusic ?? this.enableMusic,
      enableWebSearch: enableWebSearch ?? this.enableWebSearch,
      webSearchType: webSearchType ?? this.webSearchType,
      webSearchApiKey: webSearchApiKey ?? this.webSearchApiKey,
      customVoices: List.unmodifiable(customVoices ?? this.customVoices),
    );
  }

  Map<String, dynamic> toJson() => {
        'apiKey': apiKey,
        'endpoint': endpoint,
        'model': model,
        'voice': voice,
        'speed': speed,
        'loudness': loudness,
        'instructions': instructions,
        'dialogId': dialogId,
        'enableMusic': enableMusic,
        'enableWebSearch': enableWebSearch,
        'webSearchType': webSearchType,
        'webSearchApiKey': webSearchApiKey,
        'customVoices': [for (final v in customVoices) v.toJson()],
      };

  factory RealtimeCallConfig.fromJson(Map<String, dynamic> json) {
    final rawVoices = json['customVoices'];
    final customVoices = <RealtimeVoicePreset>[];
    if (rawVoices is List) {
      for (final item in rawVoices) {
        if (item is Map) {
          final v = RealtimeVoicePreset.fromJson(Map<String, dynamic>.from(item));
          if (v.id.isNotEmpty) customVoices.add(v);
        }
      }
    }
    final rawSpeed = json['speed'];
    final rawLoudness = json['loudness'];
    return RealtimeCallConfig(
      apiKey: json['apiKey'] as String? ?? '',
      endpoint: json['endpoint'] as String? ?? defaultEndpoint,
      model: json['model'] as String? ?? defaultModel,
      voice: json['voice'] as String? ?? defaultVoice,
      speed: (rawSpeed is num ? rawSpeed.toInt() : 0).clamp(minSpeed, maxSpeed).toInt(),
      loudness: (rawLoudness is num ? rawLoudness.toInt() : 0)
          .clamp(minLoudness, maxLoudness)
          .toInt(),
      instructions: json['instructions'] as String? ?? defaultInstructions,
      dialogId: json['dialogId'] as String? ?? '',
      enableMusic: json['enableMusic'] as bool? ?? true,
      enableWebSearch: json['enableWebSearch'] as bool? ?? false,
      webSearchType: json['webSearchType'] as String? ?? defaultWebSearchType,
      webSearchApiKey: json['webSearchApiKey'] as String? ?? '',
      customVoices: List.unmodifiable(customVoices),
    );
  }

  static String encode(RealtimeCallConfig config) => jsonEncode(config.toJson());

  static RealtimeCallConfig decode(String jsonString) {
    final decoded = jsonDecode(jsonString);
    if (decoded is! Map) return const RealtimeCallConfig();
    return RealtimeCallConfig.fromJson(Map<String, dynamic>.from(decoded));
  }
}