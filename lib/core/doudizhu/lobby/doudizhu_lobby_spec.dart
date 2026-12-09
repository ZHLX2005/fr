// lib/core/doudizhu/lobby/doudizhu_lobby_spec.dart
//
// 斗地主 Lua 联机的 GameLobbySpec —— 固定三人局。
//
// smartMatch 单表单：昵称 + 房间号 → tryJoinOrCreate → 立即进入；
// 满 3 人后房主开局，缺人时房主按钮禁用。

import 'package:flutter/material.dart';

import '../../game_kit/lobby/game_lobby_identity.dart';
import '../../game_kit/lobby/game_lobby_slots.dart';
import '../../game_kit/lobby/game_lobby_spec.dart';
import '../../../lab/demos/doudizhu_lua/ddz_constants.dart';
import '../../../lab/demos/doudizhu_lua/ddz_engine.dart' show kDdzScript;

const GameLobbySpec kDdzLobbySpec = GameLobbySpec(
  gameId: 'doudizhu-lua',
  title: '斗地主（联机）',
  heroIcon: Icons.casino_outlined,
  heroTagline: '输入房间号，三人成局',
  relayUrl: kDdzRelayUrl,
  script: kDdzScript,
  maxPlayers: kDdzMaxPlayers,
  flow: LobbyFlowType.smartMatch,
  identityResolver: RelayDeviceIdResolver(),
  copy: LobbyCopy(
    primaryBtnText: '进入牌局',
    secondaryBtnText: null,
    hintIcon: '🂡',
    hintPosition: HintPosition.bottom,
    hintText: '3 人一局，输入同一房间号即加入；满 3 人后房主开局',
    aliasFieldHint: '昵称',
    codeFieldHint: '4–6 位大写字母数字',
  ),
);

/// 斗地主入口用默认 slots（无定制）。
const GameLobbySlots kDdzLobbySlots = GameLobbySlots();