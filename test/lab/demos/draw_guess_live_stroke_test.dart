// test/lab/demos/draw_guess_live_stroke_test.dart
//
// #172 r1 —— 笔迹流畅度专项：DgLiveStroke 通知语义 + 画板分层重绘契约。
//
// 旧实现（#142 r4）的缺陷：ValueNotifier<List<double>> 用 `==` 判变，而
// List 的 `==` 是同一性比较 —— 原地 add 后把同一个实例赋回去不通知 →
// 指针移动时画板层不重绘 → 笔迹「不跟手」。这里钉死新实现的通知契约：
// 每次指针事件恰好一次重绘通知。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/demos/draw_guess_lua/draw_guess_board.dart'
    show DgBoard;
import 'package:xiaodouzi_fr/lab/demos/draw_guess_lua/draw_guess_engine.dart';

void main() {
  group('DgLiveStroke 通知语义（#172 r1）', () {
    test('begin/add/clear 每次恰好一次 notifyListeners', () {
      final live = DgLiveStroke();
      var notified = 0;
      live.addListener(() => notified++);

      // begin：起点 + 1 次通知
      live.begin(10, 20, color: 0xFFFF0000, width: 6);
      expect(notified, 1);
      expect(live.pixels, [10, 20]);
      expect(live.pointCount, 1);
      expect(live.color, 0xFFFF0000);
      expect(live.width, 6);

      // 每次移动恰好一次通知（旧 ValueNotifier 实现这里是 0 次）
      live.add(30, 40);
      expect(notified, 2);
      expect(live.pointCount, 2);

      live.add(50, 60);
      expect(notified, 3);

      // clear：清空 + 通知
      live.clear();
      expect(notified, 4);
      expect(live.isEmpty, isTrue);
      // 空状态再 clear 不重复通知
      live.clear();
      expect(notified, 4);
    });

    test('单帧内 N 次移动 = N 次通知（不合并、不丢失）', () {
      final live = DgLiveStroke();
      var notified = 0;
      live.addListener(() => notified++);
      live.begin(0, 0, color: 0, width: 4);
      for (var i = 1; i <= 60; i++) {
        live.add(i.toDouble(), i.toDouble());
      }
      // 1 次 begin + 60 次 add = 61 次通知
      expect(notified, 61);
      expect(live.pointCount, 61);
    });

    test('confirmedPoints 更新由 begin 重置', () {
      final live = DgLiveStroke();
      live.begin(0, 0, color: 0, width: 4);
      live.confirmedPoints = 5;
      expect(live.confirmedPoints, 5);
      live.begin(1, 1, color: 0, width: 4);
      expect(live.confirmedPoints, 0);
    });
  });

  group('DgBoard 分层重绘（#172 r1）', () {
    testWidgets('带 liveStroke 时是两层 CustomPaint（静态层 + 实时层）', (tester) async {
      final live = DgLiveStroke();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 300,
                child: DgBoard(
                  strokes: const [
                    DgStroke(color: 0xFF000000, width: 4, points: [0.1, 0.1, 0.9, 0.9]),
                  ],
                  liveStroke: live,
                  canDraw: true,
                  onPanStart: (_) {},
                  onPanMove: (_) {},
                  onPanEnd: () {},
                  onPanCancel: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 两层 CustomPaint（静态 + 实时）——分层重绘的前提
      final paints = tester.widgetList<CustomPaint>(
        find.descendant(of: find.byType(DgBoard), matching: find.byType(CustomPaint)),
      );
      expect(paints.length, 2);

      // 手势层存在
      expect(find.byType(GestureDetector), findsOneWidget);
    });

    testWidgets('不带 liveStroke 时只有静态层', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 300,
                child: DgBoard(
                  strokes: const [],
                  canDraw: true,
                  onPanStart: (_) {},
                  onPanMove: (_) {},
                  onPanEnd: () {},
                  onPanCancel: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final paints = tester.widgetList<CustomPaint>(
        find.descendant(of: find.byType(DgBoard), matching: find.byType(CustomPaint)),
      );
      expect(paints.length, 1);
    });

    testWidgets('canDraw=false 时无手势层（猜手/围观只读）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 300,
                child: DgBoard(
                  strokes: const [],
                  canDraw: false,
                  onPanStart: (_) {},
                  onPanMove: (_) {},
                  onPanEnd: () {},
                  onPanCancel: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GestureDetector), findsNothing);
    });
  });

  group('DgStroke stroke_id 序列化（#172 r1）', () {
    test('toJson/fromJson 带笔画 id 往返', () {
      const s = DgStroke(
        color: 0xFF123456,
        width: 4.5,
        points: [0.1, 0.2, 0.3, 0.4],
        strokeId: 7,
      );
      final j = s.toJson();
      expect(j['stroke_id'], 7);
      final back = DgStroke.fromJson(j);
      expect(back.strokeId, 7);
      expect(back.points, s.points);
      expect(back.color, s.color);
    });

    test('不带 stroke_id 的旧客户端 payload 兼容（null）', () {
      final back = DgStroke.fromJson({
        'color': 255,
        'width': 4,
        'points': [0.1, 0.2],
      });
      expect(back.strokeId, isNull);
    });

    test('toJson 不带 stroke_id 时不产生该字段（旧服务端兼容）', () {
      const s = DgStroke(color: 0xFF000000, width: 4, points: [0.1, 0.2]);
      expect(s.toJson().containsKey('stroke_id'), isFalse);
    });
  });
}
