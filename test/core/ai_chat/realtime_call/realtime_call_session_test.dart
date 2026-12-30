import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_config.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_call_session.dart';

import 'realtime_call_fakes.dart';

void main() {
  const baseConfig = RealtimeCallConfig(apiKey: 'test-key');

  group('RealtimeCallSession 建连', () {
    test('connect 用 X-Api-Key 连网关并发送 session.create；session.created 后开麦开播放并起帧泵', () {
      fakeAsync((async) {
        final transport = FakeTransport();
        final mic = FakeMic();
        final speaker = FakeSpeaker();
        final base = DateTime(2026, 1, 1, 12);
        final session = RealtimeCallSession(
          config: baseConfig,
          transport: transport,
          mic: mic,
          speaker: speaker,
          clock: () => base.add(async.elapsed),
        );

        unawaited(session.connect());
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.connecting);
        expect(session.statusLabel, '连接中…');
        expect(transport.connectedUri.toString(), RealtimeCallConfig.defaultEndpoint);
        expect(transport.connectHeaders, {'X-Api-Key': 'test-key'});
        final creates = transport.eventsOfType('session.create');
        expect(creates.length, 1);
        expect((creates.first['session'] as Map)['model'], '1.2.6.1');
        expect(mic.startCalls, 0);

        transport.push({
          'type': 'session.created',
          'session': {'id': 'dlg-abc'},
        });
        async.flushMicrotasks();

        expect(session.status, RealtimeCallStatus.active);
        expect(session.phase, RealtimeCallPhase.listening);
        expect(session.statusLabel, '正在听…');
        expect(session.sessionId, 'dlg-abc');
        expect(mic.startCalls, 1);
        expect(speaker.startCalls, 1);
        expect(speaker.startedSampleRate, 24000);

        // 帧泵：20ms 一帧，无麦克风数据时发 640 字节静音帧。
        async.elapse(const Duration(milliseconds: 20));
        final appends = transport.eventsOfType('input_audio_buffer.append');
        expect(appends.length, 1);
        final silence = base64Decode(appends.first['audio'] as String);
        expect(silence.length, RealtimeCallSession.inputFrameBytes);
        expect(silence.every((b) => b == 0), isTrue);

        // 计时器：1s 后 elapsed 走 1 秒。
        async.elapse(const Duration(seconds: 1));
        expect(session.elapsed, const Duration(seconds: 1));

        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('未填 API Key 时直接失败，不发起连接', () {
      fakeAsync((async) {
        final transport = FakeTransport();
        final session = RealtimeCallSession(
          config: const RealtimeCallConfig(),
          transport: transport,
          mic: FakeMic(),
          speaker: FakeSpeaker(),
        );
        unawaited(session.connect());
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.ended);
        expect(session.errorMessage, contains('API Key'));
        expect(session.statusLabel, '通话已中断');
        expect(transport.connectedUri, isNull);
        expect(transport.sent, isEmpty);
      });
    });

    test('transport.connect 抛错 → 记录「连接失败」并结束', () {
      fakeAsync((async) {
        final transport = FakeTransport()..connectError = Exception('boom');
        final session = RealtimeCallSession(
          config: baseConfig,
          transport: transport,
          mic: FakeMic(),
          speaker: FakeSpeaker(),
        );
        unawaited(session.connect());
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.ended);
        expect(session.errorMessage, startsWith('连接失败：'));
        expect(session.errorMessage, contains('boom'));
        expect(session.statusLabel, '通话已中断');
      });
    });

    test('connectTimeout 内未收到 session.created → 报连接超时并收尾', () {
      fakeAsync((async) {
        final transport = FakeTransport();
        final session = RealtimeCallSession(
          config: baseConfig,
          transport: transport,
          mic: FakeMic(),
          speaker: FakeSpeaker(),
          connectTimeout: const Duration(seconds: 15),
          closeTimeout: const Duration(seconds: 3),
        );
        unawaited(session.connect());
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.connecting);

        async.elapse(const Duration(seconds: 15));
        // 进入 closing：发 session.close 等 session.closed，最多等 closeTimeout。
        expect(session.status, RealtimeCallStatus.closing);
        async.elapse(const Duration(seconds: 3));
        expect(session.status, RealtimeCallStatus.ended);
        expect(session.errorMessage, '连接超时：未收到 session.created');
        expect(transport.closed, isTrue);
      });
    });

    test('静音/停止回调：挂断时停麦、flush、停播放器', () {
      fakeAsync((async) {
        final transport = FakeTransport();
        final mic = FakeMic();
        final speaker = FakeSpeaker();
        final session = RealtimeCallSession(
          config: baseConfig,
          transport: transport,
          mic: mic,
          speaker: speaker,
        );
        unawaited(session.connect());
        async.flushMicrotasks();
        transport.push({
          'type': 'session.created',
          'session': {'id': 'dlg-1'},
        });
        async.flushMicrotasks();

        unawaited(session.hangUp());
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.closing);
        expect(mic.stopCalls, 1);
        expect(speaker.flushCalls, greaterThanOrEqualTo(1));
        expect(speaker.stopCalls, 1);
        session.dispose();
        async.flushMicrotasks();
      });
    });
  });

  group('RealtimeCallSession 麦克风与静音', () {
    late FakeTransport transport;
    late FakeMic mic;
    late FakeSpeaker speaker;
    late RealtimeCallSession session;

    void boot(FakeAsync async, {bool micOk = true}) {
      transport = FakeTransport();
      mic = FakeMic()..startResult = micOk;
      speaker = FakeSpeaker();
      session = RealtimeCallSession(
        config: baseConfig,
        transport: transport,
        mic: mic,
        speaker: speaker,
      );
      unawaited(session.connect());
      async.flushMicrotasks();
      transport.push({
        'type': 'session.created',
        'session': {'id': 'dlg-1'},
      });
      async.flushMicrotasks();
    }

    test('麦克风数据按 640 字节切帧上行', () {
      fakeAsync((async) {
        boot(async);
        final chunk = Uint8List.fromList(List<int>.filled(1000, 7));
        mic.emit(chunk);
        async.elapse(const Duration(milliseconds: 20));
        var appends = transport.eventsOfType('input_audio_buffer.append');
        expect(appends.length, 1);
        expect(base64Decode(appends.first['audio'] as String),
            Uint8List.fromList(List<int>.filled(640, 7)));

        // 余 360 字节 + 再过 20ms 仍不够 640 → 发静音帧
        async.elapse(const Duration(milliseconds: 20));
        appends = transport.eventsOfType('input_audio_buffer.append');
        expect(appends.length, 2);
        expect(base64Decode(appends.last['audio'] as String),
            Uint8List.fromList(List<int>.filled(640, 0)));

        // 再补 400 字节 → 凑满一帧：360 个 7 + 280 个 9
        mic.emit(Uint8List.fromList(List<int>.filled(640, 9)));
        async.elapse(const Duration(milliseconds: 20));
        appends = transport.eventsOfType('input_audio_buffer.append');
        expect(appends.length, 3);
        final frame = base64Decode(appends.last['audio'] as String);
        expect(frame.length, 640);
        expect(frame.sublist(0, 360).every((b) => b == 7), isTrue);
        expect(frame.sublist(360).every((b) => b == 9), isTrue);

        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('静音：发 input_audio_mute.commit 并停发上行帧；恢复后发 unmute 并继续发帧', () {
      fakeAsync((async) {
        boot(async);
        session.setMicMuted(true);
        expect(session.micMuted, isTrue);
        expect(session.phase, RealtimeCallPhase.muted);
        expect(session.statusLabel, '麦克风已关');
        expect(transport.eventsOfType('input_audio_mute.commit').length, 1);

        async.elapse(const Duration(milliseconds: 200));
        expect(transport.eventsOfType('input_audio_buffer.append'), isEmpty);

        // 静音期间麦克风数据被忽略
        mic.emit(Uint8List.fromList(List<int>.filled(1280, 5)));
        session.setMicMuted(false);
        expect(session.micMuted, isFalse);
        expect(session.phase, RealtimeCallPhase.listening);
        expect(transport.eventsOfType('input_audio_unmute.commit').length, 1);

        async.elapse(const Duration(milliseconds: 20));
        final appends = transport.eventsOfType('input_audio_buffer.append');
        expect(appends.length, 1);
        expect(base64Decode(appends.first['audio'] as String).every((b) => b == 0), isTrue);

        // toggle 走同一逻辑
        session.toggleMicMuted();
        expect(session.micMuted, isTrue);
        session.toggleMicMuted();
        expect(session.micMuted, isFalse);
        expect(transport.eventsOfType('input_audio_mute.commit').length, 2);
        expect(transport.eventsOfType('input_audio_unmute.commit').length, 2);

        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('麦克风权限被拒 → 自动标为静音并通知服务端 mute', () {
      fakeAsync((async) {
        boot(async, micOk: false);
        expect(session.status, RealtimeCallStatus.active);
        expect(session.micMuted, isTrue);
        expect(session.phase, RealtimeCallPhase.muted);
        expect(session.statusLabel, '麦克风已关');
        expect(transport.eventsOfType('input_audio_mute.commit').length, 1);
        // 仍会启动播放通道，保证模型回复能播出来
        expect(speaker.startCalls, 1);
        async.elapse(const Duration(milliseconds: 100));
        expect(transport.eventsOfType('input_audio_buffer.append'), isEmpty);

        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('麦克风 start 抛异常 → 同样按静音处理，不阻断通话', () {
      fakeAsync((async) {
        transport = FakeTransport();
        mic = FakeMic()..startError = Exception('permission error');
        speaker = FakeSpeaker();
        session = RealtimeCallSession(
          config: baseConfig,
          transport: transport,
          mic: mic,
          speaker: speaker,
        );
        unawaited(session.connect());
        async.flushMicrotasks();
        transport.push({
          'type': 'session.created',
          'session': {'id': 'dlg-1'},
        });
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.active);
        expect(session.micMuted, isTrue);
        expect(session.phase, RealtimeCallPhase.muted);
        expect(transport.eventsOfType('input_audio_mute.commit').length, 1);
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('forceCommit：清空待发缓冲并发 input_audio_buffer.commit', () {
      fakeAsync((async) {
        boot(async);
        mic.emit(Uint8List.fromList(List<int>.filled(1000, 7)));
        session.forceCommit();
        expect(transport.eventsOfType('input_audio_buffer.commit').length, 1);

        async.elapse(const Duration(milliseconds: 20));
        final appends = transport.eventsOfType('input_audio_buffer.append');
        expect(appends.length, 1);
        // 缓冲已在 commit 时清掉：本帧应为静音帧
        expect(base64Decode(appends.first['audio'] as String).every((b) => b == 0), isTrue);
        session.dispose();
        async.flushMicrotasks();
      });
    });
  });

  group('RealtimeCallSession 下行事件', () {
    late FakeTransport transport;
    late FakeMic mic;
    late FakeSpeaker speaker;
    late RealtimeCallSession session;

    void boot(FakeAsync async) {
      transport = FakeTransport();
      mic = FakeMic();
      speaker = FakeSpeaker();
      session = RealtimeCallSession(
        config: baseConfig,
        transport: transport,
        mic: mic,
        speaker: speaker,
      );
      unawaited(session.connect());
      async.flushMicrotasks();
      transport.push({
        'type': 'session.created',
        'session': {'id': 'dlg-1'},
      });
      async.flushMicrotasks();
    }

    test('ASR → 文本 → 音频 → response.done 全链路', () {
      fakeAsync((async) {
        boot(async);
        transport.push({'type': 'conversation.item.input_audio_transcription.started'});
        async.flushMicrotasks();
        expect(session.turns.length, 1);
        expect(session.phase, RealtimeCallPhase.listening);
        expect(speaker.flushCalls, greaterThanOrEqualTo(1));

        transport.push({
          'type': 'conversation.item.input_audio_transcription.delta',
          'text': '你',
        });
        async.flushMicrotasks();
        expect(session.turns.single.userText, '你');
        transport.push({
          'type': 'conversation.item.input_audio_transcription.delta',
          'text': '你好呀',
        });
        async.flushMicrotasks();
        // ASR 文本是整段替换，不是追加
        expect(session.turns.single.userText, '你好呀');

        transport.push({
          'type': 'conversation.item.input_audio_transcription.completed',
          'transcript': '你好呀',
        });
        async.flushMicrotasks();
        expect(session.phase, RealtimeCallPhase.thinking);
        expect(session.statusLabel, '正在思考…');

        transport.push({'type': 'response.output_text.delta', 'delta': '嗨，'});
        async.flushMicrotasks();
        expect(session.turns.single.assistantText, '嗨，');
        expect(session.phase, RealtimeCallPhase.speaking);
        expect(session.statusLabel, '正在回复…');
        transport.push({'type': 'response.output_text.delta', 'delta': '我在呢'});
        async.flushMicrotasks();
        expect(session.turns.single.assistantText, '嗨，我在呢');

        final flushBefore = speaker.flushCalls;
        transport.push({'type': 'response.output_audio.started'});
        async.flushMicrotasks();
        expect(speaker.flushCalls, flushBefore + 1);

        final pcm = Uint8List.fromList([1, 2, 3, 4]);
        transport.push({
          'type': 'response.output_audio.delta',
          'delta': base64Encode(pcm),
        });
        async.flushMicrotasks();
        expect(speaker.writes.length, 1);
        expect(speaker.writes.single, pcm);

        transport.push({
          'type': 'response.output_audio.done',
          'status_code': '20000002',
        });
        async.flushMicrotasks();
        expect(session.exitIntentHint, isTrue);

        transport.push({
          'type': 'response.done',
          'usage': {
            'input_tokens': 100,
            'output_tokens': 20,
            'total_tokens': 120,
          },
        });
        async.flushMicrotasks();
        expect(session.totalTokens, 120);
        expect(session.turns.single.done, isTrue);
        expect(session.turns.single.usageSummary, contains('total_tokens=120'));
        expect(session.phase, RealtimeCallPhase.listening);
        expect(session.statusLabel, '正在听…');

        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('output_text.done 用整段文本覆盖增量拼接结果', () {
      fakeAsync((async) {
        boot(async);
        transport.push({'type': 'response.output_text.delta', 'delta': '你'});
        transport.push({'type': 'response.output_text.done', 'text': '你好，世界'});
        async.flushMicrotasks();
        expect(session.turns.single.assistantText, '你好，世界');
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('output_audio.delta：非法 base64 被忽略，合法 delta 写入播放器', () {
      fakeAsync((async) {
        boot(async);
        transport.push({'type': 'response.output_audio.delta', 'delta': '!!!notbase64'});
        transport.push({'type': 'response.output_audio.delta', 'delta': ''});
        async.flushMicrotasks();
        expect(speaker.writes, isEmpty);

        final pcm = Uint8List.fromList([1, 2, 3]);
        transport.push({
          'type': 'response.output_audio.delta',
          'audio': base64Encode(pcm),
        });
        async.flushMicrotasks();
        expect(speaker.writes.length, 1);
        expect(speaker.writes.single, pcm);

        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('新 ASR started 会结束上一轮并开始新 turn', () {
      fakeAsync((async) {
        boot(async);
        transport.push({'type': 'response.output_text.delta', 'delta': '第一次回复'});
        async.flushMicrotasks();
        expect(session.turns.length, 1);

        transport.push({'type': 'conversation.item.input_audio_transcription.started'});
        async.flushMicrotasks();
        expect(session.turns.length, 2);
        expect(session.turns.first.done, isTrue);
        expect(session.turns.last.done, isFalse);
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('interrupt：发 response.cancel、flush 播放器并回到聆听态', () {
      fakeAsync((async) {
        boot(async);
        transport.push({'type': 'response.output_text.delta', 'delta': '正在说'});
        async.flushMicrotasks();
        expect(session.phase, RealtimeCallPhase.speaking);

        final flushBefore = speaker.flushCalls;
        session.interrupt();
        async.flushMicrotasks();
        expect(transport.eventsOfType('response.cancel').length, 1);
        expect(speaker.flushCalls, flushBefore + 1);
        expect(session.phase, RealtimeCallPhase.listening);
        expect(session.turns.single.done, isTrue);

        // 再打断一次：没有进行中的 turn 也不会出错
        session.interrupt();
        async.flushMicrotasks();
        expect(transport.eventsOfType('response.cancel').length, 2);
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('response.canceled 收尾当前 turn 并回到聆听态', () {
      fakeAsync((async) {
        boot(async);
        transport.push({'type': 'response.output_text.delta', 'delta': '一半'});
        async.flushMicrotasks();
        transport.push({'type': 'response.canceled'});
        async.flushMicrotasks();
        expect(session.phase, RealtimeCallPhase.listening);
        expect(session.turns.single.done, isTrue);
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('ASR failed 时回到聆听态且不新增轮次', () {
      fakeAsync((async) {
        boot(async);
        transport.push({'type': 'conversation.item.input_audio_transcription.started'});
        async.flushMicrotasks();
        transport.push({'type': 'conversation.item.input_audio_transcription.failed'});
        async.flushMicrotasks();
        expect(session.phase, RealtimeCallPhase.listening);
        expect(session.turns.length, 1);
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('error 事件 → 错误码写进 errorMessage 并收尾', () {
      fakeAsync((async) {
        boot(async);
        transport.push({
          'type': 'error',
          'code': 55000000,
          'message': 'authentication failed',
        });
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.closing);
        expect(session.errorMessage, contains('55000000'));
        expect(session.errorMessage, contains('authentication failed'));

        transport.push({'type': 'session.closed'});
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.ended);
        expect(session.statusLabel, '通话已中断');
        expect(session.errorMessage, contains('55000000'));
        expect(transport.closed, isTrue);
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('session.closed 由服务端主动下发 → 记录错误并收尾', () {
      fakeAsync((async) {
        boot(async);
        transport.push({'type': 'session.closed'});
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.ended);
        expect(session.errorMessage, '会话已被服务端关闭');
        expect(transport.closed, isTrue);
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('链路意外断开 → 记录「连接已断开」并结束', () {
      fakeAsync((async) {
        boot(async);
        unawaited(transport.controller.close());
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.ended);
        expect(session.errorMessage, '连接已断开');
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('无法解析或未识别的事件被忽略', () {
      fakeAsync((async) {
        boot(async);
        transport.controller.add('not json');
        transport.controller.add('[1,2,3]');
        transport.push({'type': 'session.updated'});
        transport.push({'type': 'unknown.event'});
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.active);
        session.dispose();
        async.flushMicrotasks();
      });
    });
  });

  group('RealtimeCallSession 挂断与收尾', () {
    late FakeTransport transport;
    late FakeMic mic;
    late FakeSpeaker speaker;
    late RealtimeCallSession session;

    void boot(FakeAsync async) {
      transport = FakeTransport();
      mic = FakeMic();
      speaker = FakeSpeaker();
      session = RealtimeCallSession(
        config: baseConfig,
        transport: transport,
        mic: mic,
        speaker: speaker,
        closeTimeout: const Duration(seconds: 3),
      );
      unawaited(session.connect());
      async.flushMicrotasks();
      transport.push({
        'type': 'session.created',
        'session': {'id': 'dlg-1'},
      });
      async.flushMicrotasks();
    }

    test('hangUp：发 session.close → 等 session.closed → 关连接 → ended', () {
      fakeAsync((async) {
        boot(async);
        transport.push({'type': 'conversation.item.input_audio_transcription.started'});
        async.flushMicrotasks();

        unawaited(session.hangUp());
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.closing);
        expect(session.statusLabel, '正在关闭…');
        expect(transport.eventsOfType('session.close').length, 1);
        expect(transport.closed, isFalse);

        transport.push({'type': 'session.closed'});
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.ended);
        expect(session.statusLabel, '通话已结束');
        expect(session.errorMessage, isNull);
        expect(session.exitIntentHint, isFalse);
        expect(transport.closed, isTrue);
        expect(session.turns.length, 1);

        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('hangUp：等不到 session.closed 时超过 closeTimeout 兜底结束', () {
      fakeAsync((async) {
        boot(async);
        unawaited(session.hangUp());
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.closing);
        expect(transport.closed, isFalse);

        async.elapse(const Duration(seconds: 2));
        expect(session.status, RealtimeCallStatus.closing);
        async.elapse(const Duration(seconds: 1));
        expect(session.status, RealtimeCallStatus.ended);
        expect(transport.closed, isTrue);
        expect(session.errorMessage, isNull);
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('hangUp 期间链路断开视为正常收尾，不记为错误', () {
      fakeAsync((async) {
        boot(async);
        unawaited(session.hangUp());
        async.flushMicrotasks();
        // 服务端直接断开连接（没有 session.closed）
        unawaited(transport.controller.close());
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.ended);
        expect(session.errorMessage, isNull);
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('连接中挂断也会收尾', () {
      fakeAsync((async) {
        final t = FakeTransport();
        final s = RealtimeCallSession(
          config: baseConfig,
          transport: t,
          mic: FakeMic(),
          speaker: FakeSpeaker(),
        );
        unawaited(s.connect());
        async.flushMicrotasks();
        expect(s.status, RealtimeCallStatus.connecting);
        unawaited(s.hangUp());
        async.flushMicrotasks();
        expect(s.status, RealtimeCallStatus.closing);
        expect(t.eventsOfType('session.close').length, 1);
        async.elapse(const Duration(seconds: 3));
        expect(s.status, RealtimeCallStatus.ended);
        expect(t.closed, isTrue);
        expect(s.errorMessage, isNull);
      });
    });

    test('播放通道不支持（非 Android）→ 报错并结束', () {
      fakeAsync((async) {
        transport = FakeTransport();
        mic = FakeMic();
        speaker = FakeSpeaker()
          ..startError = UnsupportedError('实时通话音频输出目前仅支持 Android 设备');
        session = RealtimeCallSession(
          config: baseConfig,
          transport: transport,
          mic: mic,
          speaker: speaker,
          closeTimeout: const Duration(seconds: 3),
        );
        unawaited(session.connect());
        async.flushMicrotasks();
        transport.push({
          'type': 'session.created',
          'session': {'id': 'dlg-1'},
        });
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.closing);
        expect(session.errorMessage, '实时通话音频输出目前仅支持 Android 设备');
        async.elapse(const Duration(seconds: 3));
        expect(session.status, RealtimeCallStatus.ended);
        expect(session.statusLabel, '通话已中断');
        expect(transport.eventsOfType('session.close').length, 1);
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('clearTurns：通话中无效；结束后可清空并回到 idle', () {
      fakeAsync((async) {
        boot(async);
        transport.push({'type': 'response.output_text.delta', 'delta': '你好'});
        async.flushMicrotasks();
        expect(session.turns.length, 1);

        session.clearTurns();
        expect(session.turns.length, 1);
        expect(session.status, RealtimeCallStatus.active);

        unawaited(session.hangUp());
        async.flushMicrotasks();
        transport.push({'type': 'session.closed'});
        async.flushMicrotasks();
        expect(session.status, RealtimeCallStatus.ended);

        session.clearTurns();
        expect(session.turns, isEmpty);
        expect(session.status, RealtimeCallStatus.idle);
        expect(session.statusLabel, '未连接');
        expect(session.totalTokens, 0);
        expect(session.elapsed, Duration.zero);
        expect(session.sessionId, isNull);
        session.dispose();
        async.flushMicrotasks();
      });
    });

    test('重复 connect 被忽略', () {
      fakeAsync((async) {
        boot(async);
        unawaited(session.connect());
        async.flushMicrotasks();
        expect(transport.eventsOfType('session.create').length, 1);
        expect(transport.connectedUri, isNotNull);
        session.dispose();
        async.flushMicrotasks();
      });
    });
  });
}
