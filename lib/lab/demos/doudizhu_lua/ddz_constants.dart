// lib/lab/demos/doudizhu_lua/ddz_constants.dart
//
// 斗地主（Doudizhu）Lua 版 — 常量 / 牌面模型 / 卡牌皮肤色板。
//
// 牌 id 编码（54 张）：
//   0..51  普通牌：suit = id ~/ 13（0 ♠ / 1 ♥ / 2 ♣ / 3 ♦）
//                  rankIndex = id % 13（0 → 3 … 12 → 2）
//   52     小王
//   53     大王
//
// 大小序：3 < 4 < … < K < A < 2 < 小王 < 大王（rankValue 3..17）。

import 'package:flutter/material.dart';

/// Relay-v3 服务地址（与其它 Lua 游戏共用同一实例）。
const String kDdzRelayUrl = 'http://47.110.80.47:8988';

/// 三人局。
const int kDdzMaxPlayers = 3;

/// 每人 17 张手牌 + 3 张底牌 = 54 张。
const int kDdzHandSize = 17;
const int kDdzBottomSize = 3;
const int kDdzDeckSize = 54;

/// 卡牌皮肤持久化 key。
const String kDdzSkinPrefsKey = 'doudizhu.card_skin';

/// 牌 id 工具（纯静态，Lua 侧 rank_of 的 Dart 镜像）。
class DdzCardIds {
  const DdzCardIds._();

  static const int smallJoker = 52;
  static const int bigJoker = 53;

  /// 花色：0 ♠ / 1 ♥ / 2 ♣ / 3 ♦；王返回 -1。
  static int suitOf(int id) => id >= 52 ? -1 : id ~/ 13;

  /// 点数索引：0 → 3 … 12 → 2；王返回 -1。
  static int rankIndex(int id) => id >= 52 ? -1 : id % 13;

  /// 比大小数值：3..15（2 = 15），小王 16，大王 17。
  static int rankValue(int id) {
    if (id == smallJoker) return 16;
    if (id == bigJoker) return 17;
    if (id < 0 || id > 51) return 0;
    return id % 13 + 3;
  }

  static const List<String> rankLabels = [
    '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A', '2',
  ];

  static const List<String> suitGlyphs = ['♠', '♥', '♣', '♦'];

  static bool isJoker(int id) => id >= 52;

  static String label(int id) {
    if (id == smallJoker) return '小王';
    if (id == bigJoker) return '大王';
    if (id < 0 || id > 53) return '?';
    return rankLabels[id % 13];
  }

  static String suitGlyph(int id) {
    if (id >= 52) return '★';
    return suitGlyphs[id ~/ 13];
  }

  /// 红桃 / 方块 / 大王为红色。
  static bool isRed(int id) {
    if (id == bigJoker) return true;
    if (id >= 52) return false;
    final s = id ~/ 13;
    return s == 1 || s == 3;
  }

  /// 手牌展示排序：大 → 小。
  static int compareDesc(int a, int b) => rankValue(b).compareTo(rankValue(a));
}

/// 卡牌皮肤色板 —— 与 docs/prototypes/doudizhu-cards.html 的 data-skin 三套对齐。
///
/// 卡面配色属于「皮肤预设」（同 GameMeta 的渐变常量），不是组件主题色；
/// 牌桌外的 AppBar / 面板仍走 BoardTheme。
class DdzCardStyle {
  final String id;
  final String name;
  final Color feltA;
  final Color feltB;
  final Color face;
  final Color ink;
  final Color red;
  final Color backA;
  final Color backB;
  final Color gold;

  /// 金色底上的文字色（徽章 / 主按钮）。
  final Color onGold;

  /// 错误提示色（牌型不成立 / 压不过）。
  final Color warn;

  final Color faceEdge;

  const DdzCardStyle({
    required this.id,
    required this.name,
    required this.feltA,
    required this.feltB,
    required this.face,
    required this.ink,
    required this.red,
    required this.backA,
    required this.backB,
    required this.gold,
    required this.onGold,
    required this.warn,
    required this.faceEdge,
  });

  /// 经典白（默认）—— 象牙卡面 + 墨黑字 + 蓝背。
  static const DdzCardStyle classic = DdzCardStyle(
    id: 'classic',
    name: '经典白',
    feltA: Color(0xFF2E6B4F),
    feltB: Color(0xFF173F2E),
    face: Color(0xFFFCFBF7),
    ink: Color(0xFF23262B),
    red: Color(0xFFC0322C),
    backA: Color(0xFF2E5E93),
    backB: Color(0xFF1B3A5C),
    gold: Color(0xFFD9B45B),
    onGold: Color(0xFF241C05),
    warn: Color(0xFFFFB4A8),
    faceEdge: Color(0x1A000000),
  );

  /// 墨夜 —— 深灰卡面 + 暖白字，低照度牌桌。
  static const DdzCardStyle inkNight = DdzCardStyle(
    id: 'ink',
    name: '墨夜',
    feltA: Color(0xFF20242B),
    feltB: Color(0xFF0C0E12),
    face: Color(0xFF262A31),
    ink: Color(0xFFEFEDE4),
    red: Color(0xFFE2685C),
    backA: Color(0xFF3B414C),
    backB: Color(0xFF1D2027),
    gold: Color(0xFFD8B65A),
    onGold: Color(0xFF241C05),
    warn: Color(0xFFF08A7C),
    faceEdge: Color(0x1AFFFFFF),
  );

  /// 豆青 —— 豆荚绿牌桌 + 米白卡面（呼应「大豆子」）。
  static const DdzCardStyle bean = DdzCardStyle(
    id: 'bean',
    name: '豆青',
    feltA: Color(0xFF2E5B44),
    feltB: Color(0xFF1B3B2C),
    face: Color(0xFFFDF9EE),
    ink: Color(0xFF2C3A2F),
    red: Color(0xFFB94A36),
    backA: Color(0xFF3A6B4F),
    backB: Color(0xFF20402F),
    gold: Color(0xFFC9A227),
    onGold: Color(0xFF241C05),
    warn: Color(0xFFFFB4A8),
    faceEdge: Color(0x242B3A2E),
  );

  static const List<DdzCardStyle> all = [classic, inkNight, bean];

  static DdzCardStyle byId(String? id) {
    for (final s in all) {
      if (s.id == id) return s;
    }
    return classic;
  }
}