// test/lab/demos/draw_guess_draw_order_test.dart
//
// #172 r1（A）：DRAW 批次必须**有序**到达服务端。
//
// 背景：同一笔被拆成多批上报，每批是一次独立 HTTP 往返。并发发出时
// **到达顺序不保证** → 服务端把后面的点接到前面 → 笔迹被画反。
//
// 契约（对应 lib/lab/demos/draw_guess_lua/draw_guess_widgets.dart 的
// `_drawChain` 有序链）：
//   1. 任意时刻最多 1 个 DRAW 在途（maxInFlight == 1）
//   2. 同一笔的所有批次共用同一个 stroke_id
//   3. 批次拼接后 == 手势产生的完整点序（不丢点、不乱序）

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaodouzi_fr/core/net_engine/relay_v3/relay_v3_transport.dart';
import 'package:xiaodouzi_fr/lab/demos/draw_guess_lua/draw_guess_board.dart';
import 'package:xiaodouzi_fr/lab/demos/draw_guess_lua/draw_guess_widgets.dart';

class _FakeTransport extends RelayV3Transport {
  _FakeTransport({required super.deviceId})
    : super(
        relayUrl: 'http://fake',
        alias: '我',
        httpClient: MockClient((req) async {
          final code = req.url.pathSegments.isNotEmpty
              ? req.url.pathSegments.last
              : '000000';
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <String, dynamic>{
                'ws_url': 'ws://fake/ws3/$code',
                'snapshot': _snapOf(code, const []),
              },
            }),
            200,
          );
        }),
      );
}

Map<String, dynamic> _snapOf(String code, List<Map<String, dynamic>> paths) {
  final now = DateTime.now();
  return <String, dynamic>{
    'room_code': code,
    'script_hash': 'h',
    'script_src': '',
    'context': <String, dynamic>{
      'drawer_id': 'dg-me',
      'word': '苹果',
      'mask': '＿ ＿ ＿',
      'turn_phase': 'drawing',
      'round_no': 1,
      'total_rounds': 3,
      'deadline': now.add(const Duration(seconds: 60)).millisecondsSinceEpoch ~/ 1000,
      'scores': <String, dynamic>{'dg-me': 0, 'dg-you': 0},
      'players': <String, dynamic>{'dg-me': '我', 'dg-you': '对方'},
      'paths': paths,
      'guessFeed': <dynamic>[],
    },
    'state': 'playing',
    'version': 1,
    'created_at': now.toIso8601String(),
    'updated_at': now.toIso8601String(),
    'history': <dynamic>[],
  };
}

/// 可控的 DRAW 通道：记录批次、统计在途数、由测试手动放行。
class _OrderHandle extends RoomHandle {
  _OrderHandle(
    RelayV3Transport transport,
    String code,
    String wsUrl, {
    required Snapshot initial,
  }) : super.testCreate(
         transport: transport,
         code: code,
         wsUrl: wsUrl,
         initial: initial,
       );

  final StreamController<Snapshot> _ctrl = StreamController<Snapshot>.broadcast();
  final List<Map<String, dynamic>> draws = [];
  final List<Completer<void>> _gates = [];
  final List<Map<String, dynamic>> _paths = [];

  int inFlight = 0;
  int maxInFlight = 0;

  @override
  Stream<Snapshot> get snapshots => _ctrl.stream;

  /// 放行第 [i] 个 DRAW（0 起）。
  void release(int i) => _gates[i].complete();

  /// 放行全部已发出的 DRAW（有序链：下一批要等上一批回来才会发出）。
  void releaseAll() {
    for (final g in _gates) {
      if (!g.isCompleted) g.complete();
    }
  }

  void _emit() {
    final s = Snapshot.fromJson(_snapOf('S00001', _paths));
    latest = s;
    _ctrl.add(s);
  }

  @override
  Future<Snapshot> applyAction({
    required String type,
    required Map<String, dynamic> params,
    int? expectVersion,
    String? sourceDeviceId,
  }) async {
    if (type == 'DRAW') {
      draws.add(Map<String, dynamic>.from(params));
      inFlight += 1;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      final gate = Completer<void>();
      _gates.add(gate);
      await gate.future;
      inFlight -= 1;
      // 服务端把批次追加进同一条 path（回包里带上 stroke_id）
      final sid = params['stroke_id'];
      if (sid != null) {
        _paths.add(<String, dynamic>{
          'color': params['color'],
          'width': params['width'],
          'points': params['points'],
          'from': 'dg-me',
          'stroke_id': sid,
        });
      }
      _emit();
      return latest!;
    }
    return latest!;
  }

  @override
  Future<Snapshot> fetchSnapshot() async => latest!;
}

void main() {
  testWidgets('#172 r1 DRAW 批次有序：最多 1 个在途 + 同笔同 id + 点序不乱', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final transport = _FakeTransport(deviceId: 'dg-me');
    final initial = Snapshot.fromJson(_snapOf('S00001', const []));
    final handle = _OrderHandle(
      transport,
      'S00001',
      'ws://fake/ws3/S00001',
      initial: initial,
    );

    await tester.pumpWidget(
      MaterialApp(home: OnlineDrawGuessPage(handle: handle, onLeave: () async {})),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final board = tester.getRect(find.byType(DgBoard));
    final g = await tester.startGesture(board.center);
    await tester.pump();

    // 节流窗口用的是**墙上时钟**（DateTime.now）→ 必须走真实延迟，
    // tester.pump 推进的是假时钟，喂不动这个窗口。
    Future<void> tick() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
    }

    // 攒够「最小批点数（8）」且过了「时间窗（90ms）」→ 触发第 1 批
    var moves = 0;
    for (var i = 0; i < 7; i++) {
      await g.moveBy(const Offset(6, -3));
      moves++;
      await tester.pump();
      await tick();
    }
    // 再补一次移动，跨过时间窗 → 触发 flush
    await g.moveBy(const Offset(6, -3));
    moves++;
    await tester.pump();
    expect(handle.draws.length, 1, reason: '应已发出第 1 批 DRAW');
    expect(handle.inFlight, 1, reason: '第 1 批在途（测试未放行）');

    // 放行第 1 批 → 服务端回包带 stroke_id → 客户端判定「服务端支持追加」
    handle.release(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    // 再攒一批（≥8 点且过时间窗）
    for (var i = 0; i < 9; i++) {
      await g.moveBy(const Offset(4, 2));
      moves++;
      await tester.pump();
      await tick();
    }
    await g.moveBy(const Offset(4, 2));
    moves++;
    await tester.pump();
    expect(handle.draws.length, 2, reason: '应已发出第 2 批 DRAW');
    expect(handle.maxInFlight, 1,
        reason: '同一时刻最多 1 个 DRAW 在途 → 服务端收到的批次顺序 == 绘制顺序');

    // 放行第 2 批（有序链：下一批要等上一批回来）
    handle.releaseAll();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    // 抬手 → 收尾批次
    await g.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(handle.draws.length, 3, reason: '抬手应发出收尾批次');
    handle.releaseAll();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(handle.maxInFlight, 1, reason: '全程最多 1 个 DRAW 在途');

    // 同一笔的所有批次共用同一个 stroke_id
    final ids = handle.draws.map((d) => d['stroke_id']).toSet();
    expect(ids.length, 1, reason: '同一笔的批次必须共用一个 stroke_id');
    expect(ids.single, isNotNull, reason: '批次必须带 stroke_id（服务端据此追加）');

    // 批次拼接 == 手势产生的点序（点数守恒，不丢点）
    final pts = <double>[];
    for (final d in handle.draws) {
      pts.addAll((d['points'] as List).cast<double>());
    }
    expect(pts.length ~/ 2, moves + 1,
        reason: '所有批次的点数之和 == 手势产生的点数（起点 1 点 + 每次移动 1 点）'
            ' 实际每批点数=${handle.draws.map((d) => (d['points'] as List).length ~/ 2).toList()}'
            ' moves=$moves');

    // 归一化后应是单调递增的折线（顺序未乱）
    final xs = <double>[];
    for (var i = 0; i < pts.length; i += 2) {
      xs.add(pts[i]);
    }
    for (var i = 1; i < xs.length; i++) {
      expect(xs[i], greaterThanOrEqualTo(xs[i - 1]),
          reason: '点序必须按绘制顺序递增（乱序说明批次到达顺序错了）');
    }

    // 卸载页面 + 停心跳
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() async {
      await handle.leave().timeout(const Duration(seconds: 2), onTimeout: () {});
    });
    await tester.pump(const Duration(milliseconds: 50));
  });
}
