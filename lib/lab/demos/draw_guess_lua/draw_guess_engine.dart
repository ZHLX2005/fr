// lib/lab/demos/draw_guess_lua/draw_guess_engine.dart
//
// 你画我猜（联机）—— 网络动作封装 + Snapshot 便捷读取 + 笔迹模型。
//
// 服务端权威字段（客户端只读，禁止自查）：host_id / drawer_id / scores /
// word / mask / turn_phase / round_no / total_rounds / winner / order。
// 客户端只做两件「自我事实」：自己正在画的那一笔（乐观渲染）、自己的 deviceId。

import 'package:xiaodouzi_fr/core/net_engine/relay_v3/relay_v3_transport.dart';
import '../../../core/game_kit/snapshot/main.dart';

export 'draw_guess_script.dart' show kDrawGuessScript;
export 'draw_guess_constants.dart'
    show
        kDrawGuessRelayUrl,
        kDrawGuessMaxPlayers,
        kDrawGuessMinPlayers,
        kDgMaxStrokePoints,
        kDgBatchPoints,
        kDgMaxPendingStrokes,
        kDgRoundSeconds,
        kDgTurnEndSeconds,
        kDgTotalRounds,
        kDgPalette,
        kDgDefaultColor,
        kDgDefaultWidth,
        kDgMinWidth,
        kDgMaxWidth;
export 'package:xiaodouzi_fr/core/net_engine/relay_v3/relay_v3_transport.dart'
    show Snapshot, RoomHandle, RelayV3Transport;

// ══════════════════════════════════════════════════════════════
// 笔迹模型（归一化坐标 0..1，扁平点数组）
// ══════════════════════════════════════════════════════════════

/// 一条笔迹（服务端 `c.paths[]` 的一条）。
class DgStroke {
  final int color;
  final double width;
  final List<double> points; // [x0, y0, x1, y1, ...] 归一化 0..1

  const DgStroke({required this.color, required this.width, required this.points});

  Map<String, dynamic> toJson() => {
        'color': color,
        'width': width,
        'points': points,
      };

  factory DgStroke.fromJson(Map<String, dynamic> j) {
    final rawPoints = j['points'];
    final pts = <double>[];
    if (rawPoints is List) {
      for (final v in rawPoints) {
        if (v is num) pts.add(v.toDouble());
      }
    }
    return DgStroke(
      color: (j['color'] as num?)?.toInt() ?? 0xFF000000,
      width: (j['width'] as num?)?.toDouble() ?? 4.0,
      points: pts,
    );
  }

  /// 归一化一个点（相对画布尺寸，落到 0..1，四舍五入到 3 位小数，压缩体积）。
  static double _norm(double v) => ((v < 0 ? 0 : (v > 1 ? 1 : v)) * 1000).round() / 1000.0;

  /// 把一组像素坐标点（[x0,y0,x1,y1,...]）按画布尺寸归一化并压平成可上报的数组。
  static List<double> normalizePoints(
    List<double> pxPoints, {
    required double width,
    required double height,
  }) {
    if (width <= 0 || height <= 0) return const [];
    final out = <double>[];
    for (var i = 0; i + 1 < pxPoints.length; i += 2) {
      out.add(_norm(pxPoints[i] / width));
      out.add(_norm(pxPoints[i + 1] / height));
    }
    return out;
  }
}

/// 从 `c.paths[]`（服务端权威画板）解析全部笔迹。
List<DgStroke> dgStrokesFromSnapshot(Snapshot? s) {
  final raw = s?.context['paths'];
  if (raw is! List || raw.isEmpty) return const [];
  final out = <DgStroke>[];
  for (final item in raw) {
    if (item is! Map) continue;
    try {
      out.add(DgStroke.fromJson(Map<String, dynamic>.from(item)));
    } catch (_) {}
  }
  return out;
}

// ══════════════════════════════════════════════════════════════
// 猜词 feed 事件
// ══════════════════════════════════════════════════════════════

enum DgFeedKind { chat, close, correct, system }

class DgFeedEvent {
  final DgFeedKind kind;
  final String? from;
  final String? alias;
  final String? text;
  final int seq;

  const DgFeedEvent({
    required this.kind,
    required this.seq,
    this.from,
    this.alias,
    this.text,
  });

  factory DgFeedEvent.fromJson(Map<String, dynamic> j) {
    final kindRaw = (j['kind'] ?? 'chat').toString();
    final kind = switch (kindRaw) {
      'close' => DgFeedKind.close,
      'correct' => DgFeedKind.correct,
      'system' => DgFeedKind.system,
      _ => DgFeedKind.chat,
    };
    return DgFeedEvent(
      kind: kind,
      seq: (j['seq'] as num?)?.toInt() ?? 0,
      from: j['from']?.toString(),
      alias: j['alias']?.toString(),
      text: j['text']?.toString(),
    );
  }
}

List<DgFeedEvent> dgFeedFromSnapshot(Snapshot? s) {
  final raw = s?.context['guessFeed'];
  if (raw is! List || raw.isEmpty) return const [];
  final out = <DgFeedEvent>[];
  for (final item in raw) {
    if (item is! Map) continue;
    try {
      out.add(DgFeedEvent.fromJson(Map<String, dynamic>.from(item)));
    } catch (_) {}
  }
  return out;
}

// ══════════════════════════════════════════════════════════════
// 表情/快捷语（chess.com 式对话机制）
// ══════════════════════════════════════════════════════════════

/// 对局表情语料（id = 下标 + 1，与 Lua EMOTE 白名单 1..32 对应）。
/// 前半是 emoji，后半是快捷短语（画手/猜题者都可用，不含提示性词）。
const List<String> kDgEmotes = [
  '👍', '👏', '😂', '😮', '😢', '🔥', '❤️', '🎉',
  '画得真好', '快点画呀', '猜不到…', '就差一点', '厉害！', '再想想',
  '太简单了', '什么鬼…',
];

class DgEmoteEvent {
  final String? from;
  final String? alias;
  final int emote; // 1..kDgEmotes.length
  final int seq;

  const DgEmoteEvent({
    required this.seq,
    this.from,
    this.alias,
    required this.emote,
  });

  String get text =>
      (emote >= 1 && emote <= kDgEmotes.length) ? kDgEmotes[emote - 1] : '?';

  factory DgEmoteEvent.fromJson(Map<String, dynamic> j) => DgEmoteEvent(
        seq: (j['seq'] as num?)?.toInt() ?? 0,
        from: j['from']?.toString(),
        alias: j['alias']?.toString(),
        emote: (j['emote'] as num?)?.toInt() ?? 0,
      );
}

List<DgEmoteEvent> dgEmotesFromSnapshot(Snapshot? s) {
  final raw = s?.context['emoteFeed'];
  if (raw is! List || raw.isEmpty) return const [];
  final out = <DgEmoteEvent>[];
  for (final item in raw) {
    if (item is! Map) continue;
    try {
      out.add(DgEmoteEvent.fromJson(Map<String, dynamic>.from(item)));
    } catch (_) {}
  }
  return out;
}

// ══════════════════════════════════════════════════════════════
// 网络动作 + snapshot 读取
// ══════════════════════════════════════════════════════════════

class DgRoom {
  DgRoom(this.handle);
  final RoomHandle handle;

  String get deviceId => handle.transport.deviceId;

  Future<void> ack() => handle.applyAction(type: 'ACK', params: const {});
  Future<void> start() => handle.applyAction(type: 'START', params: const {});
  Future<void> clear() => handle.applyAction(type: 'CLEAR', params: const {});
  Future<void> undo() => handle.applyAction(type: 'UNDO', params: const {});

  Future<void> draw(DgStroke stroke) =>
      handle.applyAction(type: 'DRAW', params: stroke.toJson());

  Future<void> guess(String text) =>
      handle.applyAction(type: 'GUESS', params: {'text': text});

  /// 表情/快捷语（chess.com 式气泡；id 为客户端白名单语料下标，1..N）。
  Future<void> emote(int emoteId) =>
      handle.applyAction(type: 'EMOTE', params: {'emote': emoteId});

  /// 带显式时间戳的猜词（探针/测试绕过 1s 节流用；线上 UI 走 [guess]）。
  Future<void> guess2(String text, {required int ts}) =>
      handle.applyAction(type: 'GUESS', params: {'text': text, 'ts': ts});

  Future<void> roundTimeout() =>
      handle.applyAction(type: 'ROUND_TIMEOUT', params: const {});

  Future<void> nextTurn() =>
      handle.applyAction(type: 'NEXT_TURN', params: const {});

  Future<void> reset() => handle.applyAction(type: 'RESET', params: const {});

  // ── 服务端权威读取 ──

  static String? hostId(Snapshot? s) => GameSnapshot.hostId(s);
  static Map<String, String> players(Snapshot? s) => GameSnapshot.players(s);
  static Map<String, bool> readyMap(Snapshot? s) => GameSnapshot.readyMap(s);
  static Map<String, String> actionPermissions(Snapshot? s) =>
      GameSnapshot.actionPermissions(s);

  static String? drawerId(Snapshot? s) =>
      s?.context['drawer_id']?.toString();

  static String? word(Snapshot? s) => s?.context['word']?.toString();
  static String? mask(Snapshot? s) => s?.context['mask']?.toString();

  static String? turnPhase(Snapshot? s) =>
      s?.context['turn_phase']?.toString();

  static int? roundNo(Snapshot? s) {
    final raw = s?.context['round_no'];
    return raw is num ? raw.toInt() : null;
  }

  static int? totalRounds(Snapshot? s) {
    final raw = s?.context['total_rounds'];
    return raw is num ? raw.toInt() : null;
  }

  static int? deadline(Snapshot? s) {
    final raw = s?.context['deadline'];
    return raw is num ? raw.toInt() : null;
  }

  static int? turnEndDeadline(Snapshot? s) {
    final raw = s?.context['turn_end_deadline'];
    return raw is num ? raw.toInt() : null;
  }

  static String? winner(Snapshot? s) => GameSnapshot.winner(s);

  static Map<String, int> scores(Snapshot? s) {
    final raw = s?.context['scores'];
    if (raw is! Map) return const {};
    return raw.map((k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0));
  }

  static bool isHost(Snapshot? s, String myId) => hostId(s) == myId;

  static bool amDrawer(Snapshot? s, String myId) => drawerId(s) == myId;
}
