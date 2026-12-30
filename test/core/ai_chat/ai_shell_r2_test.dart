import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart' as classic;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xiaodouzi_fr/api/api_client.dart';
import 'package:xiaodouzi_fr/api/api_config.dart';
import 'package:xiaodouzi_fr/api/api_response.dart';
import 'package:xiaodouzi_fr/api/goframe/ai/voice_chat_endpoint.dart';
import 'package:xiaodouzi_fr/api/token/token_manager.dart';
import 'package:xiaodouzi_fr/api/token/token_storage.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_provider.dart';
import 'package:xiaodouzi_fr/screens/ai/ai_container.dart';
import 'package:xiaodouzi_fr/services/ai_chat/agent_chat_provider.dart';
import 'package:xiaodouzi_fr/services/ai_chat/ai_chat_models.dart';
import 'package:xiaodouzi_fr/services/ai_chat/ai_chat_provider.dart';
import 'package:xiaodouzi_fr/services/message_strategy/di/message_strategy_di.dart';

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
  static const _sessions = [
    VoiceChatSession(id: 5, title: '历史会话一', createdAt: '', updatedAt: ''),
  ];
  final Map<int, List<VoiceChatMessage>> messagesBySession;

  _FakeVoiceChatEndpoint({
    Map<int, List<VoiceChatMessage>>? messages,
  })  : messagesBySession = messages ??
            const {
              5: [
                VoiceChatMessage(id: 1, role: 'user', content: '老问题', createdAt: ''),
                VoiceChatMessage(id: 2, role: 'assistant', content: '老回答', createdAt: ''),
              ],
            },
        super(
          config: const ApiConfig(baseUrl: 'http://localhost:1'),
          client: ApiClient(
            config: const ApiConfig(baseUrl: 'http://localhost:1'),
            tokenManager: TokenManager(storage: _MemTokenStorage()),
          ),
          tokens: TokenManager(storage: _MemTokenStorage()),
        );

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
    yield const VoiceChatStreamEvent(type: 'session', sessionId: 5);
    yield const VoiceChatStreamEvent(type: 'delta', delta: '新回答。');
    yield const VoiceChatStreamEvent(type: 'done', sessionId: 5, messageId: 9);
  }

  @override
  Future<ApiResponse<VoiceChatSessionListResponse>> listSessions({
    int limit = 50,
    String? cursor,
  }) async {
    return ApiResponse(
      code: 0,
      message: '',
      data: VoiceChatSessionListResponse(sessions: _sessions),
    );
  }

  @override
  Future<ApiResponse<VoiceChatMessagesResponse>> messages(
    int sessionId, {
    int limit = 200,
  }) async {
    return ApiResponse(
      code: 0,
      message: '',
      data: VoiceChatMessagesResponse(
        sessionId: sessionId,
        messages: messagesBySession[sessionId] ?? const [],
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(registerMessageStrategies);

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pumpShell(WidgetTester tester, AgentChatProvider provider) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: classic.MultiProvider(
          providers: [
            classic.ChangeNotifierProvider(create: (_) => AIChatProvider()),
            classic.ChangeNotifierProvider.value(value: provider),
            classic.ChangeNotifierProvider(create: (_) => RealtimeCallProvider()),
          ],
          child: const MaterialApp(home: HomePage()),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('AI 外壳：左上角新建会话 / 回复工具栏 / 侧栏会话列表 / 左下角登录入口', (tester) async {
    SharedPreferences.setMockInitialValues({
      'agent_chat_messages': AIChatMessage.encodeList([
        AIChatMessage.user('你好'),
        AIChatMessage.assistant('你好呀'),
      ]),
    });
    final endpoint = _FakeVoiceChatEndpoint();
    final provider = AgentChatProvider(endpoint: endpoint);
    await pumpShell(tester, provider);
    await settle(tester);

    // 点位 1：左上角「新建会话」+ 回复下方工具栏（含朗读钮）
    expect(find.byTooltip('新建会话'), findsOneWidget);
    expect(find.byTooltip('朗读'), findsWidgets);

    // 点位 2：侧栏「最近对话」展示服务端会话；点击快速进入
    await tester.tap(find.byTooltip('展开菜单'));
    await settle(tester);
    expect(find.text('最近对话'), findsOneWidget);
    expect(find.text('历史会话一'), findsOneWidget);
    // 最左下角用户登录入口
    expect(find.byTooltip('用户登录'), findsOneWidget);

    await tester.tap(find.text('历史会话一'));
    await settle(tester);
    expect(provider.sessionId, '5');
    expect(provider.messages.map((m) => m.content).toList(), ['老问题', '老回答']);
    expect(find.text('老问题'), findsWidgets);
    expect(find.text('老回答'), findsWidgets);

    // 新建会话：清空当前对话，不删除服务端旧会话（旧会话仍在列表中）
    await tester.tap(find.byTooltip('新建会话'));
    await settle(tester);
    expect(provider.messages, isEmpty);
    expect(provider.sessionId, '');

    // 打开侧栏 → 点「用户登录」→ 正文切到用户登录页
    await tester.tap(find.byTooltip('展开菜单'));
    await settle(tester);
    await tester.tap(find.byTooltip('用户登录'));
    await settle(tester);
    expect(find.text('统一登录'), findsWidgets);

    await tester.pump(const Duration(seconds: 9));
  });
}
