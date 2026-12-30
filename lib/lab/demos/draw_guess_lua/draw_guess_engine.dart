// lib/lab/demos/draw_guess_lua/draw_guess_engine.dart
//
// 你画我猜（联机）—— 网络动作封装 + Snapshot 便捷读取 + 笔迹模型。
//
// 服务端权威字段（客户端只读，禁止自查）：host_id / drawer_id / scores /
// word / mask / turn_phase / round_no / total_rounds / winner / order。
// 客户端只做两件「自我事实」：自己正在画的那一笔（乐观渲染）、自己的 deviceId。

import 'package:flutter/foundation.dart';
import 'package:xiaodouzi_fr/core/net_engine/relay_v3/relay_v3_transport.dart';
import '../../../core/game_kit/snapshot/main.dart';
import 'draw_guess_constants.dart';

export 'draw_guess_script.dart' show kDrawGuessScript;
export 'draw_guess_constants.dart'
    show
        kDrawGuessRelayUrl,
        kDrawGuessMaxPlayers,
        kDrawGuessMinPlayers,
        kDgMaxStrokePoints,
        kDgStrokeFlushIntervalMs,
        kDgStrokeMinChunkPoints,
        kDgStrokeMaxChunkPoints,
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

  /// #172 r1：笔画 id（同一笔的增量批次共用一个 id）。
  ///
  /// 服务端据此把同一笔的多个批次**追加进同一条 path**（对端作画过程中就能
  /// 看到笔迹增长），撤销时也只撤掉整笔而不是最后一批。
  /// 旧客户端 / 旧脚本不带该字段 → null → 服务端按「每批一条 path」旧语义处理。
  final int? strokeId;

  const DgStroke({
    required this.color,
    required this.width,
    required this.points,
    this.strokeId,
  });

  Map<String, dynamic> toJson() => {
        'color': color,
        'width': width,
        'points': points,
        if (strokeId != null) 'stroke_id': strokeId,
      };

  factory DgStroke.fromJson(Map<String, dynamic> j) {
    final rawPoints = j['points'];
    final pts = <double>[];
    if (rawPoints is List) {
      for (final v in rawPoints) {
        if (v is num) pts.add(v.toDouble());
      }
    }
    final rawId = j['stroke_id'];
    return DgStroke(
      color: (j['color'] as num?)?.toInt() ?? 0xFF000000,
      width: (j['width'] as num?)?.toDouble() ?? 4.0,
      points: pts,
      strokeId: rawId is num ? rawId.toInt() : null,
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

/// 画手「正在画」的这一笔（本地乐观渲染，**像素**坐标）。
///
/// #172 r1 为什么不是 `ValueNotifier<List<double>>`：
/// `ValueNotifier` 用 `==` 比较新旧值，而 `List` 的 `==` 是**同一性**比较。
/// 旧实现原地 `add` 再把同一个实例赋回去 → `old == new` 成立 → **不通知** →
/// 指针移动时画板层完全不重绘，笔迹看起来「不跟手 / 有延迟」。
/// 改用 `ChangeNotifier` + 显式 `notifyListeners()`：每次指针移动恰好一次
/// 重绘通知，且重绘范围仍被 `RepaintBoundary` 限制在画板层。
class DgLiveStroke extends ChangeNotifier {
  /// 像素坐标扁平点数组 [x0, y0, x1, y1, ...]（画板本地坐标系）。
  final List<double> pixels = <double>[];

  /// 当前笔刷颜色（乐观渲染用真实颜色，避免回包后「变色」闪一下）。
  int color = kDgDefaultColor;

  /// 当前笔刷宽度。
  double width = kDgDefaultWidth;

  /// #172 r1：这一笔的前缀里，已经被服务端确认的点数。
  ///
  /// 实时层只画「未确认段」（已确认前缀交给静态层的权威 path 画）→ 两层
  /// 不重叠，既不重影也不变粗。
  int confirmedPoints = 0;

  bool get isEmpty => pixels.isEmpty;

  /// 已落点数量（= pixels.length ~/ 2）。
  int get pointCount => pixels.length ~/ 2;

  /// 重绘通知计数（#172 r1 测量用：一次手势触发多少次画板重绘）。
  int repaintCount = 0;

  /// 开始一笔（丢弃上一笔的残留点）。
  void begin(double x, double y, {required int color, required double width}) {
    this.color = color;
    this.width = width;
    confirmedPoints = 0;
    pixels
      ..clear()
      ..add(x)
      ..add(y);
    _notify();
  }

  /// 追加一个点（每次都通知 → 画板层重绘）。
  void add(double x, double y) {
    pixels.add(x);
    pixels.add(y);
    _notify();
  }

  /// 清空（抬手取消 / 已上报完毕）。
  void clear() {
    if (pixels.isEmpty) return;
    pixels.clear();
    _notify();
  }

  void _notify() {
    repaintCount += 1;
    notifyListeners();
  }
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

  /// 文字对话（#153：与国际象棋同一套 CHAT action / BoardChatOverlay）。
  Future<void> chat(String text, {required String alias}) =>
      handle.applyAction(type: 'CHAT', params: {'text': text, 'alias': alias});

  /// 表情（#153：EMOJI action，emoji_id 来自 EmojiBundle.forGame('draw-guess-lua')）。
  Future<void> emoji(String emojiId) =>
      handle.applyAction(type: 'EMOJI', params: {'emoji_id': emojiId});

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
