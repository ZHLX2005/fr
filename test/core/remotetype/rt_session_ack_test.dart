// test/core/remotetype/rt_session_ack_test.dart
//
// RtSession 的 ACK 链路端到端回归（进程内起「假 mn-rt」WS 服务，驱动真 RtSession）：
//   · 服务端对手机推送文本的投递回执 {type:'ack', ok:false, status} 必须变成
//     deliveryFailed 事件（旧实现只认 {ack:{...}}，ok:false 静默丢失）；
//   · PC 端 serve 重启后 ACK 序归零 + 换 sid，手机端仍须接受（旧实现按 seq
//     单调把重启后的全部 ACK 丢光 → 端到端一直未确认）；
//   · ACK 丢失时看门狗按新 seq 重发同一份全文快照，补到 ACK 后收敛；
//   · 发送模式句尾 Enter 与重放不挂看门狗（避免二次发送 / 重复副本）。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_constants.dart';
import 'package:xiaodouzi_fr/core/remotetype/protocol/rt_crypto.dart';
import 'package:xiaodouzi_fr/core/remotetype/protocol/rt_session.dart';

class _Frame {
  _Frame(this.seq, this.plain);

  final int seq;
  final Map<String, dynamic> plain;
}

Future<void> _waitFor(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) break;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;
  late RtDerived derived;
  late List<_Frame> frames;
  late List<WebSocket> peers;
  late Future<void> Function(WebSocket ws, _Frame frame) onText;

  Future<void> sendPcAck(
    WebSocket ws, {
    required int applied,
    required int ackSeq,
    String sid = 'pcA',
  }) async {
    final ack = await rtSeal(
      key: derived.keyPcToPhone,
      aad: rtBuildAad(derived.room, kRtDirPcToPhone, ackSeq),
      plaintext: {'applied_seq': applied, 'ts': 0},
      sid: sid,
      seq: ackSeq,
    );
    ws.add(jsonEncode({'type': 'ack', 'ack': ack}));
  }

  Future<void> startFakeServer() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((req) async {
      if (req.uri.path == '/clients') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({'ok': true, 'clients': ['pc-t']}),
        );
        await req.response.close();
        return;
      }
      if (req.uri.path == '/ws') {
        final ws = await WebSocketTransformer.upgrade(req);
        peers.add(ws);
        ws.listen((raw) async {
          final msg = jsonDecode(raw as String) as Map<String, dynamic>;
          if (msg['type'] == 'register') {
            ws.add(
              jsonEncode({
                'type': 'registered',
                'role': 'phone',
                'clientId': null,
                'phoneId': msg['phoneId'],
              }),
            );
            return;
          }
          if (msg['type'] == 'ping') {
            ws.add(jsonEncode({'type': 'pong', 'ts': 0}));
            return;
          }
          final text = msg['text'];
          if (text is! String) return;
          final env = jsonDecode(text) as Map<String, dynamic>;
          final seq = (env['seq'] as num).toInt();
          final Map<String, dynamic> plain;
          try {
            plain = await rtOpen(
              key: derived.keyPhoneToPc,
              aad: rtBuildAad(derived.room, kRtDirPhoneToPc, seq),
              envelope: env,
            );
          } catch (_) {
            return;
          }
          final frame = _Frame(seq, plain);
          frames.add(frame);
          await onText(ws, frame);
        });
      }
    });
  }

  RtSession newSession() => RtSession(
    serverUrl: 'http://127.0.0.1:${server.port}',
    key: 'TESTKEY123',
    targetClientId: 'pc-t',
  );

  setUp(() async {
    derived = await rtDeriveFromKey('TESTKEY123');
    frames = [];
    peers = [];
    onText = (_, _) async {};
    await startFakeServer();
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test('服务端投递回执 ok:false → deliveryFailed（不再静默）', () async {
    final session = newSession();
    addTearDown(session.dispose);
    final events = <RtEvent>[];
    final sub = session.events.listen(events.add);
    addTearDown(sub.cancel);

    await session.connect();
    onText = (ws, frame) async {
      ws.add(
        jsonEncode({
          'type': 'ack',
          'ok': false,
          'status': 'target_offline',
          'clientId': 'pc-t',
        }),
      );
    };
    await session.syncText('hi');
    await _waitFor(
      () => events.any((e) => e.kind == RtEventKind.deliveryFailed),
    );
    final failed = events.where((e) => e.kind == RtEventKind.deliveryFailed);
    expect(failed, isNotEmpty);
    expect(failed.first.detail, contains('不在线'));
    expect(session.e2eConfirmed, isFalse, reason: '服务端回执不是端到端 ACK');
  });

  test('服务端回执 ok:true 只表示已转发，不当作端到端确认', () async {
    final session = newSession();
    addTearDown(session.dispose);
    final events = <RtEvent>[];
    final sub = session.events.listen(events.add);
    addTearDown(sub.cancel);

    await session.connect();
    onText = (ws, frame) async {
      ws.add(
        jsonEncode({
          'type': 'ack',
          'ok': true,
          'status': 'forwarded',
          'clientId': 'pc-t',
        }),
      );
    };
    await session.syncText('hi');
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(events.any((e) => e.kind == RtEventKind.deliveryFailed), isFalse);
    expect(session.e2eConfirmed, isFalse);
  });

  test('PC 重启后 ackSeq 归零 + 换 sid：ACK 仍被接受', () async {
    final session = newSession();
    addTearDown(session.dispose);
    final events = <RtEvent>[];
    final sub = session.events.listen(events.add);
    addTearDown(sub.cancel);
    final appliedSeqs = <int>[];
    final ackSub = session.ackAppliedSeqs.listen(appliedSeqs.add);
    addTearDown(ackSub.cancel);

    await session.connect();
    onText = (ws, frame) async {
      if (frames.length == 1) {
        await sendPcAck(ws, applied: frame.seq, ackSeq: 1, sid: 'pcA');
      } else {
        // 模拟 PC serve 重启：sid 变了，ackSeq 从 1 重新计数。
        await sendPcAck(ws, applied: frame.seq, ackSeq: 1, sid: 'pcB');
      }
    };

    await session.syncText('a');
    await _waitFor(() => appliedSeqs.contains(1));
    expect(session.e2eConfirmed, isTrue);

    await session.syncText('ab');
    await _waitFor(() => appliedSeqs.contains(2));
    expect(appliedSeqs, contains(2));
    expect(
      events.where((e) => e.kind == RtEventKind.e2eConfirmed).length,
      2,
    );
  });

  test('ACK 丢失：看门狗按新 seq 重发同一份全文快照，补到 ACK 后收敛', () async {
    final session = newSession();
    addTearDown(session.dispose);
    final events = <RtEvent>[];
    final sub = session.events.listen(events.add);
    addTearDown(sub.cancel);
    final appliedSeqs = <int>[];
    final ackSub = session.ackAppliedSeqs.listen(appliedSeqs.add);
    addTearDown(ackSub.cancel);

    await session.connect();
    onText = (ws, frame) async {
      // 第一帧故意不回 ACK；看门狗重发的第二帧才回。
      if (frames.length >= 2) {
        await sendPcAck(
          ws,
          applied: frame.seq,
          ackSeq: frames.length,
          sid: 'pcA',
        );
      }
    };

    await session.syncText('hello');
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(frames.length, 1, reason: '看门狗未到点前不重发');

    await _waitFor(
      () => frames.length >= 2,
      timeout: const Duration(seconds: 3),
    );
    expect(frames.length, greaterThanOrEqualTo(2));
    expect(frames[0].plain['text'], 'hello');
    expect(frames[1].plain['text'], 'hello');
    expect(frames[1].seq, greaterThan(frames[0].seq), reason: '重发必须换新 seq');
    expect(frames[1].plain['replay'], isNull);
    // 连接仍在线但 PC 没回 ACK → ackTimeout 事件（与断线重连的事件不同）
    expect(
      events.where((e) => e.kind == RtEventKind.ackTimeout),
      isNotEmpty,
    );
    expect(
      events.where((e) => e.kind == RtEventKind.disconnected),
      isEmpty,
      reason: '只是没 ACK，不是断线',
    );

    await _waitFor(() => appliedSeqs.contains(frames[1].seq));
    expect(appliedSeqs, contains(frames[1].seq));
    expect(session.e2eConfirmed, isTrue);
    expect(session.awaitingAck, isFalse);
  });

  test('socket 断开：发 willRetry 的 disconnected 且 isReconnecting=true（区分断线重连）', () async {
    final session = newSession();
    addTearDown(session.dispose);
    final events = <RtEvent>[];
    final sub = session.events.listen(events.add);
    addTearDown(sub.cancel);

    await session.connect();
    expect(session.isConnected, isTrue);
    expect(session.isReconnecting, isFalse);

    // 服务端断开这条 WS：会话进入自动重连梯
    await peers.single.close();
    await _waitFor(
      () => events.any(
        (e) => e.kind == RtEventKind.disconnected && e.willRetry,
      ),
    );
    expect(
      events.any(
        (e) => e.kind == RtEventKind.disconnected && e.willRetry,
      ),
      isTrue,
    );
    expect(session.isConnected, isFalse);
    expect(session.isReconnecting, isTrue);
  });

  test('发送模式句尾 Enter 不做重发（避免二次发送）', () async {
    final session = newSession();
    addTearDown(session.dispose);

    await session.connect();
    onText = (ws, frame) async {}; // 永不 ACK

    await session.syncText('hello\n', enterMode: 'enter');
    await Future<void>.delayed(const Duration(milliseconds: 2400));
    expect(frames.length, 1, reason: '发送模式快照不进看门狗');
  });

  test('重放发送撤掉待确认普通快照的看门狗（避免覆盖副本）', () async {
    final session = newSession();
    addTearDown(session.dispose);

    await session.connect();
    onText = (ws, frame) async {}; // 永不 ACK

    await session.syncText('plain');
    await session.syncText('plain', replay: true);
    await Future<void>.delayed(const Duration(milliseconds: 2400));
    expect(frames.length, 2, reason: '重放后不再重发旧普通快照');
    expect(frames[1].plain['replay'], isTrue);
  });
}
