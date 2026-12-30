import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaodouzi_fr/api/api_client.dart';
import 'package:xiaodouzi_fr/api/api_config.dart';
import 'package:xiaodouzi_fr/api/goframe/ai/voice_chat_endpoint.dart';
import 'package:xiaodouzi_fr/api/token/token_manager.dart';
import 'package:xiaodouzi_fr/api/token/token_storage.dart';

class _FakeTokenStorage implements TokenStorage {
  String? token;
  _FakeTokenStorage(this.token);
  @override
  Future<String?> get accessToken async => token;
  @override
  Future<void> save({required String accessToken}) async => token = accessToken;
  @override
  Future<void> clear() async => token = null;
}

const _sseBody = 'event: session\n'
    'data: {"sessionId":3}\n\n'
    'event: delta\n'
    'data: {"delta":"hi"}\n\n'
    'event: done\n'
    'data: {"sessionId":3,"messageId":8}\n\n';

VoiceChatEndpoint _endpoint({
  required TokenManager tm,
  required http.Client Function() factory,
}) {
  const cfg = ApiConfig(baseUrl: 'http://devctr.test');
  return VoiceChatEndpoint(
    config: cfg,
    client: ApiClient(config: cfg, tokenManager: tm),
    tokens: tm,
    streamClientFactory: factory,
  );
}

void main() {
  test('chatStream 带 Bearer 与完整请求体，并解析 SSE 事件', () async {
    late http.Request captured;
    final tm = TokenManager(storage: _FakeTokenStorage('tok-123'));
    final ep = _endpoint(
      tm: tm,
      factory: () => MockClient((req) async {
        captured = req;
        return http.Response(_sseBody, 200,
            headers: {'content-type': 'text/event-stream'});
      }),
    );

    final events = await ep
        .chatStream(
          prompt: '你好',
          sessionId: '7',
          regenerate: true,
          apiKey: 'sk-llm',
          model: 'm1',
          baseUrl: 'http://llm.test',
          type: 'claude',
        )
        .toList();

    expect(captured.url.path, '/api/v1/ai/voice/chat/stream');
    expect(captured.headers['Authorization'], 'Bearer tok-123');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['prompt'], '你好');
    expect(body['sessionId'], '7');
    expect(body['regenerate'], true);
    expect(body['apiKey'], 'sk-llm');
    expect(body['model'], 'm1');
    expect(body['baseURL'], 'http://llm.test');
    expect(body['type'], 'claude');

    expect(events.map((e) => e.type).toList(), ['session', 'delta', 'done']);
    expect(events[0].sessionId, 3);
    expect(events[1].delta, 'hi');
    expect(events[2].messageId, 8);
  });

  test('非 200 抛出 VoiceChatHttpException（带后端 error 文本）', () async {
    final tm = TokenManager(storage: _FakeTokenStorage('tok'));
    final ep = _endpoint(
      tm: tm,
      factory: () => MockClient((req) async => http.Response(
            jsonEncode({'code': 500, 'message': '', 'error': 'unauthorized: invalid token'}),
            401,
            headers: {'content-type': 'application/json'},
          )),
    );
    await expectLater(
      ep.chatStream(prompt: 'hi', apiKey: 'k').toList(),
      throwsA(isA<VoiceChatHttpException>()
          .having((e) => e.statusCode, 'statusCode', 401)
          .having((e) => e.message, 'message', contains('invalid token'))),
    );
  });

  test('401 时通过 TokenManager 静默重铸后重试一次', () async {
    var calls = 0;
    final storage = _FakeTokenStorage('old-token');
    final tm = TokenManager(storage: storage);
    tm.attachReauth(() async {
      await tm.setAccessToken('new-token');
      return true;
    });
    final seenAuth = <String?>[];
    final ep = _endpoint(
      tm: tm,
      factory: () => MockClient((req) async {
        calls++;
        seenAuth.add(req.headers['Authorization']);
        if (calls == 1) {
          return http.Response('{"code":401,"error":"bad token"}', 401);
        }
        return http.Response(_sseBody, 200,
            headers: {'content-type': 'text/event-stream'});
      }),
    );

    final events = await ep.chatStream(prompt: 'hi', apiKey: 'k').toList();
    expect(calls, 2);
    expect(seenAuth, ['Bearer old-token', 'Bearer new-token']);
    expect(events.length, 3);
  });
}
