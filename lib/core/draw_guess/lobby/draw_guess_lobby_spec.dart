// lib/core/draw_guess/lobby/draw_guess_lobby_spec.dart
//
// 你画我猜（联机）的 GameLobbySpec。
//
// smartMatch 单表单：昵称 + 房间号 → tryJoinOrCreate → 立即进入。
// 就绪门（全员 ACK ≥2 人）由 Lua 服务端把守，isHost 判定走 snapshot.host_id。

import 'package:flutter/material.dart';

import '../../game_kit/lobby/game_lobby_identity.dart';
import '../../game_kit/lobby/game_lobby_slots.dart';
import '../../game_kit/lobby/game_lobby_spec.dart';
import '../../../lab/demos/draw_guess_lua/draw_guess_constants.dart';
import '../../../lab/demos/draw_guess_lua/draw_guess_engine.dart'
    show kDrawGuessScript;

// kDrawGuessScript 经 assembleLuaScript 在 runtime 拼装（含共享 EMOJI/CHAT 段），
// 故 spec 为 final 非 const —— 与 kChessLobbySpec 同款口径。

final GameLobbySpec kDrawGuessLobbySpec = GameLobbySpec(
  gameId: 'draw-guess-lua',
  title: '你画我猜（联机）',
  heroIcon: Icons.brush_rounded,
  heroTagline: '输入房间号，和朋友开画',
  relayUrl: kDrawGuessRelayUrl,
  script: kDrawGuessScript,
  maxPlayers: kDrawGuessMaxPlayers,
  flow: LobbyFlowType.smartMatch,
  identityResolver: RelayDeviceIdResolver(),
  copy: LobbyCopy(
    primaryBtnText: '进入房间',
    secondaryBtnText: null,
    hintIcon: '🎨',
    hintPosition: HintPosition.bottom,
    hintText: '同一房间号进入即可开局；全员准备后房主开始',
    aliasFieldHint: '昵称',
    codeFieldHint: '4–6 位大写字母数字',
  ),
);

/// 你画我猜入口用默认 slots（无定制）。
const GameLobbySlots kDrawGuessLobbySlots = GameLobbySlots();
