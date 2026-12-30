// test/lab/demos/draw_guess_lua_test.dart
//
// #137 r3 — 你画我猜（联机）单测：引擎解析层 + Lua 脚本契约（字符串级断言）。
// 脚本的运行时行为由 .tool/137/lua_check（gopher-lua 冒烟）覆盖。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/lab_bootstrap.dart';
import 'package:xiaodouzi_fr/lab/lab_container.dart';
import 'package:xiaodouzi_fr/lab/demos/draw_guess_lua_demo.dart'
    show kDrawGuessLuaSlug;
import 'package:xiaodouzi_fr/lab/demos/draw_guess_lua/draw_guess_board.dart';
import 'package:xiaodouzi_fr/lab/demos/draw_guess_lua/draw_guess_engine.dart';
import 'package:xiaodouzi_fr/core/game_center/game_meta.dart';

Snapshot _snap(Map<String, dynamic> ctx) => Snapshot(
      roomCode: 'TEST01',
      scriptHash: 'h',
      context: ctx,
      state: 'playing',
      version: 1,
      createdAt: DateTime(2026, 12, 25),
      updatedAt: DateTime(2026, 12, 25),
      history: const [],
    );

void main() {
  group('DgStroke', () {
    test('normalizePoints 落 0..1 且 3 位小数', () {
      final pts = DgStroke.normalizePoints(
        [0, 0, 400, 300, 800, 600],
        width: 800,
        height: 600,
      );
      expect(pts, [0.0, 0.0, 0.5, 0.5, 1.0, 1.0]);
    });

    test('normalizePoints 越界裁剪', () {
      final pts = DgStroke.normalizePoints(
        [-10, -10, 900, 700],
        width: 800,
        height: 600,
      );
      expect(pts[0], 0.0);
      expect(pts[1], 0.0);
      expect(pts[2], 1.0);
      expect(pts[3], 1.0);
    });

    test('零尺寸画布安全返回空', () {
      expect(DgStroke.normalizePoints([1, 2, 3, 4], width: 0, height: 0), isEmpty);
    });

    test('toJson / fromJson 往返', () {
      final s = DgStroke(color: 0xFF123456, width: 4.5, points: [0.1, 0.2, 0.3]);
      final j = s.toJson();
      final back = DgStroke.fromJson(j);
      expect(back.color, s.color);
      expect(back.width, s.width);
      expect(back.points, s.points);
    });
  });

  group('snapshot 解析', () {
    test('dgStrokesFromSnapshot 解析 paths[]', () {
      final s = _snap({
        'paths': [
          {'color': 255, 'width': 4, 'points': [0.1, 0.1, 0.2, 0.2]},
          {'color': 0xFF00FF00, 'width': 2, 'points': [0.5, 0.5]},
        ],
      });
      final strokes = dgStrokesFromSnapshot(s);
      expect(strokes, hasLength(2));
      expect(strokes[0].color, 255);
      expect(strokes[1].points, [0.5, 0.5]);
    });

    test('dgStrokesFromSnapshot 空/非法 context 安全返回空', () {
      expect(dgStrokesFromSnapshot(null), isEmpty);
      expect(dgStrokesFromSnapshot(_snap({})), isEmpty);
      expect(dgStrokesFromSnapshot(_snap({'paths': 'bad'})), isEmpty);
      expect(
        dgStrokesFromSnapshot(_snap({'paths': ['bad', 42]})),
        isEmpty,
      );
    });

    test('dgFeedFromSnapshot 解析 guessFeed', () {
      final s = _snap({
        'guessFeed': [
          {'kind': 'chat', 'from': 'A', 'alias': 'Alice', 'text': '是猫吗', 'seq': 1},
          {'kind': 'close', 'from': 'A', 'alias': 'Alice', 'seq': 2},
          {'kind': 'correct', 'from': 'B', 'alias': 'Bob', 'text': '120', 'seq': 3},
          {'kind': 'system', 'text': '时间到！', 'seq': 4},
          {'kind': 'whatever', 'seq': 5},
        ],
      });
      final feed = dgFeedFromSnapshot(s);
      expect(feed, hasLength(5));
      expect(feed[0].kind, DgFeedKind.chat);
      expect(feed[1].kind, DgFeedKind.close);
      expect(feed[1].text, isNull);
      expect(feed[2].kind, DgFeedKind.correct);
      expect(feed[2].text, '120');
      expect(feed[3].kind, DgFeedKind.system);
      expect(feed[4].kind, DgFeedKind.chat); // 未知 kind 兜底
      expect(feed.map((e) => e.seq).toList(), [1, 2, 3, 4, 5]);
    });
  });

  group('DgRoom 权威读取', () {
    test('drawerId / word / mask / scores / deadlines', () {
      final s = _snap({
        'drawer_id': 'B',
        'word': '苹果',
        'mask': '＿ ＿',
        'scores': {'A': 120, 'B': 50},
        'deadline': 1766630400,
        'turn_end_deadline': 1766630410,
        'round_no': 2,
        'total_rounds': 3,
      });
      expect(DgRoom.drawerId(s), 'B');
      expect(DgRoom.word(s), '苹果');
      expect(DgRoom.mask(s), '＿ ＿');
      expect(DgRoom.scores(s)['A'], 120);
      expect(DgRoom.scores(s)['B'], 50);
      expect(DgRoom.deadline(s), 1766630400);
      expect(DgRoom.turnEndDeadline(s), 1766630410);
      expect(DgRoom.roundNo(s), 2);
      expect(DgRoom.totalRounds(s), 3);
      expect(DgRoom.amDrawer(s, 'B'), isTrue);
      expect(DgRoom.amDrawer(s, 'A'), isFalse);
      expect(DgRoom.turnPhase(s), isNull);
    });

    test('null 快照全兜底不抛', () {
      expect(DgRoom.drawerId(null), isNull);
      expect(DgRoom.word(null), isNull);
      expect(DgRoom.scores(null), isEmpty);
      expect(DgRoom.players(null), isEmpty);
      expect(DgRoom.amDrawer(null, 'A'), isFalse);
    });

    test('word 被服务端裁剪为 null 时安全', () {
      final s = _snap({'drawer_id': 'B', 'word': null, 'mask': '＿ ＿'});
      expect(DgRoom.word(s), isNull);
      expect(DgRoom.mask(s), '＿ ＿');
      expect(DgRoom.amDrawer(s, 'B'), isTrue);
      expect(DgRoom.amDrawer(s, 'A'), isFalse);
    });
  });

  group('Lua 脚本契约（字符串级）', () {
    test('kDrawGuessScript 顶层全局 + definition 一致', () {
      final script = kDrawGuessScript;
      // 元函数三件套 + 全部 action handler 顶层全局定义
      for (final name in [
        'on_init', 'on_join', 'on_leave',
        'on_action_ACK', 'on_action_START', 'on_action_DRAW',
        'on_action_CLEAR', 'on_action_UNDO', 'on_action_GUESS',
        'on_action_ROUND_TIMEOUT', 'on_action_NEXT_TURN', 'on_action_RESET',
      ]) {
        expect(script, contains('$name = function'),
            reason: 'handler 必须顶层全局定义（Ca04 §2）');
        expect(script, contains('"$name"'), reason: 'definition.functions 必须登记');
      }
    });

    test('词表不进 action 参数、掩码/揭晓在服务端', () {
      final script = kDrawGuessScript;
      // 词由服务端 pick_word 摇号，客户端无上传词的 action
      expect(script, contains('function pick_word'));
      expect(script, contains('ISC'));
      // deadline 校验（回合计时）
      expect(script, contains('c.deadline'));
      expect(script, contains('os.time()'));
      // feed 环封顶
      expect(script, contains('FEED_CAP'));
    });

    test('词表数量与常量镜像', () {
      // Lua ROUND_SECONDS = 90 / TURN_END 8 / 3 轮（客户端常量镜像，#142 r4 加长）
      expect(kDgRoundSeconds, 90);
      expect(kDgTurnEndSeconds, 8);
      expect(kDgTotalRounds, 3);
      expect(kDrawGuessScript, contains('local ROUND_SECONDS   = 90'));
      expect(kDrawGuessScript, contains('local TURN_END_SECONDS = 8'));
      expect(kDrawGuessScript, contains('local TOTAL_ROUNDS    = 3'));
    });

    test('draw_guess 声明 private_fields/private_viewers，end_turn 清空', () {
      final script = kDrawGuessScript;
      final begin = script.substring(
        script.indexOf('function begin_turn(c)'),
        script.indexOf('function start_rounds(c)'),
      );
      expect(begin, contains('c.private_fields = { "word" }'));
      expect(begin, contains('c.private_viewers = {}'));
      expect(begin, contains('c.private_viewers[c.drawer_id] = true'));
      final end = script.substring(
        script.indexOf('function end_turn(c)'),
        script.indexOf('function begin_turn(c)'),
      );
      expect(end, contains('c.private_fields = nil'));
      expect(end, contains('c.private_viewers = nil'));
      expect('c.private_fields ='.allMatches(script), hasLength(2));
      expect('c.private_viewers ='.allMatches(script), hasLength(2));
    });

    test('#172 r1 DRAW：stroke_id 增量批次追加进同一条 path，旧语义向后兼容', () {
      final script = kDrawGuessScript;
      // stroke_id 读取 + 同笔追加分支
      expect(script, contains('local sid = p.stroke_id'));
      expect(script, contains('path.stroke_id == sid'));
      expect(script, contains('stroke_id = sid'));
      // 追加分支提前 return（不再 insert 新 path）
      final draw = script.substring(
        script.indexOf('on_action_DRAW = function'),
        script.indexOf('on_action_CLEAR = function'),
      );
      expect(draw, contains('target.points[base + i] = flat[i]'));
      // sid 为 nil（老客户端）时不得进入匹配：老 path 没有 stroke_id 字段，
      // 不判空会把 `path.stroke_id == nil` 误判成同一条。
      expect(draw, contains('if sid ~= nil then'));
      expect(draw, isNot(contains('if sid ~= nil and #c.paths > 0 then')));
      // 回溯匹配（不只看最后一条 path）：老 path 可能夹在批次之间
      expect(draw, contains('for i = #c.paths, 1, -1 do'));
    });

    test('#172 r1 建房身份兜底：on_init 无身份时由首个 join 者当房主', () {
      final script = kDrawGuessScript;
      final init = script.substring(
        script.indexOf('on_init = function'),
        script.indexOf('on_join = function'),
      );
      // 线上 relay 的 on_init 只给 initial_params（无 device_id/alias）
      expect(init, contains('local host = p.device_id'));
      expect(init, contains('if host ~= nil then'));
      // 不得再有裸用 p.device_id 的建表（否则线上建房 422）
      expect(init, isNot(contains('c.players[p.device_id] = p.alias')));
      expect(init, isNot(contains('table.insert(c.order, p.device_id)')));
      // on_join 兜底设房主
      final join = script.substring(
        script.indexOf('on_join = function'),
        script.indexOf('on_leave = function'),
      );
      expect(join, contains('if c.host_id == nil then'));
      expect(join, contains('c.host_id = p.device_id'));
    });

    test('#153 对话系统：共享 EMOJI/CHAT 段已拼入，旧 EMOTE 退役', () {      final script = kDrawGuessScript;
      // 与国际象棋同一套共享段（assembleLuaScript 拼装）
      expect(script, contains('on_action_EMOJI = function'));
      expect(script, contains('on_action_CHAT = function'));
      expect(script, contains('c.emojiRing'));
      expect(script, contains('c.chatRing'));
      // 旧 #142 自定义 EMOTE 整体退役
      expect(script, isNot(contains('on_action_EMOTE')));
      expect(script, isNot(contains('emoteFeed')));
      expect(script, isNot(contains('EMOTE_CAP')));
      // definition 登记（assembler 自动收集）
      expect(script, contains('"on_action_EMOJI"'));
      expect(script, contains('"on_action_CHAT"'));
      // RESET 清对话历史（跨局不泄漏）
      final reset = script.substring(
        script.indexOf('on_action_RESET = function'),
      );
      expect(reset, contains('c.emojiRing = {}'));
      expect(reset, contains('c.chatRing = {}'));
    });
  });

  group('DgBoard 画布尺寸回归（#147）', () {
    testWidgets('Stack loose 约束下 CustomPaint 非零尺寸，笔迹可见', (tester) async {
      // 复现线上布局：AspectRatio(4/3) > ClipRRect > Stack > [CustomPaint, Positioned.fill]
      // 修复前 CustomPaint 无 child → painter 收到 Size.zero → 画布全空白。
      final strokes = [
        const DgStroke(
          color: 0xFF000000,
          width: 4.0,
          points: [0.1, 0.1, 0.9, 0.9],
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final w = constraints.maxWidth;
                    return SizedBox(
                      width: w,
                      height: w * 3 / 4,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Stack(
                          children: [
                            DgBoard(
                              strokes: strokes,
                              canDraw: false,
                              onPanStart: (_) {},
                              onPanMove: (_) {},
                              onPanEnd: () {},
                              onPanCancel: () {},
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final painter = tester
          .widget<CustomPaint>(find.descendant(
            of: find.byType(DgBoard),
            matching: find.byType(CustomPaint),
          ).first)
          .painter;
      expect(painter, isNotNull);
      // 关键断言：画板层撑满 Stack，不是 Size.zero
      final size = tester.getSize(find.descendant(
        of: find.byType(DgBoard),
        matching: find.byType(CustomPaint),
      ).first);
      expect(size.width, greaterThan(100));
      expect(size.height, greaterThan(100));
    });
  });

  group('demo 注册', () {
    setUpAll(() {
      // bootstrapLab 幂等注册
      bootstrapLab();
    });

    test('slug 注册且 ASCII、GameMeta 已登记', () {
      final demo = demoRegistry.getBySlug(kDrawGuessLuaSlug);
      expect(demo, isNotNull);
      expect(demo!.slug, 'draw-guess-lua');
      expect(demo.slug.codeUnits.every((c) => c < 128), isTrue);
      expect(demo.type, DemoType.game);
      // kGameMeta 已登记（漏登记 = 游戏中心灰兜底）
      final meta = kGameMeta['draw-guess-lua'];
      expect(meta, isNotNull);
      expect(meta!.categories.contains('multiplayer'), isTrue);
      expect(meta.mode, '联机多人');
    });
  });
}
