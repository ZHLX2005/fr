import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/demos/doudizhu_lua/ddz_engine.dart';

/// 构造一份只带 state / seats 的快照（其余字段对判定无影响）。
Snapshot snap(String state, List<String> seats) => Snapshot(
      roomCode: 'ROOM01',
      scriptHash: 'h',
      context: <String, dynamic>{'seats': seats},
      state: state,
      version: 1,
      createdAt: DateTime(2026, 12, 10),
      updatedAt: DateTime(2026, 12, 10),
      history: const [],
    );

void main() {
  const me = 'dev-a';
  const others = <String>['dev-b', 'dev-c'];

  group('DdzRoom.isRematch', () {
    test('房主 RESET（ended → lobby，座位保留）= 合法 rematch', () {
      final prev = snap('ended', [me, ...others]);
      final next = snap('lobby', [me, ...others]);
      expect(DdzRoom.isRematch(prev, next, me), isTrue);
    });

    test('快照端点重跑 on_init（座位被清空）仍按回退处理', () {
      final prev = snap('ended', [me, ...others]);
      final next = snap('lobby', const <String>[]);
      expect(DdzRoom.isRematch(prev, next, me), isFalse);
    });

    test('我已被移出座位（离开后 RESET）不算 rematch', () {
      final prev = snap('ended', [me, ...others]);
      final next = snap('lobby', others);
      expect(DdzRoom.isRematch(prev, next, me), isFalse);
    });

    test('非 ended → lobby / 首帧 / 同态都不是 rematch', () {
      expect(
        DdzRoom.isRematch(snap('playing', [me]), snap('lobby', [me]), me),
        isFalse,
      );
      expect(DdzRoom.isRematch(null, snap('lobby', [me]), me), isFalse);
      expect(
        DdzRoom.isRematch(snap('ended', [me]), snap('ended', [me]), me),
        isFalse,
      );
      expect(
        DdzRoom.isRematch(snap('lobby', [me]), snap('bidding', [me]), me),
        isFalse,
      );
    });

    test('通用回退判定确实会拦下 ended → lobby（所以才需要显式放行）', () {
      expect(RoomHandle.isStateRegression('ended', 'lobby'), isTrue);
    });
  });
}
