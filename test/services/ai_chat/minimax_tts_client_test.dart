import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/minimax_tts_client.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/tts_config.dart';

void main() {
  group('TtsConfig', () {
    test('默认值与归一化', () {
      const c = TtsConfig();
      expect(c.baseUrl, 'https://api.minimax.cn');
      expect(c.model, 'speech-2.8-hd');
      expect(c.canSynthesize, isFalse);
      expect(c.orderedKeys, isEmpty);

      const c2 = TtsConfig(baseUrl: 'https://x.test/ ', model: ' ');
      expect(c2.normalizedBaseUrl, 'https://x.test');
      expect(c2.normalizedModel, TtsConfig.defaultModel);
    });

    test('密钥优先级 TokenPlan → API Key，去重', () {
      const c = TtsConfig(tokenPlanKey: 'cp-1', apiKey: 'api-1');
      expect(c.orderedKeys, ['cp-1', 'api-1']);
      const same = TtsConfig(tokenPlanKey: 'k', apiKey: 'k');
      expect(same.orderedKeys, ['k']);
      const onlyApi = TtsConfig(apiKey: 'api-1');
      expect(onlyApi.orderedKeys, ['api-1']);
    });

    test('canSynthesize 需要开关 + 音色 + 至少一把 Key', () {
      const base = TtsConfig(enabled: true, voiceId: 'v1', apiKey: 'k');
      expect(base.canSynthesize, isTrue);
      expect(base.copyWith(enabled: false).canSynthesize, isFalse);
      expect(base.copyWith(voiceId: '').canSynthesize, isFalse);
      expect(base.copyWith(apiKey: '').canSynthesize, isFalse);
    });

    test('JSON 往返', () {
      const c = TtsConfig(
        enabled: true,
        backgroundOutput: true,
        tokenPlanKey: 'cp',
        apiKey: 'api',
        baseUrl: 'https://m.test',
        model: 'speech-2.8-turbo',
        voiceId: 'voice_1',
      );
      final back = TtsConfig.decode(TtsConfig.encode(c));
      expect(back.enabled, isTrue);
      expect(back.backgroundOutput, isTrue);
      expect(back.tokenPlanKey, 'cp');
      expect(back.apiKey, 'api');
      expect(back.baseUrl, 'https://m.test');
      expect(back.model, 'speech-2.8-turbo');
      expect(back.voiceId, 'voice_1');
    });
  });

  group('MiniMaxTtsClient 纯解析', () {
    test('decodeHex 解码合法 hex', () {
      expect(MiniMaxTtsClient.decodeHex('00ff10'), Uint8List.fromList([0, 255, 16]));
      expect(MiniMaxTtsClient.decodeHex(' 0A0b '), Uint8List.fromList([10, 11]));
    });

    test('decodeHex 非法输入抛 FormatException', () {
      expect(() => MiniMaxTtsClient.decodeHex('abc'), throwsFormatException);
      expect(() => MiniMaxTtsClient.decodeHex('zz'), throwsFormatException);
    });

    test('parseSynthesizeResponse 成功解析 hex 音频', () {
      final resp = {
        'base_resp': {'status_code': 0, 'status_msg': 'success'},
        'data': {'audio': '01020304'},
        'extra_info': {'audio_format': 'mp3'},
      };
      final audio = MiniMaxTtsClient.parseSynthesizeResponse(resp, 'tokenPlan');
      expect(audio.bytes, [1, 2, 3, 4]);
      expect(audio.format, 'mp3');
      expect(audio.usedKeyType, 'tokenPlan');
    });

    test('parseSynthesizeResponse 业务错误抛 TtsException', () {
      final resp = {
        'base_resp': {'status_code': 2061, 'status_msg': 'token plan not support'},
      };
      expect(
        () => MiniMaxTtsClient.parseSynthesizeResponse(resp, 'tokenPlan'),
        throwsA(isA<TtsException>()
            .having((e) => e.statusCode, 'statusCode', 2061)
            .having((e) => e.message, 'message', contains('token plan'))),
      );
    });

    test('parseSynthesizeResponse 缺音频数据抛 TtsException', () {
      expect(
        () => MiniMaxTtsClient.parseSynthesizeResponse(
            {'base_resp': {'status_code': 0}, 'data': {}}, 'apiKey'),
        throwsA(isA<TtsException>()),
      );
    });

    test('parseVoicesResponse 合并三类音色', () {
      final voices = MiniMaxTtsClient.parseVoicesResponse({
        'system_voice': [
          {'voice_id': 'male-qn-qingse', 'voice_name': '青涩青年'},
        ],
        'voice_cloning': [
          {'voice_id': 'voiceclone_20261230_01', 'voice_name': '我的音色'},
        ],
        'voice_generation': [
          {'voice_id': 'ttv-voice-1', 'voice_name': '文生音色'},
        ],
      });
      expect(voices.map((v) => v.voiceId).toList(), [
        'male-qn-qingse',
        'voiceclone_20261230_01',
        'ttv-voice-1',
      ]);
      expect(voices.map((v) => v.type).toList(), ['system', 'cloning', 'generation']);
    });
  });

  group('MiniMaxTtsClient 请求行为（MockClient）', () {
    test('TokenPlan Key 失败时自动回退到 API Key，并携带正确 payload', () async {
      final calls = <Map<String, dynamic>>[];
      final mock = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        calls.add({
          'url': req.url.toString(),
          'auth': req.headers['Authorization'],
          'body': body,
        });
        if (req.headers['Authorization'] == 'Bearer cp-fail') {
          return http.Response(
            jsonEncode({
              'base_resp': {'status_code': 1008, 'status_msg': 'insufficient balance'}
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'base_resp': {'status_code': 0, 'status_msg': 'success'},
            'data': {'audio': '0a0b'},
            'extra_info': {'audio_format': 'mp3'},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final client = MiniMaxTtsClient(client: mock);
      const config = TtsConfig(
        enabled: true,
        tokenPlanKey: 'cp-fail',
        apiKey: 'api-ok',
        voiceId: 'v-1',
        model: 'speech-2.8-turbo',
      );
      final audio = await client.synthesize('你好', config);
      expect(audio.bytes, [10, 11]);
      expect(audio.usedKeyType, 'apiKey');
      expect(calls.length, 2);
      expect(calls[0]['url'], 'https://api.minimax.cn/v1/t2a_v2');
      expect(calls[0]['auth'], 'Bearer cp-fail');
      expect(calls[1]['auth'], 'Bearer api-ok');

      final body = calls[1]['body'] as Map<String, dynamic>;
      expect(body['model'], 'speech-2.8-turbo');
      expect(body['text'], '你好');
      expect(body['stream'], false);
      expect(body['output_format'], 'hex');
      expect(body['voice_setting']['voice_id'], 'v-1');
      expect(body['audio_setting']['format'], 'mp3');
      expect(body['audio_setting']['sample_rate'], 32000);
    });

    test('全部 Key 失败时抛出最后一次 TtsException', () async {
      final mock = MockClient((req) async => http.Response(
            jsonEncode({
              'base_resp': {'status_code': 1008, 'status_msg': 'insufficient balance'}
            }),
            200,
            headers: {'content-type': 'application/json'},
          ));
      final client = MiniMaxTtsClient(client: mock);
      const config = TtsConfig(enabled: true, tokenPlanKey: 'a', apiKey: 'b', voiceId: 'v');
      await expectLater(
        client.synthesize('hi', config),
        throwsA(isA<TtsException>().having((e) => e.statusCode, 'code', 1008)),
      );
    });

    test('未配置密钥或音色时直接抛错，不发请求', () async {
      var called = 0;
      final client = MiniMaxTtsClient(client: MockClient((_) async {
        called++;
        return http.Response('{}', 200);
      }));
      await expectLater(
        client.synthesize('hi', const TtsConfig(enabled: true, voiceId: 'v')),
        throwsA(isA<TtsException>()),
      );
      await expectLater(
        client.synthesize('hi', const TtsConfig(enabled: true, apiKey: 'k')),
        throwsA(isA<TtsException>()),
      );
      await expectLater(
        client.synthesize('   ', const TtsConfig(enabled: true, apiKey: 'k', voiceId: 'v')),
        throwsA(isA<TtsException>()),
      );
      expect(called, 0);
    });

    test('listVoices 按具体 voice_type 逐个请求并合并（不再传 all）', () async {
      final sentBodies = <Map<String, dynamic>>[];
      final mock = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        sentBodies.add(body);
        expect(req.url.path, '/v1/get_voice');
        final type = body['voice_type'];
        final payload = switch (type) {
          'system' => {
              'base_resp': {'status_code': 0},
              'system_voice': [
                {'voice_id': 's1', 'voice_name': '系统音色'}
              ],
              'has_more': false,
            },
          'voice_cloning' => {
              'base_resp': {'status_code': 0},
              'voice_cloning': [
                {'voice_id': 'c1', 'voice_name': '克隆音色'}
              ],
              'has_more': false,
            },
          'voice_generation' => {
              'base_resp': {'status_code': 0},
              'voice_generation': [
                {'voice_id': 'g1', 'voice_name': '文生音色'}
              ],
              'has_more': false,
            },
          _ => throw StateError('unexpected voice_type: $type'),
        };
        return http.Response(jsonEncode(payload), 200,
            headers: {'content-type': 'application/json'});
      });
      final client = MiniMaxTtsClient(client: mock);
      final voices = await client.listVoices(
          const TtsConfig(tokenPlanKey: 'cp', voiceId: 'v'));
      expect(voices.map((v) => v.voiceId).toList(), ['s1', 'c1', 'g1']);
      expect(voices.map((v) => v.type).toList(), ['system', 'cloning', 'generation']);
      expect(sentBodies.map((b) => b['voice_type']).toList(),
          ['system', 'voice_cloning', 'voice_generation']);
      expect(sentBodies.every((b) => b['page_size'] == MiniMaxTtsClient.voicePageSize),
          isTrue);
      expect(sentBodies.every((b) => b['voice_type'] != 'all'), isTrue);
    });

    test('listVoices 沿 next_cursor 翻页并去重', () async {
      final seen = <String?>[];
      final mock = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final type = body['voice_type'];
        if (type != 'system') {
          return http.Response(
              jsonEncode({'base_resp': {'status_code': 0}, 'has_more': false}), 200,
              headers: {'content-type': 'application/json'});
        }
        final cursor = body['cursor'] as String?;
        seen.add(cursor);
        if (cursor == null) {
          return http.Response(
              jsonEncode({
                'base_resp': {'status_code': 0},
                'system_voice': [
                  {'voice_id': 's1', 'voice_name': '一'}
                ],
                'has_more': true,
                'next_cursor': 'cur-2',
              }),
              200,
              headers: {'content-type': 'application/json'});
        }
        if (cursor == 'cur-2') {
          return http.Response(
              jsonEncode({
                'base_resp': {'status_code': 0},
                'system_voice': [
                  {'voice_id': 's2', 'voice_name': '二'}
                ],
                'has_more': true,
                'next_cursor': 'cur-3',
              }),
              200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response(
            jsonEncode({
              'base_resp': {'status_code': 0},
              'system_voice': [
                {'voice_id': 's3', 'voice_name': '三'}
              ],
              'has_more': false,
            }),
            200,
            headers: {'content-type': 'application/json'});
      });
      final client = MiniMaxTtsClient(client: mock);
      final voices = await client.listVoices(
          const TtsConfig(tokenPlanKey: 'cp', voiceId: 'v'),
          voiceType: 'system');
      expect(voices.map((v) => v.voiceId).toList(), ['s1', 's2', 's3']);
      expect(seen, [null, 'cur-2', 'cur-3']);
    });

    test('listVoices 参数错误 2013 不回退下一把 Key，直接抛真实原因', () async {
      var calls = 0;
      final mock = MockClient((req) async {
        calls++;
        return http.Response(
          jsonEncode({
            'base_resp': {
              'status_code': 2013,
              'status_msg':
                  'invalid params, pagination requires a specific voice_type',
            }
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final client = MiniMaxTtsClient(client: mock);
      await expectLater(
        client.listVoices(
            const TtsConfig(tokenPlanKey: 'cp', apiKey: 'api', voiceId: 'v')),
        throwsA(isA<TtsException>()
            .having((e) => e.statusCode, 'code', 2013)
            .having((e) => e.message, 'message', contains('voice_type'))),
      );
      expect(calls, 1);
    });

    test('listVoices TokenPlan 额度用尽(2056)时回退到 API Key', () async {
      final auths = <String?>[];
      final mock = MockClient((req) async {
        auths.add(req.headers['Authorization']);
        if (req.headers['Authorization'] == 'Bearer cp-quota') {
          return http.Response(
            jsonEncode({
              'base_resp': {'status_code': 2056, 'status_msg': '已达到 Token Plan 用量上限'}
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        final type = (jsonDecode(req.body) as Map<String, dynamic>)['voice_type'];
        return http.Response(
            jsonEncode({
              'base_resp': {'status_code': 0},
              'system_voice': type == 'system'
                  ? [
                      {'voice_id': 's1', 'voice_name': '系统音色'}
                    ]
                  : null,
              'has_more': false,
            }),
            200,
            headers: {'content-type': 'application/json'});
      });
      final client = MiniMaxTtsClient(client: mock);
      final voices = await client.listVoices(
          const TtsConfig(tokenPlanKey: 'cp-quota', apiKey: 'api-ok', voiceId: 'v'));
      expect(voices.map((v) => v.voiceId).toList(), ['s1']);
      // 第一个类型在 TokenPlan Key 上报 2056 → 换 API Key 重新把三个类型走完
      expect(auths.first, 'Bearer cp-quota');
      expect(auths.skip(1).every((a) => a == 'Bearer api-ok'), isTrue);
      expect(auths.length, 4);
    });
  });

  group('MiniMaxTtsClient 流式合成（stream=true）', () {
    http.StreamedResponse sse(List<String> lines, {int status = 200}) {
      return http.StreamedResponse(
        Stream<List<int>>.value(utf8.encode('${lines.join('\n')}\n')),
        status,
        headers: {'content-type': 'text/event-stream'},
      );
    }

    String frame(String audio, {int status = 1}) =>
        'data: ${jsonEncode({
          'data': {'audio': audio, 'status': status},
          'base_resp': {'status_code': 0, 'status_msg': ''},
        })}';

    test('发 stream:true，拼接增量帧并丢弃结尾 status=2 的整段重复音频', () async {
      final bodies = <Map<String, dynamic>>[];
      final mock = MockClient.streaming((req, bodyStream) async {
        final body =
            jsonDecode(await bodyStream.bytesToString()) as Map<String, dynamic>;
        bodies.add(body);
        return sse([
          frame('0102'),
          frame('0304'),
          frame(''),
          frame('aabbccdd', status: 2),
        ]);
      });
      final client = MiniMaxTtsClient(client: mock);
      const config = TtsConfig(
        enabled: true,
        apiKey: 'api',
        voiceId: 'v1',
        model: 'speech-2.8-hd',
      );
      final chunks = await client.synthesizeStream('你好', config).toList();
      expect(chunks.map((c) => c.toList()).toList(), [
        [1, 2],
        [3, 4],
      ]);
      expect(bodies.single['stream'], true);
      expect(bodies.single['output_format'], 'hex');
      expect(bodies.single['text'], '你好');
      expect(bodies.single['voice_setting']['voice_id'], 'v1');
    });

    test('跨帧奇数字节边界：半字节留到下一帧拼起来再解码', () async {
      final mock = MockClient.streaming((req, bodyStream) async {
        await bodyStream.bytesToString();
        return sse([frame('010'), frame('203')]);
      });
      final client = MiniMaxTtsClient(client: mock);
      final chunks = await client
          .synthesizeStream('hi', const TtsConfig(enabled: true, apiKey: 'k', voiceId: 'v'))
          .toList();
      final all = chunks.expand((c) => c).toList();
      expect(all, [1, 2, 3]);
    });

    test('只有 status=2 单帧（短文本）时用整段音频兜底', () async {
      final mock = MockClient.streaming((req, bodyStream) async {
        await bodyStream.bytesToString();
        return sse([frame('0a0b', status: 2)]);
      });
      final client = MiniMaxTtsClient(client: mock);
      final chunks = await client
          .synthesizeStream('嗯', const TtsConfig(enabled: true, apiKey: 'k', voiceId: 'v'))
          .toList();
      expect(chunks.map((c) => c.toList()).toList(), [
        [10, 11]
      ]);
    });

    test('首帧前 TokenPlan 额度用尽(2056)回退到 API Key', () async {
      final auths = <String?>[];
      final mock = MockClient.streaming((req, bodyStream) async {
        await bodyStream.bytesToString();
        auths.add(req.headers['Authorization']);
        if (req.headers['Authorization'] == 'Bearer cp-quota') {
          return sse([
            'data: ${jsonEncode({
              'base_resp': {'status_code': 2056, 'status_msg': '已达上限'}
            })}',
          ]);
        }
        return sse([frame('0a0b')]);
      });
      final client = MiniMaxTtsClient(client: mock);
      final chunks = await client
          .synthesizeStream(
            'hi',
            const TtsConfig(
              enabled: true,
              tokenPlanKey: 'cp-quota',
              apiKey: 'api-ok',
              voiceId: 'v',
            ),
          )
          .toList();
      expect(auths, ['Bearer cp-quota', 'Bearer api-ok']);
      expect(chunks.single.toList(), [10, 11]);
    });

    test('已经产出音频后出错不换 Key 重来，直接抛出', () async {
      var calls = 0;
      final mock = MockClient.streaming((req, bodyStream) async {
        await bodyStream.bytesToString();
        calls++;
        return sse([
          frame('0a0b'),
          'data: ${jsonEncode({
            'base_resp': {'status_code': 2056, 'status_msg': 'quota'}
          })}',
        ]);
      });
      final client = MiniMaxTtsClient(client: mock);
      await expectLater(
        client
            .synthesizeStream(
              'hi',
              const TtsConfig(
                enabled: true,
                tokenPlanKey: 'cp',
                apiKey: 'api',
                voiceId: 'v',
              ),
            )
            .toList(),
        throwsA(isA<TtsException>().having((e) => e.statusCode, 'code', 2056)),
      );
      expect(calls, 1);
    });

    test('参数错误 2013 不换 Key，直接抛真实原因', () async {
      var calls = 0;
      final mock = MockClient.streaming((req, bodyStream) async {
        await bodyStream.bytesToString();
        calls++;
        return sse([
          'data: ${jsonEncode({
            'base_resp': {'status_code': 2013, 'status_msg': 'invalid params'}
          })}',
        ]);
      });
      final client = MiniMaxTtsClient(client: mock);
      await expectLater(
        client
            .synthesizeStream(
              'hi',
              const TtsConfig(
                enabled: true,
                tokenPlanKey: 'cp',
                apiKey: 'api',
                voiceId: 'v',
              ),
            )
            .toList(),
        throwsA(isA<TtsException>()
            .having((e) => e.statusCode, 'code', 2013)
            .having((e) => e.message, 'message', contains('invalid params'))),
      );
      expect(calls, 1);
    });
  });
}
