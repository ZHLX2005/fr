// lib/lab/demos/draw_guess_lua_demo.dart
//
// 你画我猜（联机）— Relay-v3 Lua 状态机版。
//
// 流程：
//   输入昵称 + 房间号 → tryJoinOrCreate（先 join；404 则用此号建房）
//   → lobby 全员 ACK（≥2 人）→ ready → 房主 START → playing
//   → 画手作图（stroke 批量上报）/ 其他人猜词 → 计分 → 轮换 → 3 轮后 ended
//
// 入口：GameLobbyPage（lib/core/game_kit/lobby）—— 单表单 smartMatch。

import 'package:flutter/material.dart';
import '../lab_container.dart';
import '../room_session.dart';
import 'package:xiaodouzi_fr/core/theme/board/board_theme.dart';
import 'draw_guess_lua/draw_guess_engine.dart' show RoomHandle;
import 'draw_guess_lua/draw_guess_widgets.dart' show OnlineDrawGuessPage;
import '../../core/ui/game/entry/main.dart';
import '../../core/draw_guess/lobby/draw_guess_lobby_spec.dart';
import '../../core/game_kit/lobby/game_lobby_spec.dart' show LobbyStartedCtx;

// ══════════════════════════════════════════════════════════════
// Demo 注册
// ══════════════════════════════════════════════════════════════

/// slug 单一来源（注册 getter 与 RoomSession 托管共用，审计规则 §4）。
const kDrawGuessLuaSlug = 'draw-guess-lua';

class DrawGuessLuaDemo extends DemoPage {
  DrawGuessLuaDemo();

  @override
  String get title => '你画我猜（联机）';

  @override
  String get slug => kDrawGuessLuaSlug;

  @override
  String get iconAsset => '59-draw-guess';

  @override
  String get description =>
      '多人联网你画我猜 · 画手轮换 · UI 级词保密 · Lua 服务端权威';

  @override
  bool get preferFullScreen => true;

  @override
  DemoType get type => DemoType.game;

  // 联机房间随 host 托管：pop 不断连，重进 reattach 回对局
  @override
  DemoScope get scope => DemoScope.session;

  @override
  Widget buildPage(BuildContext context) => const DrawGuessLuaPage();
}

void registerDrawGuessLuaDemo() => demoRegistry.register(DrawGuessLuaDemo());

// ══════════════════════════════════════════════════════════════
// 主页面
// ══════════════════════════════════════════════════════════════

class DrawGuessLuaPage extends StatefulWidget {
  const DrawGuessLuaPage({super.key});

  @override
  State<DrawGuessLuaPage> createState() => _DrawGuessLuaPageState();
}

class _DrawGuessLuaPageState extends State<DrawGuessLuaPage> {
  RoomHandle? _handle;

  /// 房间会话托管（session scope）：pop 只 detach，显式退出才 drop。
  final _session = RoomSession(kDrawGuessLuaSlug);

  @override
  void initState() {
    super.initState();
    // 重进 reattach：上次会话仍存活 → 直接回到对局，不闪回大厅表单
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
      return Scaffold(
        backgroundColor: bg,
        body: OnlineDrawGuessPage(handle: _handle!, onLeave: _disconnect),
      );
    }
    return GameLobbyPage(
      spec: kDrawGuessLobbySpec,
      slots: kDrawGuessLobbySlots,
      onStarted: _onStarted,
    );
  }
}
