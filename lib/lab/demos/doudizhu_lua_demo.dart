// lib/lab/demos/doudizhu_lua_demo.dart
// 斗地主（Doudizhu）v3 Lua 状态机版 — 互联网三人对局
//
// 流程：
//   昵称 + 房间号 → 进入牌局
//   → tryJoinOrCreate：先 join；不存在则用此号创建
//   → 满 3 人 → 房主开局 → 服务端洗牌 / 发 17×3 + 底牌 3
//   → 叫分（1/2/3 分，3 分立即定地主；三家不叫重新发牌）
//   → 地主拿底牌先出；两家连续不要 → 上一手出牌者重新领出
//   → 地主先出完 / 任一农民先出完 → 终局
//
// 入口：GameLobbyPage（lib/core/game_kit/lobby）—— 单表单 smartMatch。

import 'package:flutter/material.dart';

import '../lab_container.dart';
import '../room_session.dart';
import 'package:xiaodouzi_fr/core/theme/board/board_theme.dart';
import 'doudizhu_lua/ddz_engine.dart' show RoomHandle;
import 'doudizhu_lua/ddz_widgets.dart' show DdzOnlinePage;
import '../../core/ui/game/entry/main.dart';
import '../../core/game_kit/lobby/game_lobby_spec.dart' show LobbyStartedCtx;
import '../../core/doudizhu/lobby/doudizhu_lobby_spec.dart';

// ══════════════════════════════════════════════════════════════
// Demo 注册
// ══════════════════════════════════════════════════════════════

/// slug 单一来源（注册 getter 与 RoomSession 托管共用）。
const kDdzLuaSlug = 'doudizhu-lua';

class DdzLuaDemo extends DemoPage {
  DdzLuaDemo();
  @override
  String get title => '斗地主（联机）';
  @override
  String get slug => kDdzLuaSlug;
  @override
  String get iconAsset => '58-doudizhu';
  @override
  String get description => '标准三人斗地主 · Lua 服务端权威 + 叫分 + 牌型判定 + 卡牌皮肤';
  @override
  bool get preferFullScreen => true;
  // 归属游戏中心（联机 · 派对），不出现在 Lab 列表
  @override
  DemoType get type => DemoType.game;
  // 联机房间随 host 托管：pop 不断连，重进 reattach 回对局
  @override
  DemoScope get scope => DemoScope.session;
  @override
  Widget buildPage(BuildContext context) => const DdzLuaPage();
}

void registerDdzLuaDemo() => demoRegistry.register(DdzLuaDemo());

// ══════════════════════════════════════════════════════════════
// 主页面
// ══════════════════════════════════════════════════════════════

class DdzLuaPage extends StatefulWidget {
  const DdzLuaPage({super.key});
  @override
  State<DdzLuaPage> createState() => _DdzLuaPageState();
}

class _DdzLuaPageState extends State<DdzLuaPage> {
  RoomHandle? _handle;

  /// 房间会话托管（session scope）：pop 只 detach，显式退出才 drop。
  final _session = RoomSession(kDdzLuaSlug);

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
      // 进入房间后，外层不再重复 AppBar，由 DdzOnlinePage 内部 Scaffold 唯一提供返回按钮 + 标题
      return Scaffold(
        backgroundColor: bg,
        body: DdzOnlinePage(handle: _handle!, onLeave: _disconnect),
      );
    }
    return GameLobbyPage(
      spec: kDdzLobbySpec,
      slots: kDdzLobbySlots,
      onStarted: _onStarted,
    );
  }
}