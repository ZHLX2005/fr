import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/demos/doudizhu_lua/ddz_rules.dart';

void main() {
  group('DdzRules.analyze', () {
    test('牌型识别与 Lua 镜像一致', () {
      final cases = <String, (List<int>, String?, int)>{
        'single': ([0], 'single', 3),
        'pair': ([0, 13], 'pair', 3),
        'trio': ([0, 13, 26], 'trio', 3),
        'trio1': ([0, 13, 26, 1], 'trio1', 3),
        'trio2': ([0, 13, 26, 1, 14], 'trio2', 3),
        'straight5': ([0, 1, 2, 3, 4], 'straight', 7),
        'pairchain': ([0, 13, 1, 14, 2, 15], 'pairchain', 5),
        'plane': ([0, 13, 26, 1, 14, 27], 'plane', 4),
        'plane1': ([0, 13, 26, 1, 14, 27, 4, 5], 'plane1', 4),
        'plane2': ([0, 13, 26, 1, 14, 27, 4, 17, 5, 18], 'plane2', 4),
        'four2': ([0, 13, 26, 39, 6, 7], 'four2', 3),
        'four22': ([0, 13, 26, 39, 6, 19, 7, 20], 'four22', 3),
        'bomb': ([0, 13, 26, 39], 'bomb', 3),
        'rocket': ([52, 53], 'rocket', 17),
      };
      cases.forEach((name, c) {
        final p = DdzRules.analyze(c.$1);
        expect(p?.type, c.$2, reason: name);
        expect(p?.rank, c.$3, reason: name);
      });
    });

    test('非法牌型返回 null', () {
      expect(DdzRules.analyze([0, 1]), isNull);
      expect(DdzRules.analyze([0, 1, 2, 3]), isNull); // 4 张顺子不够
      expect(DdzRules.analyze([0, 13, 1, 14]), isNull); // 两对不是连对
      expect(DdzRules.analyze([0, 1, 2, 3, 12]), isNull); // 顺子不能带 2
      expect(DdzRules.analyze([]), isNull);
    });
  });

  group('DdzRules.beats', () {
    test('同型比大小 / 炸弹 / 王炸', () {
      final three = DdzRules.analyze([0])!;
      final four = DdzRules.analyze([1])!;
      final bomb = DdzRules.analyze([0, 13, 26, 39])!;
      final rocket = DdzRules.analyze([52, 53])!;
      final pair = DdzRules.analyze([0, 13])!;

      expect(DdzRules.beats(four, three), isTrue);
      expect(DdzRules.beats(three, four), isFalse);
      expect(DdzRules.beats(bomb, four), isTrue);
      expect(DdzRules.beats(four, bomb), isFalse);
      expect(DdzRules.beats(rocket, bomb), isTrue);
      expect(DdzRules.beats(pair, three), isFalse);
      expect(DdzRules.beats(three, null), isTrue);
    });
  });

  test('suggest 返回可压的最小单张 / 炸弹', () {
    final hand = [0, 1, 13, 26, 39, 52, 53];
    final hint = DdzRules.suggest(hand, DdzRules.analyze([1]));
    expect(hint, isNotNull);
    final p = DdzRules.analyze(hint!);
    expect(p, isNotNull);
    expect(p!.rank, greaterThan(4));
  });
}