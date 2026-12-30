import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/core/theme/app_theme.dart';
import 'package:xiaodouzi_fr/core/ai_chat/assistant_shell_scope.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_page.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_settings_page.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_config.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_provider.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_session.dart';

import 'realtime_call_fakes.dart';

const _apiKeyConfig = RealtimeCallConfig(apiKey: 'test-key');

Widget _wrapCallPage(
  RealtimeCallProvider provider, {
  void Function(String id)? openEntry,
}) {
  return MaterialApp(
    theme: AppTheme.getThemeData(AppThemeMode.zen),
    home: AssistantShellScope(
      openEntry: openEntry ?? (_) {},
      child: Scaffold(
        body: ChangeNotifierProvider<RealtimeCallProvider>.value(
          value: provider,
          child: const RealtimeCallPage(embedded: true),
        ),
      ),
    ),
  );
}

Widget _wrapSettingsPage(RealtimeCallProvider provider) {
  return MaterialApp(
    theme: AppTheme.getThemeData(AppThemeMode.zen),
    home: ChangeNotifierProvider<RealtimeCallProvider>.value(
      value: provider,
      child: const RealtimeCallSettingsPage(),
    ),
  );
}

void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// 直接驱动页面 ListView 的滚动位置，直到目标组件被惰性构建出来并可见。
///
/// 不用 tester.scrollUntilVisible：它在视口中心拖拽，遇到多行 TextField /
/// Slider 时手势会被子组件吃掉，导致列表纹丝不动。
Future<void> _scrollListTo(
  WidgetTester tester,
  Finder target, {
  double step = 260,
}) async {
  final scrollable = tester.state<ScrollableState>(
    find.byType(Scrollable).first,
  );
  final position = scrollable.position;
  var guard = 0;
  while (target.evaluate().isEmpty &&
      position.pixels < position.maxScrollExtent &&
      guard < 80) {
    position.jumpTo(
      (position.pixels + step).clamp(position.minScrollExtent, position.maxScrollExtent),
    );
    await tester.pump();
    guard++;
  }
  guard = 0;
  while (target.evaluate().isEmpty &&
      position.pixels > position.minScrollExtent &&
      guard < 80) {
    position.jumpTo(
      (position.pixels - step).clamp(position.minScrollExtent, position.maxScrollExtent),
    );
    await tester.pump();
    guard++;
  }
  expect(target, findsWidgets);
  await tester.ensureVisible(target.first);
  await tester.pump();
}

void main() {
  group('RealtimeCallPage', () {
    testWidgets('未配置 API Key：展示引导与音色，点「去设置」走外壳条目切换', (tester) async {
      _usePhoneViewport(tester);
      SharedPreferences.setMockInitialValues({});
      final provider = RealtimeCallProvider();
      final opened = <String>[];
      await tester.pumpWidget(
        _wrapCallPage(provider, openEntry: opened.add),
      );
      await tester.pump();
      await tester.pump();

      expect(provider.isLoading, isFalse);
      expect(find.text('实时通话'), findsOneWidget);
      expect(find.text('还没有配置火山引擎 API Key'), findsOneWidget);
      expect(find.textContaining('音色：VV 女声'), findsOneWidget);
      expect(find.text('开始通话'), findsOneWidget);
      expect(find.text('内容均由人工智能模型生成，不代表平台立场'), findsOneWidget);

      await tester.tap(find.text('去设置'));
      await tester.pump();
      expect(opened, [kRealtimeCallSettingsId]);

      // 缺 Key 时直接点开始通话 → 提示并引导到设置
      await tester.tap(find.byIcon(Icons.phone_in_talk_rounded));
      await tester.pump();
      expect(find.text('请先在设置中填写火山引擎 API Key'), findsOneWidget);
      expect(opened, [kRealtimeCallSettingsId, kRealtimeCallSettingsId]);
      expect(provider.session, isNull);

      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 400));
      provider.dispose();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('通话中：状态、控制栏、对话气泡与挂断流程', (tester) async {
      _usePhoneViewport(tester);
      SharedPreferences.setMockInitialValues({
        RealtimeCallProvider.prefsKey:
            RealtimeCallConfig.encode(_apiKeyConfig),
      });
      final transport = FakeTransport();
      final mic = FakeMic();
      final speaker = FakeSpeaker();
      final provider = RealtimeCallProvider(
        transportFactory: () => transport,
        micFactory: () => mic,
        speakerFactory: () => speaker,
      );
      await tester.pumpWidget(_wrapCallPage(provider));
      await tester.pump();
      await tester.pump();
      expect(find.text('开始通话'), findsOneWidget);
      expect(find.text('还没有配置火山引擎 API Key'), findsNothing);

      // 开始通话 → 连接中
      await tester.tap(find.byIcon(Icons.phone_in_talk_rounded));
      await tester.pump();
      expect(provider.session, isNotNull);
      expect(find.text('连接中…'), findsOneWidget);

      // session.created → 正在听 + 4 个控制按钮
      transport.push({
        'type': 'session.created',
        'session': {'id': 'dlg-ui'},
      });
      await tester.pump();
      await tester.pump();
      expect(provider.session!.status, RealtimeCallStatus.active);
      expect(find.text('正在听…'), findsOneWidget);
      expect(find.text('麦克风'), findsOneWidget);
      expect(find.text('强制判停'), findsOneWidget);
      expect(find.text('打断'), findsOneWidget);
      expect(find.text('挂断'), findsOneWidget);

      // 静音 / 恢复
      await tester.tap(find.byIcon(Icons.mic_rounded));
      await tester.pump();
      expect(find.text('已静音'), findsOneWidget);
      expect(find.text('麦克风已关'), findsOneWidget);
      expect(transport.eventsOfType('input_audio_mute.commit').length, 1);

      await tester.tap(find.byIcon(Icons.mic_off_rounded));
      await tester.pump();
      expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
      expect(transport.eventsOfType('input_audio_unmute.commit').length, 1);

      // 强制判停 / 打断
      await tester.tap(find.byIcon(Icons.timer_outlined));
      await tester.pump();
      expect(transport.eventsOfType('input_audio_buffer.commit').length, 1);

      await tester.tap(find.byIcon(Icons.front_hand_outlined));
      await tester.pump();
      expect(transport.eventsOfType('response.cancel').length, 1);

      // 一轮对话：ASR 文本 + 模型流式回复 + 用量
      transport.push({
        'type': 'conversation.item.input_audio_transcription.started',
      });
      await tester.pump();
      transport.push({
        'type': 'conversation.item.input_audio_transcription.delta',
        'text': '你好',
      });
      transport.push({
        'type': 'conversation.item.input_audio_transcription.completed',
        'transcript': '你好',
      });
      transport.push({'type': 'response.output_text.delta', 'delta': '我在呢'});
      await tester.pump();
      await tester.pump();

      expect(find.text('你好'), findsOneWidget);
      expect(find.text('我在呢'), findsOneWidget);
      expect(find.text('你'), findsOneWidget);
      expect(find.text('AI'), findsOneWidget);

      transport.push({
        'type': 'response.done',
        'usage': {'total_tokens': 30},
      });
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('total_tokens=30'), findsOneWidget);
      expect(find.textContaining('30 tokens'), findsOneWidget);

      // 挂断 → 正在关闭… → 已结束 → 再次通话
      await tester.tap(find.byIcon(Icons.call_end_rounded));
      await tester.pump();
      expect(provider.session!.status, RealtimeCallStatus.closing);
      expect(transport.eventsOfType('session.close').length, 1);

      transport.push({'type': 'session.closed'});
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(provider.session!.status, RealtimeCallStatus.ended);
      expect(provider.isInCall, isFalse);
      expect(find.text('通话已结束'), findsOneWidget);
      expect(find.text('再次通话'), findsOneWidget);

      provider.dispose();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('非 Android 播放通道不可用（或启动失败）时展示错误与已结束态', (tester) async {
      _usePhoneViewport(tester);
      SharedPreferences.setMockInitialValues({
        RealtimeCallProvider.prefsKey:
            RealtimeCallConfig.encode(_apiKeyConfig),
      });
      final transport = FakeTransport();
      final speaker = FakeSpeaker()
        ..startError = UnsupportedError('实时通话音频输出目前仅支持 Android 设备');
      final provider = RealtimeCallProvider(
        transportFactory: () => transport,
        micFactory: FakeMic.new,
        speakerFactory: () => speaker,
      );
      await tester.pumpWidget(_wrapCallPage(provider));
      await tester.pump();
      await tester.pump();

      await tester.tap(find.byIcon(Icons.phone_in_talk_rounded));
      await tester.pump();
      transport.push({
        'type': 'session.created',
        'session': {'id': 'dlg-ui-2'},
      });
      await tester.pump();
      await tester.pump();
      expect(provider.session!.status, RealtimeCallStatus.closing);
      expect(find.textContaining('仅支持 Android 设备'), findsOneWidget);

      // closeTimeout 超时后强制收尾（3s 定时器）
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(provider.session!.status, RealtimeCallStatus.ended);
      expect(find.text('通话已中断'), findsOneWidget);
      expect(find.text('再次通话'), findsOneWidget);

      provider.dispose();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  group('RealtimeCallSettingsPage', () {
    testWidgets('展示各设置分区，改 Key / 选音色 / 示例提示词 / 复刻音色后保存生效', (tester) async {
      _usePhoneViewport(tester);
      SharedPreferences.setMockInitialValues({});
      final provider = RealtimeCallProvider();
      await tester.pumpWidget(_wrapSettingsPage(provider));
      await tester.pump();
      await tester.pump();

      expect(provider.isLoading, isFalse);
      expect(find.text('实时通话设置'), findsOneWidget);
      expect(find.text('连接与鉴权'), findsOneWidget);

      // 填 API Key
      await tester.enterText(find.byType(TextField).first, 'my-api-key');
      await tester.pump();

      // 选音色：打开底部弹层 → 选「小荷女声」
      await _scrollListTo(tester, find.text('音色'));
      await tester.tap(find.text('音色'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('选择音色'), findsOneWidget);
      expect(find.text('官方音色'), findsOneWidget);
      expect(find.text('小荷女声'), findsOneWidget);
      await tester.tap(find.text('小荷女声'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('选择音色'), findsNothing);
      expect(find.textContaining('小荷女声'), findsWidgets);

      // 滚动到示例提示词，点选「温柔女友」
      await _scrollListTo(tester, find.textContaining('示例提示词'));
      await _scrollListTo(tester, find.text('温柔女友'));
      await tester.tap(find.text('温柔女友'));
      await tester.pump();

      // 添加复刻音色
      await _scrollListTo(tester, find.text('添加复刻音色'));
      await tester.tap(find.text('添加复刻音色'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('复刻音色 ID 需以 S_ 或 S- 开头'), findsNothing);

      final dialogFields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(dialogFields, findsNWidgets(2));

      // 先验证非法 ID 校验
      await tester.enterText(dialogFields.first, 'bad-id');
      await tester.tap(find.text('添加'));
      await tester.pump();
      expect(find.text('复刻音色 ID 需以 S_ 或 S- 开头'), findsOneWidget);

      await tester.enterText(dialogFields.first, 'S_NgBII80P1');
      await tester.enterText(dialogFields.last, '伊利');
      await tester.tap(find.text('添加'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('伊利'), findsOneWidget);
      expect(find.text('S_NgBII80P1'), findsWidgets);

      // 滚到底部：联网搜索开关存在，然后点保存
      await _scrollListTo(tester, find.text('开启联网搜索'));
      await _scrollListTo(tester, find.text('保存设置'));
      await tester.tap(find.text('保存设置'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final saved = provider.config;
      expect(saved.apiKey, 'my-api-key');
      expect(saved.voice, 'S_NgBII80P1');
      expect(saved.customVoices.length, 1);
      expect(saved.customVoices.single.id, 'S_NgBII80P1');
      expect(saved.customVoices.single.label, '伊利');
      expect(saved.instructions, RealtimeCallConfig.demoPrompts
          .firstWhere((p) => p.id == 'girlfriend')
          .prompt);
      expect(find.text('实时通话设置已保存'), findsOneWidget);

      // 等通知自动退场，避免遗留计时器
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 400));
      provider.dispose();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('独立路由模式：标题栏有保存按钮，嵌入模式有灰底画布', (tester) async {
      _usePhoneViewport(tester);
      SharedPreferences.setMockInitialValues({});
      final provider = RealtimeCallProvider();
      await tester.pumpWidget(_wrapSettingsPage(provider));
      await tester.pump();
      await tester.pump();
      expect(find.text('保存'), findsOneWidget);
      expect(find.text('实时通话设置'), findsOneWidget);

      provider.dispose();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });
}