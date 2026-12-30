// lib/lab/demos/draw_guess_lua/draw_guess_constants.dart
//
// 你画我猜（联机）—— 常量。与 draw_guess_script.dart 里的 Lua 常量保持镜像，
// 客户端用它做本地笔迹批量/封顶、倒计时与 UI 尺寸，避免把魔法值散落进 widgets。

/// relay 服务端地址（与其他 Lua 联机房间共享）。
const String kDrawGuessRelayUrl = 'http://47.110.80.47:8988';

/// device_id 前缀（区分游戏，防跨游戏窜台；实际身份判定仍走服务端 host_id）。
const String kDrawGuessDevicePrefix = 'dg-';

/// 最大玩家数（后端 transport 注入 `max_players`，Lua 在 on_join 校验满员）。
const int kDrawGuessMaxPlayers = 8;

/// 最小开局人数（≤ 此人数无法 START）。
const int kDrawGuessMinPlayers = 2;

// ── 与 Lua 常量镜像（服务端拍板的封顶值，客户端预裁剪保持一致） ──

/// 单次 DRAW action 上报的最大点数（服务端 `MAX_STROKE_POINTS` 镜像）。
/// 超出的点由客户端裁掉（服务端同样会裁）。
const int kDgMaxStrokePoints = 200;

/// #172 r1：单笔增量批次的时间窗（毫秒）——攒够时间窗或点数窗就上报一批，
/// 让对端在作画过程中就能看到笔迹增长，而不是等整笔画完。
const int kDgStrokeFlushIntervalMs = 90;

/// #172 r1：单笔增量批次的最小点数（低于它就不发，避免碎包）。
const int kDgStrokeMinChunkPoints = 8;

/// #172 r1：单笔增量批次的硬上限（与服务端单 action 400 个 double 对齐）。
const int kDgStrokeMaxChunkPoints = 200;

/// 待发送 stroke 队列最大长度（超出丢最旧，保实时、防 OOM）。
const int kDgMaxPendingStrokes = 8;

/// 单回合秒数（Lua `ROUND_SECONDS` 镜像）。#142 r4：60 → 90（作画时间太短）。
const int kDgRoundSeconds = 90;

/// 回合结束（揭晓）停留秒数（Lua `TURN_END_SECONDS` 镜像）。#142 r4：5 → 8。
const int kDgTurnEndSeconds = 8;

/// 总回合数（Lua `TOTAL_ROUNDS` 镜像）。
const int kDgTotalRounds = 3;

/// 笔迹颜色（笔刷调色板，客户端与 Lua 约定一致的整数颜色）。
const List<int> kDgPalette = [
  0xFF000000, // 黑
  0xFFE53935, // 红
  0xFFFB8C00, // 橙
  0xFFFDD835, // 黄
  0xFF43A047, // 绿
  0xFF1E88E5, // 蓝
  0xFF8E24AA, // 紫
  0xFFF06292, // 粉
];

/// 默认笔刷颜色（进板第一笔用黑）。
const int kDgDefaultColor = 0xFF000000;

/// 默认笔刷宽度。
const double kDgDefaultWidth = 4.0;

/// 笔宽范围（与 Lua `width` 校验一致）。
const double kDgMinWidth = 1.0;
const double kDgMaxWidth = 24.0;

// ── UI 尺寸 ──

/// 顶部信息条（画手/题面/倒计时）固定高度。
const double kDgHeaderHeight = 44.0;

/// 回合计时条固定高度（#172 r1：固定高度让「画板下沿」可计算）。
const double kDgCountdownHeight = 24.0;

/// 状态行固定高度（#172 r1）。
const double kDgStatusHeight = 22.0;

/// 状态行与画板之间的固定间隙（#172 r1）。
const double kDgBoardGap = 6.0;

/// 画手工具行（调色板 + 清空/撤销）固定高度（#172 r1）。
const double kDgToolsHeight = 40.0;

/// 对话入口条高度（#172 r1：画板正下方留给 💬 入口的空带）。
const double kDgChatBarHeight = 64.0;

/// 底部操作区（笔刷 + 猜词输入 + 动作）最小高度。
const double kDgFooterHeight = 92.0;

// ── Rive 倒计时条素材 ──

/// #142 r4：回合倒计时进度条 .riv（独立画板，与小豆子无关）。
/// 数据契约：VM number `progress` 0..100（100 = 满条）。
/// q 弹：收尾 cubic(过冲 1.35) 落位 + progress ≤ 20 切 Urgent 弹性抖动。
const String kDgCountdownRivAsset =
    'assets/rive/draw_guess/countdown-bar.riv';