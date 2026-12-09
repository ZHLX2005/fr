// lib/lab/demos/doudizhu_lua/ddz_engine.dart
//
// 斗地主 Lua 版 — 网络动作封装 + Snapshot 便捷读取。
//
// 服务端是唯一权威：所有合法性（轮次 / 牌型 / 压制关系 / 手里有没有这张牌）
// 都在 Lua 侧再判一次；本地 DdzRules 只用于即时禁用按钮。

import 'package:xiaodouzi_fr/core/net_engine/relay_v3/relay_v3_transport.dart';

import 'ddz_constants.dart';
import 'ddz_rules.dart';

export 'ddz_script.dart' show kDdzScript;
export 'ddz_constants.dart';
export 'ddz_rules.dart';
export 'package:xiaodouzi_fr/core/net_engine/relay_v3/relay_v3_transport.dart'
    show Snapshot, RoomHandle, RelayV3Transport;

/// 上一手出牌（c.last_play）。
class DdzLastPlay {
  final String deviceId;
  final String type;
  final int rank;
  final int size;
  final List<int> cards;

  const DdzLastPlay({
    required this.deviceId,
    required this.type,
    required this.rank,
    required this.size,
    required this.cards,
  });

  static DdzLastPlay? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final m = Map<String, dynamic>.from(raw);
    final list = <int>[];
    final rawCards = m['cards'];
    if (rawCards is List) {
      for (final c in rawCards) {
        if (c is num) list.add(c.toInt());
      }
    }
    return DdzLastPlay(
      deviceId: (m['did'] ?? '').toString(),
      type: (m['t'] ?? '').toString(),
      rank: (m['r'] is num) ? (m['r'] as num).toInt() : 0,
      size: (m['n'] is num) ? (m['n'] as num).toInt() : list.length,
      cards: list,
    );
  }

  DdzPlay get play => DdzPlay(type: type, rank: rank, size: size);
}

/// 斗地主房间 — 动作语义封装。
class DdzRoom {
  DdzRoom(this.handle);

  final RoomHandle handle;

  String get deviceId => handle.transport.deviceId;

  Snapshot? get snapshot => handle.latest;

  // ── 动作 ──

  Future<void> start() => handle.applyAction(type: 'START', params: const {});

  Future<void> bid(int score) =>
      handle.applyAction(type: 'BID', params: {'score': score});

  Future<void> play(List<int> cards) =>
      handle.applyAction(type: 'PLAY', params: {'cards': cards});

  Future<void> pass() => handle.applyAction(type: 'PASS', params: const {});

  Future<void> reset() => handle.applyAction(type: 'RESET', params: const {});

  // ── 读取 ──

  bool get isHost =>
      snapshot != null && snapshot!.context['host_id']?.toString() == deviceId;

  static String? hostId(Snapshot? s) => s?.context['host_id']?.toString();

  /// `ended → lobby` 是否是合法的「再来一局」推进（房主 RESET）。
  ///
  /// [RoomHandle.isStateRegression] 把任何 `ended → 非 ended` 都判定为服务端
  /// 快照回退（防快照端点重跑 `on_init` 的 bug），而斗地主的 RESET 恰恰是
  /// `ended → lobby` —— 不显式放行的话房间会永远卡在终局，且被忽略的快照
  /// 不会写回上一页状态，后续每一份 lobby 快照都会被继续拒绝。
  ///
  /// 判据是「我仍在座位上」：RESET 只清牌局字段、保留 seats；而 `on_init`
  /// 回退会把座位清成只剩一人 —— 那种仍按回退忽略并提示用户。
  static bool isRematch(Snapshot? prev, Snapshot next, String deviceId) {
    if (prev == null) return false;
    if (prev.state != 'ended' || next.state != 'lobby') return false;
    return seats(next).contains(deviceId);
  }

  static Map<String, String> players(Snapshot? s) {
    final out = <String, String>{};
    final raw = s?.context['players'];
    if (raw is Map) {
      raw.forEach((k, v) => out[k.toString()] = (v ?? '').toString());
    }
    return out;
  }

  static List<String> seats(Snapshot? s) {
    final raw = s?.context['seats'];
    if (raw is! List) return const [];
    return raw.map((e) => e.toString()).toList();
  }

  static List<int> handOf(Snapshot? s, String did) {
    final hands = s?.context['hands'];
    if (hands is! Map) return const [];
    final raw = hands[did];
    if (raw is! List) return const [];
    final out = <int>[];
    for (final c in raw) {
      if (c is num) out.add(c.toInt());
    }
    out.sort((a, b) => DdzCardIds.compareDesc(a, b));
    return out;
  }

  static int handCount(Snapshot? s, String did) => handOf(s, did).length;

  static List<int> bottom(Snapshot? s) {
    final raw = s?.context['bottom'];
    if (raw is! List) return const [];
    final out = <int>[];
    for (final c in raw) {
      if (c is num) out.add(c.toInt());
    }
    out.sort((a, b) => DdzCardIds.compareDesc(a, b));
    return out;
  }

  static String? landlord(Snapshot? s) =>
      s?.context['landlord']?.toString();

  static String? turn(Snapshot? s) => s?.context['turn']?.toString();

  static String? winner(Snapshot? s) => s?.context['winner']?.toString();

  static DdzLastPlay? lastPlay(Snapshot? s) =>
      DdzLastPlay.fromJson(s?.context['last_play']);

  static int bidIndex(Snapshot? s) {
    final v = s?.context['bid_index'];
    return v is num ? v.toInt() : 1;
  }

  static int highestBid(Snapshot? s) {
    final v = s?.context['highest_bid'];
    return v is num ? v.toInt() : 0;
  }

  static String? highestBidder(Snapshot? s) =>
      s?.context['highest_bidder']?.toString();

  static List<Map<String, dynamic>> bids(Snapshot? s) {
    final raw = s?.context['bids'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  /// 当前叫分者（bidding 阶段）。
  static String? bidder(Snapshot? s) {
    final ss = seats(s);
    if (ss.isEmpty) return null;
    final idx = bidIndex(s) - 1;
    if (idx < 0 || idx >= ss.length) return ss.first;
    return ss[idx];
  }

  /// 我是地主 / 农民（未定地主时返回 null）。
  static String? myRole(Snapshot? s, String did) {
    final lord = landlord(s);
    if (lord == null) return null;
    return lord == did ? 'landlord' : 'farmer';
  }
}
