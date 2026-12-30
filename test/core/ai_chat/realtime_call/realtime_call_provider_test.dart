import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_config.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_provider.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_session.dart';

import 'realtime_call_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('首次启动从本机加载配置：无记录时为默认配置', () async {
    final provider = RealtimeCallProvider();
    expect(provider.isLoading, isTrue);
    await pumpEventQueue();
    expect(provider.isLoading, isFalse);
    expect(provider.config.apiKey, isEmpty);
    expect(provider.config.voice, RealtimeCallConfig.defaultVoice);
    expect(provider.session, isNull);
    expect(provider.isInCall, isFalse);
    provider.dispose();
  });

  test('updateConfig 落盘，重开 Provider 能读回（含复刻音色列表）', () async {
    final provider = RealtimeCallProvider();
    await pumpEventQueue();
    const saved = RealtimeCallConfig(
      apiKey: 'key-abc',
      voice: 'S_NgBII80P1',
      speed: 25,
      loudness: -10,
      dialogId: 'dlg-1',
      enableWebSearch: true,
      webSearchType: 'web_global_api',
      customVoices: [
        RealtimeVoicePreset(id: 'S_NgBII80P1', label: '伊利', description: '复刻音色'),
      ],
    );
    await provider.updateConfig(saved);
    expect(provider.config.apiKey, 'key-abc');
    expect(provider.config.speed, 25);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(RealtimeCallProvider.prefsKey), isNotNull);

    final restored = RealtimeCallProvider();
    await pumpEventQueue();
    expect(restored.config.apiKey, 'key-abc');
    expect(restored.config.voice, 'S_NgBII80P1');
    expect(restored.config.speed, 25);
    expect(restored.config.loudness, -10);
    expect(restored.config.dialogId, 'dlg-1');
    expect(restored.config.enableWebSearch, isTrue);
    expect(restored.config.webSearchType, 'web_global_api');
    expect(restored.config.customVoices.single.label, '伊利');

    provider.dispose();
    restored.dispose();
  });

  test('startCall 创建会话并转发状态；挂断后 isInCall=false', () async {
    SharedPreferences.setMockInitialValues({
      RealtimeCallProvider.prefsKey: RealtimeCallConfig.encode(
        const RealtimeCallConfig(apiKey: 'test-key'),
      ),
    });
    final transport = FakeTransport();
    final mic = FakeMic();
    final speaker = FakeSpeaker();
    var transportCreated = 0;
    final provider = RealtimeCallProvider(
      transportFactory: () {
        transportCreated++;
        return transport;
      },
      micFactory: () => mic,
      speakerFactory: () => speaker,
    );
    await pumpEventQueue();

    var notified = 0;
    provider.addListener(() => notified++);

    await provider.startCall();
    expect(transportCreated, 1);
    expect(provider.session, isNotNull);
    expect(provider.session!.status, RealtimeCallStatus.connecting);
    expect(provider.isInCall, isTrue);
    expect(notified, greaterThan(0));

    transport.push({
      'type': 'session.created',
      'session': {'id': 'dlg-9'},
    });
    await pumpEventQueue();
    expect(provider.session!.status, RealtimeCallStatus.active);
    expect(provider.session!.sessionId, 'dlg-9');

    // 通话中重复 startCall 被忽略
    final before = provider.session;
    await provider.startCall();
    expect(provider.session, same(before));
    expect(transportCreated, 1);

    // 来一轮对话
    transport.push({'type': 'response.output_text.delta', 'delta': '你好'});
    await pumpEventQueue();
    expect(provider.session!.turns.length, 1);

    // 通话中 clearTurns 无效
    provider.clearTurns();
    expect(provider.session!.turns.length, 1);

    // 静音 / 判停 / 打断 透传到会话
    provider.toggleMute();
    expect(provider.session!.micMuted, isTrue);
    provider.toggleMute();
    expect(provider.session!.micMuted, isFalse);
    provider.forceCommit();
    provider.interrupt();
    expect(transport.eventsOfType('input_audio_buffer.commit').length, 1);
    expect(transport.eventsOfType('response.cancel').length, 1);

    // 挂断：发 session.close，等 session.closed 后收尾
    final hangUpFuture = provider.hangUp();
    await pumpEventQueue();
    expect(provider.session!.status, RealtimeCallStatus.closing);
    expect(provider.isInCall, isTrue);
    expect(transport.eventsOfType('session.close').length, 1);

    transport.push({'type': 'session.closed'});
    await hangUpFuture;
    await pumpEventQueue();
    expect(provider.session!.status, RealtimeCallStatus.ended);
    expect(provider.isInCall, isFalse);

    // 结束后可清空对话回到 idle
    provider.clearTurns();
    expect(provider.session!.turns, isEmpty);
    expect(provider.session!.status, RealtimeCallStatus.idle);

    provider.dispose();
    expect(transport.closed, isTrue);
  });

  test('上一次通话结束后再次 startCall 会换新会话，旧会话被释放', () async {
    SharedPreferences.setMockInitialValues({
      RealtimeCallProvider.prefsKey: RealtimeCallConfig.encode(
        const RealtimeCallConfig(apiKey: 'test-key'),
      ),
    });
    final transports = <FakeTransport>[];
    final mics = <FakeMic>[];
    final speakers = <FakeSpeaker>[];
    final provider = RealtimeCallProvider(
      transportFactory: () {
        final t = FakeTransport();
        transports.add(t);
        return t;
      },
      micFactory: () {
        final m = FakeMic();
        mics.add(m);
        return m;
      },
      speakerFactory: () {
        final s = FakeSpeaker();
        speakers.add(s);
        return s;
      },
    );
    await pumpEventQueue();

    await provider.startCall();
    final first = provider.session!;
    transports[0].push({
      'type': 'session.created',
      'session': {'id': 'dlg-1'},
    });
    await pumpEventQueue();
    final close = provider.hangUp();
    await pumpEventQueue();
    transports[0].push({'type': 'session.closed'});
    await close;
    expect(first.status, RealtimeCallStatus.ended);

    await provider.startCall();
    expect(provider.session, isNot(same(first)));
    expect(provider.session!.status, RealtimeCallStatus.connecting);
    expect(transports.length, 2);
    expect(transports[0].closed, isTrue);

    provider.dispose();
  });

  test('工厂抛错时 startCall 进入错误态而不是崩溃', () async {
    SharedPreferences.setMockInitialValues({
      RealtimeCallProvider.prefsKey: RealtimeCallConfig.encode(
        const RealtimeCallConfig(apiKey: 'test-key'),
      ),
    });
    final transport = FakeTransport()..connectError = Exception('offline');
    final provider = RealtimeCallProvider(
      transportFactory: () => transport,
      micFactory: FakeMic.new,
      speakerFactory: FakeSpeaker.new,
    );
    await pumpEventQueue();
    await provider.startCall();
    await pumpEventQueue();
    expect(provider.session!.status, RealtimeCallStatus.ended);
    expect(provider.session!.errorMessage, startsWith('连接失败：'));
    expect(provider.isInCall, isFalse);
    provider.dispose();
  });
}