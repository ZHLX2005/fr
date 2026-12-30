import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/api/api_client.dart';
import 'package:xiaodouzi_fr/api/api_config.dart';
import 'package:xiaodouzi_fr/api/api_response.dart';
import 'package:xiaodouzi_fr/api/goframe/ai/voice_chat_endpoint.dart';
import 'package:xiaodouzi_fr/api/token/token_manager.dart';
import 'package:xiaodouzi_fr/api/token/token_storage.dart';
import 'package:xiaodouzi_fr/services/ai_chat/agent_chat_provider.dart';
import 'package:xiaodouzi_fr/services/ai_chat/ai_chat_models.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/minimax_tts_client.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/speech_player.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/tts_config.dart';

class _FakeTtsClient extends MiniMaxTtsClient {
  final List<String> spoken = [];
  _FakeTtsClient()
      : super(client: MockClient((_) async => http.Response('{}', 200)));
  @override
  Stream<Uint8List> synthesizeStream(String text, TtsConfig config) async* {
    spoken.add(text);
    yield Uint8List.fromList([1, 2, 3]);
  }
}

class _FakeSink implements TtsAudioSink {
  final List<String> played = [];
  @override
  Future<void> play(Uint8List bytes, {required String format}) async =>
      played.add('${bytes.length}:$format');
  @override
  Future<void> playStream(Stream<List<int>> audio, {required String format}) async {
    final bytes = <int>[];
    await for (final c in audio) {
      bytes.addAll(c);
    }
    played.add('${bytes.length}:$format');
  }
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

class _MemTokenStorage implements TokenStorage {
  String? _token;
  @override
  Future<String?> get accessToken async => _token;
  @override
  Future<void> save({required String accessToken}) async => _token = accessToken;
  @override
  Future<void> clear() async => _token = null;
}

class _FakeVoiceChatEndpoint extends VoiceChatEndpoint {
  final List<Map<String, dynamic>> calls = [];
  int deleted = 0;
  List<String> nextDeltas = ['你好。', '世界'];

  // 会话列表 / 历史消息的桩数据
  final List<Map<String, dynamic>> listCalls = [];
  final List<int> messageCalls = [];
  VoiceChatSessionListResponse Function(String? cursor)? listSessionsHandler;
  final Map<int, List<VoiceChatMessage>> messagesBySession = {};

  _FakeVoiceChatEndpoint()
      : super(
          config: const ApiConfig(baseUrl: 'http://localhost:1'),
          client: ApiClient(
            config: const ApiConfig(baseUrl: 'http://localhost:1'),
            tokenManager: TokenManager(storage: _MemTokenStorage()),
          ),
          tokens: TokenManager(storage: _MemTokenStorage()),
        );

  @override
  Future<ApiResponse<VoiceChatSessionListResponse>> listSessions({
    int limit = 50,
    String? cursor,
  }) async {
    listCalls.add({'limit': limit, 'cursor': cursor});
    final data = listSessionsHandler != null
        ? listSessionsHandler!(cursor)
        : const VoiceChatSessionListResponse(sessions: []);
    return ApiResponse(code: 0, message: '', data: data);
  }

  @override
  Future<ApiResponse<VoiceChatMessagesResponse>> messages(
    int sessionId, {
    int limit = 200,
  }) async {
    messageCalls.add(sessionId);
    return ApiResponse(
      code: 0,
      message: '',
      data: VoiceChatMessagesResponse(
        sessionId: sessionId,
        messages: messagesBySession[sessionId] ?? const [],
      ),
    );
  }

  @override
  Stream<VoiceChatStreamEvent> chatStream({
    required String prompt,
    String? sessionId,
    bool regenerate = false,
    required String apiKey,
    String? model,
    String? baseUrl,
    String type = 'claude',
  }) async* {
    calls.add({
      'prompt': prompt,
      'sessionId': sessionId,
      'regenerate': regenerate,
      'apiKey': apiKey,
      'model': model,
      'baseUrl': baseUrl,
      'type': type,
    });
    yield const VoiceChatStreamEvent(type: 'session', sessionId: 5);
    for (final d in nextDeltas) {
      yield VoiceChatStreamEvent(type: 'delta', delta: d);
    }
    yield const VoiceChatStreamEvent(type: 'done', sessionId: 5, messageId: 9);
  }

  @override
  Future<ApiResponse<VoiceChatDeleteResponse>> deleteSession(int sessionId) async {
    deleted = sessionId;
    return const ApiResponse(
      code: 0,
      message: '',
      data: VoiceChatDeleteResponse(success: true),
    );
  }
}

Future<void> _settle([int ms = 50]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'ai_chat_settings': AISettings.encode(AISettings(
        apiKey: 'sk-test',
        model: 'm1',
        baseURL: 'http://llm',
        type: 'claude',
      )),
    });
  });

  test('sendEvent 走 SSE 流式：delta 追加到助手消息、会话 ID 落盘', () async {
    final endpoint = _FakeVoiceChatEndpoint();
    final provider = AgentChatProvider(endpoint: endpoint);
    await _settle();

    await provider.sendEvent('你好');
    await _settle();

    expect(provider.messages.length, 2);
    expect(provider.messages[0].role, 'user');
    expect(provider.messages[0].content, '你好');
    expect(provider.messages[1].role, 'assistant');
    expect(provider.messages[1].content, '你好。世界');
    expect(provider.messages[1].isLoading, isFalse);
    expect(provider.isLoading, isFalse);
    expect(provider.sessionId, '5');

    expect(endpoint.calls.length, 1);
    expect(endpoint.calls.first['prompt'], '你好');
    expect(endpoint.calls.first['sessionId'], isNull);
    expect(endpoint.calls.first['apiKey'], 'sk-test');
    expect(endpoint.calls.first['model'], 'm1');
    expect(endpoint.calls.first['baseUrl'], 'http://llm');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('agent_session_id'), '5');
    final saved = jsonDecode(prefs.getString('agent_chat_messages')!) as List;
    expect(saved.length, 2);
  });

  test('第二轮带 sessionId 续聊', () async {
    final endpoint = _FakeVoiceChatEndpoint();
    final provider = AgentChatProvider(endpoint: endpoint);
    await _settle();
    await provider.sendEvent('第一句');
    await _settle();
    endpoint.nextDeltas = ['第二句回复'];
    await provider.sendEvent('第二句');
    await _settle();

    expect(endpoint.calls.length, 2);
    expect(endpoint.calls[1]['sessionId'], '5');
    expect(provider.messages.length, 4);
    expect(provider.messages.last.content, '第二句回复');
  });

  test('regenerate 走服务端 regenerate=true，且不重复追加用户气泡', () async {
    final endpoint = _FakeVoiceChatEndpoint();
    final provider = AgentChatProvider(endpoint: endpoint);
    await _settle();
    await provider.sendEvent('原始问题');
    await _settle();
    final assistantId = provider.messages.last.id;
    endpoint.nextDeltas = ['重答'];
    await provider.regenerate(assistantId);
    await _settle();

    expect(endpoint.calls.length, 2);
    expect(endpoint.calls[1]['regenerate'], isTrue);
    expect(endpoint.calls[1]['sessionId'], '5');
    expect(provider.messages.length, 2);
    expect(provider.messages[0].role, 'user');
    expect(provider.messages[0].content, '原始问题');
    expect(provider.messages[1].content, '重答');
  });

  test('clearMessages 清空本地并尽力删除服务端会话', () async {
    final endpoint = _FakeVoiceChatEndpoint();
    final provider = AgentChatProvider(endpoint: endpoint);
    await _settle();
    await provider.sendEvent('hi');
    await _settle();
    await provider.clearMessages();

    expect(provider.messages, isEmpty);
    expect(provider.sessionId, '');
    expect(endpoint.deleted, 5);
  });

  test('流错误时助手气泡显示失败原因，loading 结束', () async {
    final endpoint = _FailingEndpoint();
    final provider = AgentChatProvider(endpoint: endpoint);
    await _settle();
    await provider.sendEvent('hi');
    await _settle();

    expect(provider.messages.last.content, contains('boom'));
    expect(provider.messages.last.isLoading, isFalse);
    expect(provider.isLoading, isFalse);
    expect(provider.error, contains('boom'));
  });

  test('未配置 API Key 时 sendEvent 不请求，只给出错误提示', () async {
    SharedPreferences.setMockInitialValues({});
    final endpoint = _FakeVoiceChatEndpoint();
    final provider = AgentChatProvider(endpoint: endpoint);
    await _settle();
    await provider.sendEvent('hi');
    expect(endpoint.calls, isEmpty);
    expect(provider.error, '请先配置 API Key');
    expect(provider.messages, isEmpty);
  });

  test('newSession 只清空当前对话并切新会话，不删服务端旧会话', () async {
    final endpoint = _FakeVoiceChatEndpoint();
    final provider = AgentChatProvider(endpoint: endpoint);
    await _settle();
    await provider.sendEvent('hi');
    await _settle();
    expect(provider.sessionId, '5');

    await provider.newSession();
    await _settle();

    expect(provider.messages, isEmpty);
    expect(provider.sessionId, '');
    expect(endpoint.deleted, 0);
  });

  test('openSession 拉取服务端历史消息并替换本地列表', () async {
    final endpoint = _FakeVoiceChatEndpoint();
    endpoint.messagesBySession[7] = const [
      VoiceChatMessage(id: 11, role: 'user', content: '旧问题', createdAt: ''),
      VoiceChatMessage(id: 12, role: 'assistant', content: '旧回答', createdAt: ''),
    ];
    final provider = AgentChatProvider(endpoint: endpoint);
    await _settle();

    await provider.openSession(7);

    expect(endpoint.messageCalls, [7]);
    expect(provider.sessionId, '7');
    expect(provider.messages.map((m) => m.content).toList(), ['旧问题', '旧回答']);
    expect(provider.messages.map((m) => m.role).toList(), ['user', 'assistant']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('agent_session_id'), '7');
  });

  test('refreshSessions / loadMoreSessions 按游标翻页并去重追加', () async {
    final endpoint = _FakeVoiceChatEndpoint();
    endpoint.listSessionsHandler = (cursor) {
      if (cursor == null) {
        return const VoiceChatSessionListResponse(
          sessions: [
            VoiceChatSession(id: 2, title: '二', createdAt: '', updatedAt: ''),
            VoiceChatSession(id: 1, title: '一', createdAt: '', updatedAt: ''),
          ],
          nextCursor: 'cur-1',
          hasMore: true,
        );
      }
      if (cursor == 'cur-1') {
        return const VoiceChatSessionListResponse(
          sessions: [
            VoiceChatSession(id: 1, title: '一', createdAt: '', updatedAt: ''),
            VoiceChatSession(id: 0, title: '零', createdAt: '', updatedAt: ''),
          ],
        );
      }
      return const VoiceChatSessionListResponse(sessions: []);
    };
    final provider = AgentChatProvider(endpoint: endpoint);
    await _settle();

    await provider.refreshSessions();
    expect(provider.sessions.map((s) => s.id).toList(), [2, 1]);
    expect(provider.hasMoreSessions, isTrue);

    await provider.loadMoreSessions();
    expect(provider.sessions.map((s) => s.id).toList(), [2, 1, 0]);
    expect(provider.hasMoreSessions, isFalse);
    expect(endpoint.listCalls.map((c) => c['cursor']).toList(), [null, 'cur-1']);
  });

  test('speakMessage 未配置 TTS 时给出提示且不播报', () async {
    final endpoint = _FakeVoiceChatEndpoint();
    final tts = _FakeTtsClient();
    final sink = _FakeSink();
    final provider = AgentChatProvider(
      endpoint: endpoint,
      speechPlayer: VoiceSpeechPlayer(client: tts, sink: sink),
    );
    await _settle();
    await provider.sendEvent('你好');
    await _settle();
    await provider.speakMessage(provider.messages.last.id);
    expect(tts.spoken, isEmpty);
    expect(provider.error, contains('语音合成'));
  });

  test('speakMessage 用流式 TTS 朗读指定回复', () async {
    SharedPreferences.setMockInitialValues({
      'ai_chat_settings': AISettings.encode(AISettings(apiKey: 'sk-test')),
    });
    final endpoint = _FakeVoiceChatEndpoint();
    final tts = _FakeTtsClient();
    final sink = _FakeSink();
    final provider = AgentChatProvider(
      endpoint: endpoint,
      speechPlayer: VoiceSpeechPlayer(client: tts, sink: sink),
    );
    await _settle(100);
    await provider.sendEvent('你好');
    await _settle();
    final assistantId = provider.messages.last.id;
    expect(tts.spoken, isEmpty);

    await provider.updateTtsSettings(
      const TtsConfig(enabled: true, voiceId: 'v1', apiKey: 'k1'),
    );
    await provider.speakMessage(assistantId);
    await _settle(100);

    expect(tts.spoken, ['你好。', '世界']);
    expect(sink.played, ['3:mp3', '3:mp3']);
    expect(provider.isSpeaking, isFalse);
    expect(provider.isSpeakingMessage(assistantId), isFalse);
  });
}

class _FailingEndpoint extends _FakeVoiceChatEndpoint {
  @override
  Stream<VoiceChatStreamEvent> chatStream({
    required String prompt,
    String? sessionId,
    bool regenerate = false,
    required String apiKey,
    String? model,
    String? baseUrl,
    String type = 'claude',
  }) =>
      Stream<VoiceChatStreamEvent>.error('boom');
}
