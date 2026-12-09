// lib/lab/demos/doudizhu_lua/ddz_rules.dart
//
// 斗地主牌型识别 —— Lua `analyze` / `play_beats` 的 Dart 镜像。
//
// 用途：本地即时判定「出牌按钮是否可用 / 这手牌能不能压」，让 UI 不必等
// 服务端拒绝；服务端仍是唯一权威（Lua 侧同规则再判一次）。
//
// 牌型：
//   single 单张 / pair 对子 / trio 三张 / trio1 三带一 / trio2 三带二
//   straight 顺子（≥5 张，最大 A）
//   pairchain 连对（≥3 对，最大 A）
//   plane 飞机（连续三张，≥2 组）/ plane1 飞机带单 / plane2 飞机带对
//   four2 四带二 / four22 四带两对
//   bomb 炸弹 / rocket 王炸

import 'ddz_constants.dart';

/// 一手合法牌型。
class DdzPlay {
  /// 牌型 wire 值（与服务端 c.last_play.t 一致）。
  final String type;

  /// 主牌大小（链式牌型取最大那张）。
  final int rank;

  /// 张数（链式牌型用于要求同长度）。
  final int size;

  const DdzPlay({required this.type, required this.rank, required this.size});

  String get label => DdzRules.typeLabel(type);

  @override
  String toString() => '$label($rank/$size)';
}

class DdzRules {
  const DdzRules._();

  static const Map<String, String> typeLabels = {
    'single': '单张',
    'pair': '对子',
    'trio': '三张',
    'trio1': '三带一',
    'trio2': '三带二',
    'straight': '顺子',
    'pairchain': '连对',
    'plane': '飞机',
    'plane1': '飞机带单',
    'plane2': '飞机带对',
    'four2': '四带二',
    'four22': '四带两对',
    'bomb': '炸弹',
    'rocket': '王炸',
  };

  static String typeLabel(String type) => typeLabels[type] ?? type;

  /// 识别牌型；非法组合返回 null。
  static DdzPlay? analyze(List<int> cards) {
    final n = cards.length;
    if (n == 0) return null;

    final values = cards.map(DdzCardIds.rankValue).toList()..sort();
    final counts = <int, int>{};
    for (final v in values) {
      counts[v] = (counts[v] ?? 0) + 1;
    }
    final ranks = counts.keys.toList()..sort();

    bool isSeq(List<int> rs) {
      for (var i = 1; i < rs.length; i++) {
        if (rs[i] != rs[i - 1] + 1) return false;
      }
      return true;
    }

    // 王炸
    if (n == 2 && counts[16] == 1 && counts[17] == 1) {
      return const DdzPlay(type: 'rocket', rank: 17, size: 2);
    }
    // 炸弹
    if (n == 4 && ranks.length == 1) {
      return DdzPlay(type: 'bomb', rank: ranks.first, size: 4);
    }
    if (n == 1) return DdzPlay(type: 'single', rank: values.first, size: 1);
    if (n == 2 && ranks.length == 1) {
      return DdzPlay(type: 'pair', rank: ranks.first, size: 2);
    }
    if (n == 3 && ranks.length == 1) {
      return DdzPlay(type: 'trio', rank: ranks.first, size: 3);
    }
    if (n == 4 && ranks.length == 2) {
      for (final r in ranks) {
        if (counts[r] == 3) {
          return DdzPlay(type: 'trio1', rank: r, size: 4);
        }
      }
    }
    if (n == 5 && ranks.length == 2) {
      for (final r in ranks) {
        if (counts[r] == 3) {
          return DdzPlay(type: 'trio2', rank: r, size: 5);
        }
      }
    }
    // 顺子（≥5 连续单张，最大 A）
    if (n >= 5 && ranks.length == n && ranks.last <= 14 && isSeq(ranks)) {
      return DdzPlay(type: 'straight', rank: ranks.last, size: n);
    }
    // 连对（≥3 连续对子，最大 A）
    if (n >= 6 && n.isEven && ranks.length == n ~/ 2) {
      if (ranks.every((r) => counts[r] == 2) &&
          ranks.last <= 14 &&
          isSeq(ranks)) {
        return DdzPlay(type: 'pairchain', rank: ranks.last, size: n);
      }
    }

    final trios =
        ranks.where((r) => counts[r]! >= 3 && r <= 14).toList()..sort();

    /// 以 lo 起连续 k 个点数都恰好 3 张。
    bool windowOk(int lo, int k) {
      for (var v = lo; v < lo + k; v++) {
        if (counts[v] != 3) return false;
      }
      return true;
    }

    // 纯飞机（连续三张 ≥2 组）
    if (n % 3 == 0) {
      final k = n ~/ 3;
      if (k >= 2 && ranks.length == k && isSeq(ranks) && ranks.last <= 14) {
        if (ranks.every((r) => counts[r] == 3)) {
          return DdzPlay(type: 'plane', rank: ranks.last, size: n);
        }
      }
    }
    // 飞机带单（k 组连续三张 + k 张任意单牌，单牌不得占用机身点数）
    if (n % 4 == 0) {
      final k = n ~/ 4;
      if (k >= 2) {
        for (final lo in trios) {
          final hi = lo + k - 1;
          if (hi <= 14 && windowOk(lo, k)) {
            return DdzPlay(type: 'plane1', rank: hi, size: n);
          }
        }
      }
    }
    // 飞机带对（k 组连续三张 + k 个对子）
    if (n % 5 == 0) {
      final k = n ~/ 5;
      if (k >= 2) {
        for (final lo in trios) {
          final hi = lo + k - 1;
          if (hi <= 14 && windowOk(lo, k)) {
            final wings = ranks.where((r) => r < lo || r > hi).toList();
            if (wings.length == k && wings.every((r) => counts[r] == 2)) {
              return DdzPlay(type: 'plane2', rank: hi, size: n);
            }
          }
        }
      }
    }
    // 四带二
    if (n == 6) {
      for (final r in ranks) {
        if (counts[r] == 4) {
          return DdzPlay(type: 'four2', rank: r, size: 6);
        }
      }
    }
    // 四带两对
    if (n == 8) {
      for (final r in ranks) {
        if (counts[r] != 4) continue;
        final others = ranks.where((x) => x != r).toList();
        if (others.length == 2 && others.every((x) => counts[x] == 2)) {
          return DdzPlay(type: 'four22', rank: r, size: 8);
        }
      }
    }
    return null;
  }

  /// a 能否压过 b（b 为 null = 新一轮领出）。
  static bool beats(DdzPlay a, DdzPlay? b) {
    if (b == null) return true;
    if (a.type == 'rocket') return true;
    if (b.type == 'rocket') return false;
    if (a.type == 'bomb' && b.type != 'bomb') return true;
    if (b.type == 'bomb' && a.type != 'bomb') return false;
    if (a.type != b.type) return false;
    if (a.size != b.size) return false;
    return a.rank > b.rank;
  }

  /// 从手牌里挑一手能压过 [last] 的牌（简化提示：优先同牌型最小可压，
  /// 否则用最小炸弹 / 王炸）。找不到返回 null。
  static List<int>? suggest(List<int> hand, DdzPlay? last) {
    if (hand.isEmpty) return null;
    final sorted = hand.toList()..sort(DdzCardIds.compareDesc);

    // 同点数分组（按 rankValue 从大到小）
    final groups = <int, List<int>>{};
    for (final id in sorted) {
      groups.putIfAbsent(DdzCardIds.rankValue(id), () => []).add(id);
    }

    List<int>? fromType(String type, int size) {
      // 简化提示只覆盖单张/对子/三张/炸弹/王炸，其余让玩家自行选择。
      switch (type) {
        case 'single':
          for (final v in groups.keys.toList()..sort((a, b) => a - b)) {
            final g = groups[v]!;
            if (v > (last?.rank ?? 0)) return [g.first];
          }
          return null;
        case 'pair':
          for (final v in groups.keys.toList()..sort((a, b) => a - b)) {
            final g = groups[v]!;
            if (g.length >= 2 && v > (last?.rank ?? 0)) {
              return g.take(2).toList();
            }
          }
          return null;
        case 'trio':
          for (final v in groups.keys.toList()..sort((a, b) => a - b)) {
            final g = groups[v]!;
            if (g.length >= 3 && v > (last?.rank ?? 0)) {
              return g.take(3).toList();
            }
          }
          return null;
        default:
          return null;
      }
    }

    if (last == null) {
      final v = groups.keys.toList()..sort((a, b) => b - a);
      return [groups[v.last]!.first];
    }
    final same = fromType(last.type, last.size);
    if (same != null) return same;
    if (last.type != 'bomb' && last.type != 'rocket') {
      for (final v in groups.keys.toList()..sort((a, b) => a - b)) {
        final g = groups[v]!;
        if (g.length == 4) return g;
      }
    }
    if (groups.containsKey(16) && groups.containsKey(17)) {
      return [groups[16]!.first, groups[17]!.first];
    }
    return null;
  }
}