// lib/lab/demos/coup_lua_demo.dart
// 政变（Coup）v3 Lua 状态机版 — 互联网多人对抗（2–6 人）
//
// 流程：
//   玩家输入昵称 + 房间码 → 点击"进入对局"
//   → tryJoinOrCreate：先 join；不存在则用此号创建
//   → 双方进入 → 房主点"开始游戏" → 服务端洗牌 + 发 2 张 + 给每人 2 金币
//   → 回合制：每回合选 7 个动作之一（INCOME/TAX/EXCHANGE/STEAL/ASSASSINATE/COUP/FOREIGN_AID）
//   → 其他玩家可质疑 / 通过 / 阻断（按 c.cur_phase 决定何时显示）
//   → 失去 2 张卡的玩家淘汰；最后存活者胜
//
// 入口：GameLobbyPage（lib/core/game_kit/lobby）—— 单表单 smartMatch。

import 'package:flutter/material.dart';
import '../lab_container.dart';
import '../room_session.dart';
import 'package:xiaodouzi_fr/core/theme/board/board_theme.dart';
import 'coup_lua/engine.dart' show RoomHandle;
import 'coup_lua/widgets.dart' show OnlineGamePage;
import '../../core/ui/game/entry/main.dart';
import '../../core/game_kit/lobby/game_lobby_spec.dart' show LobbyStartedCtx;
import '../../core/coup/lobby/coup_lobby_spec.dart';

// ══════════════════════════════════════════════════════════════
// Demo 注册
// ══════════════════════════════════════════════════════════════

/// slug 单一来源（注册 getter 与 RoomSession 托管共用，审计规则 §4）。
const kCoupLuaSlug = 'coup-lua';

class CoupLuaDemo extends DemoPage {
  CoupLuaDemo();
  @override
  String get title => '政变（联机）';
  @override
  String get slug => kCoupLuaSlug;
  @override
  String get iconAsset => '43-coup';
  @override
  String get description => 'Coup 互联网多人对抗 · Lua 服务端权威 + 角色卡 + 质疑/阻断';
  @override
  bool get preferFullScreen => true;
  // 归属游戏中心（联机 · 派对），不出现在 Lab 列表
  @override
  DemoType get type => DemoType.game;
  // 联机房间随 host 托管：pop 不断连，重进 reattach 回对局
  @override
  DemoScope get scope => DemoScope.session;
  @override
  Widget buildPage(BuildContext context) => const CoupLuaPage();
}

void registerCoupLuaDemo() => demoRegistry.register(CoupLuaDemo());

// ══════════════════════════════════════════════════════════════
// 主页面
// ══════════════════════════════════════════════════════════════

class CoupLuaPage extends StatefulWidget {
  const CoupLuaPage({super.key});
  @override
  State<CoupLuaPage> createState() => _CoupLuaPageState();
}

class _CoupLuaPageState extends State<CoupLuaPage> {
  RoomHandle? _handle;

  /// 房间会话托管（session scope）：pop 只 detach，显式退出才 drop。
  final _session = RoomSession(kCoupLuaSlug);

  @override
  void initState() {
    super.initState();
    // 重进 reattach：上次会话仍存活 → 直接回到房间视图，不闪回大厅表单
    _handle = _session.existing();
  }

  @override
  void dispose() {
    // 只 detach：连接由 host 继续持有（15 min 空闲回收兜底），pop 不断连
    _session.detach();
    super.dispose();
  }

  void _onStarted(RoomHandle h, LobbyStartedCtx ctx) {
    _session.attach(h);
    setState(() => _handle = h);
  }

  Future<void> _disconnect() async {
    final h = _handle;
    setState(() => _handle = null);
    if (h != null) await h.leave();
    await _session.drop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = BoardTheme.of(context);
    final bg = theme.boardSurface;
    if (_handle != null) {
      // 进入房间后，外层不再重复 AppBar，由 OnlineGamePage 内部 Scaffold 唯一提供返回按钮 + 标题
      return Scaffold(
        backgroundColor: bg,
        body: OnlineGamePage(handle: _handle!, onLeave: _disconnect),
      );
    }
    return GameLobbyPage(
      spec: kCoupLobbySpec,
      slots: kCoupLobbySlots,
      onStarted: _onStarted,
    );
  }
}
