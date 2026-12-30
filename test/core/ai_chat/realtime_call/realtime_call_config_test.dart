import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_config.dart';

void main() {
  group('RealtimeCallConfig 默认值与校验', () {
    test('默认配置指向火山官方全双工网关与默认音色', () {
      const c = RealtimeCallConfig();
      expect(c.endpoint, RealtimeCallConfig.defaultEndpoint);
      expect(c.endpoint,
          'wss://openspeech.bytedance.com/api/v3/duplex/realtime/dialogue');
      expect(c.model, '1.2.6.1');
      expect(c.voice, 'zh_female_vv_jupiter_bigtts');
      expect(c.speed, 0);
      expect(c.loudness, 0);
      expect(c.instructions, RealtimeCallConfig.defaultInstructions);
      expect(c.dialogId, '');
      expect(c.enableMusic, isTrue);
      expect(c.enableWebSearch, isFalse);
      expect(c.canCall, isFalse);
      expect(c.validate(), '请先在设置中填写火山引擎 API Key');
    });

    test('内置音色列表 = Web Demo 的 5 个音色', () {
      final ids = RealtimeCallConfig.builtinVoices.map((v) => v.id).toList();
      expect(ids, [
        'zh_female_vv_jupiter_bigtts',
        'zh_female_xiaohe_jupiter_bigtts',
        'zh_male_yunzhou_jupiter_bigtts',
        'zh_male_xiaotian_jupiter_bigtts',
        'saturn_zh_female_aojiaonvyou_tob',
      ]);
      expect(RealtimeCallConfig.builtinVoices.first.label, 'VV 女声');
    });

    test('校验：API Key 与 WebSocket 地址', () {
      expect((const RealtimeCallConfig(apiKey: '  ')).validate(), contains('API Key'));
      expect((const RealtimeCallConfig(apiKey: 'k')).validate(), isNull);
      expect(
        (const RealtimeCallConfig(apiKey: 'k', endpoint: 'https://a.com')).validate(),
        contains('WebSocket 地址不合法'),
      );
      expect(
        (const RealtimeCallConfig(apiKey: 'k', endpoint: 'wss://')).validate(),
        contains('WebSocket 地址不合法'),
      );
      expect(
        (const RealtimeCallConfig(apiKey: 'k', endpoint: 'ws://127.0.0.1:9000/x')).validate(),
        isNull,
      );
    });

    test('语速/音量 clamp 到 [-50, 100]', () {
      expect(const RealtimeCallConfig(speed: 999).clampedSpeed, 100);
      expect(const RealtimeCallConfig(speed: -999).clampedSpeed, -50);
      expect(const RealtimeCallConfig(loudness: 200).clampedLoudness, 100);
      expect(const RealtimeCallConfig(loudness: -100).clampedLoudness, -50);
      final c = const RealtimeCallConfig().copyWith(speed: 500, loudness: -500);
      expect(c.speed, 100);
      expect(c.loudness, -50);
    });

    test('demo 提示词覆盖多个人设，且第一个是 Web Demo 默认提示词', () {
      expect(RealtimeCallConfig.demoPrompts.length, greaterThanOrEqualTo(5));
      expect(RealtimeCallConfig.demoPrompts.first.prompt,
          RealtimeCallConfig.defaultInstructions);
      final ids = RealtimeCallConfig.demoPrompts.map((p) => p.id).toList();
      expect(ids.toSet().length, ids.length);
      for (final preset in RealtimeCallConfig.demoPrompts) {
        expect(preset.label, isNotEmpty);
        expect(preset.prompt, isNotEmpty);
      }
    });
  });

  group('buildSessionCreatePayload', () {
    test('基础载荷字段与协议一致（16k pcm 输入 / 24k pcm_s16le 输出）', () {
      const c = RealtimeCallConfig(
        apiKey: 'test-key',
        voice: 'zh_male_yunzhou_jupiter_bigtts',
        speed: 120,
        loudness: -80,
      );
      final payload = c.buildSessionCreatePayload();
      expect(payload['type'], 'session.create');
      final session = payload['session'] as Map<String, dynamic>;
      expect(session['model'], '1.2.6.1');
      expect(session['instructions'], RealtimeCallConfig.defaultInstructions);
      expect(session.containsKey('id'), isFalse);

      final audio = session['audio'] as Map<String, dynamic>;
      final input = audio['input'] as Map<String, dynamic>;
      expect(input['format'], {'type': 'pcm', 'rate': 16000});
      final output = audio['output'] as Map<String, dynamic>;
      expect(output['format'], {'type': 'pcm_s16le', 'rate': 24000});
      expect(output['voice'], 'zh_male_yunzhou_jupiter_bigtts');
      expect(output['speed'], 100);
      expect(output['loudness'], -50);

      final extension = payload['extension'] as Map<String, dynamic>;
      expect(extension['asr'], isA<Map>());
      expect(extension['tts'], isA<Map>());
      final dialog = extension['dialog'] as Map<String, dynamic>;
      expect(dialog['enable_music'], isTrue);
      expect(dialog.containsKey('enable_volc_websearch'), isFalse);
    });

    test('Dialog ID 非空时写入 session.id', () {
      const c = RealtimeCallConfig(apiKey: 'k', dialogId: '  abc-123  ');
      final session = c.buildSessionCreatePayload()['session'] as Map<String, dynamic>;
      expect(session['id'], 'abc-123');
    });

    test('唱歌能力：傲娇女友与复刻音色强制关闭，enableMusic=false 关闭', () {
      expect(RealtimeCallConfig.supportsMusicForVoice('zh_female_vv_jupiter_bigtts'), isTrue);
      expect(RealtimeCallConfig.supportsMusicForVoice('saturn_zh_female_aojiaonvyou_tob'), isFalse);
      expect(RealtimeCallConfig.supportsMusicForVoice('S_NgBII80P1'), isFalse);
      expect(RealtimeCallConfig.supportsMusicForVoice('s-abc'), isFalse);
      expect(RealtimeCallConfig.supportsMusicForVoice(''), isFalse);

      Map<String, dynamic> dialogOf(RealtimeCallConfig c) =>
          ((c.buildSessionCreatePayload()['extension'] as Map)['dialog']
              as Map<String, dynamic>);

      const clone = RealtimeCallConfig(apiKey: 'k', voice: 'saturn_zh_female_aojiaonvyou_tob');
      expect(clone.musicEffective, isFalse);
      expect(dialogOf(clone).containsKey('enable_music'), isFalse);

      const custom = RealtimeCallConfig(apiKey: 'k', voice: 'S_NgBII80P1');
      expect(custom.musicEffective, isFalse);

      const off = RealtimeCallConfig(apiKey: 'k', enableMusic: false);
      expect(dialogOf(off).containsKey('enable_music'), isFalse);

      const on = RealtimeCallConfig(apiKey: 'k');
      expect(dialogOf(on)['enable_music'], isTrue);
    });

    test('联网搜索映射到 extension.dialog 字段', () {
      const c = RealtimeCallConfig(
        apiKey: 'k',
        enableWebSearch: true,
        webSearchType: 'web_global_api',
        webSearchApiKey: ' search-key ',
      );
      final dialog = ((c.buildSessionCreatePayload()['extension'] as Map)['dialog']
          as Map<String, dynamic>);
      expect(dialog['enable_volc_websearch'], isTrue);
      expect(dialog['volc_websearch_type'], 'web_global_api');
      expect(dialog['volc_websearch_api_key'], 'search-key');

      const noKey = RealtimeCallConfig(
        apiKey: 'k',
        enableWebSearch: true,
        webSearchType: '',
      );
      final dialog2 = ((noKey.buildSessionCreatePayload()['extension'] as Map)['dialog']
          as Map<String, dynamic>);
      expect(dialog2['volc_websearch_type'], 'web_custom_api');
      expect(dialog2.containsKey('volc_websearch_api_key'), isFalse);
    });

    test('空 endpoint/model/voice 回落默认值', () {
      const c = RealtimeCallConfig(apiKey: 'k', endpoint: ' ', model: ' ', voice: ' ');
      final session = c.buildSessionCreatePayload()['session'] as Map<String, dynamic>;
      expect(session['model'], RealtimeCallConfig.defaultModel);
      final output = ((session['audio'] as Map)['output'] as Map<String, dynamic>);
      expect(output['voice'], RealtimeCallConfig.defaultVoice);
      expect(c.normalizedEndpoint, RealtimeCallConfig.defaultEndpoint);
    });
  });

  group('音色展示与序列化', () {
    test('voiceLabelOf 优先内置音色，其次复刻音色，未知原样返回', () {
      const c = RealtimeCallConfig(
        customVoices: [
          RealtimeVoicePreset(id: 'S_NgBII80P1', label: '伊利', description: '复刻音色'),
        ],
      );
      expect(c.voiceLabelOf('zh_female_vv_jupiter_bigtts'), 'VV 女声');
      expect(c.voiceLabelOf('S_NgBII80P1'), '伊利');
      expect(c.voiceLabelOf('zh_unknown'), 'zh_unknown');
      expect(c.allVoices.length, RealtimeCallConfig.builtinVoices.length + 1);
      expect(c.voiceLabel, 'VV 女声');
    });

    test('JSON roundtrip 保留全部字段', () {
      const original = RealtimeCallConfig(
        apiKey: 'key-123',
        endpoint: 'wss://example.com/ws',
        model: '1.2.6.1',
        voice: 'S_NgBII80P1',
        speed: 30,
        loudness: -20,
        instructions: '你是测试助手',
        dialogId: 'd-1',
        enableMusic: false,
        enableWebSearch: true,
        webSearchType: 'web_global_api',
        webSearchApiKey: 'ws-key',
        customVoices: [
          RealtimeVoicePreset(id: 'S_NgBII80P1', label: '伊利', description: '复刻音色'),
        ],
      );
      final decoded = RealtimeCallConfig.decode(RealtimeCallConfig.encode(original));
      expect(decoded.apiKey, original.apiKey);
      expect(decoded.endpoint, original.endpoint);
      expect(decoded.model, original.model);
      expect(decoded.voice, original.voice);
      expect(decoded.speed, 30);
      expect(decoded.loudness, -20);
      expect(decoded.instructions, original.instructions);
      expect(decoded.dialogId, 'd-1');
      expect(decoded.enableMusic, isFalse);
      expect(decoded.enableWebSearch, isTrue);
      expect(decoded.webSearchType, 'web_global_api');
      expect(decoded.webSearchApiKey, 'ws-key');
      expect(decoded.customVoices.length, 1);
      expect(decoded.customVoices.first.id, 'S_NgBII80P1');
      expect(decoded.customVoices.first.label, '伊利');
    });

    test('decode 缺省字段回落默认值，越界数值被 clamp', () {
      final decoded = RealtimeCallConfig.decode(
        '{"apiKey":"k","speed":999,"loudness":-999}',
      );
      expect(decoded.apiKey, 'k');
      expect(decoded.endpoint, RealtimeCallConfig.defaultEndpoint);
      expect(decoded.model, RealtimeCallConfig.defaultModel);
      expect(decoded.voice, RealtimeCallConfig.defaultVoice);
      expect(decoded.speed, 100);
      expect(decoded.loudness, -50);
      expect(decoded.instructions, RealtimeCallConfig.defaultInstructions);
      expect(decoded.enableMusic, isTrue);
      expect(decoded.customVoices, isEmpty);

      final fallback = RealtimeCallConfig.decode('[]');
      expect(fallback.apiKey, isEmpty);
    });
  });
}