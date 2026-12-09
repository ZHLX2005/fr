// lib/core/game_audio/card_play_sound.dart
//
// 出牌音效 —— 卡牌游戏（斗地主等）共用单例。
//
// 资产：assets/audio/cardPlay.wav —— 由 tool/synth_card_play_wav.py 确定性合成
// （纸张拍击：起音 click + 高通噪声 + 下扫低频，0.16s 单声道）。assets/audio/
// 目录已在 pubspec 注册，新增文件不需要改 pubspec。
// 依赖：just_audio（已在 pubspec）。
// 全局开关：static `_enabled`，默认 true；未来全局设置直接
// `CardPlaySound.setEnabled(settings.soundOn)`。
//
// 设计：小池（4 个 AudioPlayer）+ 轮转游标 —— 出牌是低频事件（每手一次），
// 但「自己出牌 → 快照回执」与「别人出牌」可能同帧到达，池化避免 seek 抢断
// 吞掉后一次；单次加载失败则换下一个 player 重试，全部失败静默吞掉，
// 音频问题绝不影响对局主流程（沿用 PieceSound / DealingCardsSound 的基线）。

import 'package:just_audio/just_audio.dart';

class CardPlaySound {
  CardPlaySound._();

  /// 池大小（出牌是低频事件，4 足够覆盖同帧并发）。
  static const int poolSize = 4;

  /// 资源路径（合成音，见文件头注释）。
  static const String assetPath = 'assets/audio/cardPlay.wav';

  /// 池内 player。
  final List<AudioPlayer> _pool =
      List<AudioPlayer>.generate(poolSize, (_) => AudioPlayer());

  /// 轮转游标：每次播放从游标处开始找可用 player，避免总抢同一个。
  int _cursor = 0;

  static bool _enabled = true;

  /// 当前是否启用。
  static bool get enabled => _enabled;

  /// 设置静态开关（默认 true）。
  static void setEnabled(bool v) => _enabled = v;

  /// 出牌音效 fire-and-forget 播放。全部 catch 吞错。
  static Future<void> play() async {
    if (!_enabled) return;
    final self = instance;
    for (var i = 0; i < poolSize; i++) {
      final idx = (self._cursor + i) % poolSize;
      final p = self._pool[idx];
      try {
        await p.setAsset(assetPath);
        await p.seek(Duration.zero);
        await p.play();
        self._cursor = (idx + 1) % poolSize;
        return;
      } catch (_) {
        // 这个 player 加载/播放失败，换下一个。
        continue;
      }
    }
    // 池里全部失败——吞掉，不影响对局。
  }

  /// 预加载（可选）：进牌桌时调用，消除首次出牌的加载延迟。
  /// 只预热游标处的 player，其余 player 首次播放时兜底加载。
  static Future<void> preload() async {
    try {
      await instance._pool[instance._cursor].setAsset(assetPath);
    } catch (_) {
      // 预加载失败不影响对局：首次 play() 会兜底加载。
    }
  }

  /// 全局单例。
  static final CardPlaySound instance = CardPlaySound._();
}
