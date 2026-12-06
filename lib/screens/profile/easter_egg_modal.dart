// 彩蛋弹窗 —— 设置页页头 fr 品牌 lockup 连点 5 次唤起。
//
// 面板本体已抽到全局 Q 弹 modal 组件（core/ui/global/modal/main.dart）：
// 居中弹窗从屏幕中心 easeOutBack 放大弹出，品牌头 / 标题 / 豆点分隔 /
// 菜单行错峰入场，菜单行按下缩放松手回弹。本文件只负责彩蛋域内容与路由。
//
// 旧版是 ProfilePage 底部的 AlertDialog：样式与 fr 品牌脱节。这里统一成
// 同一种居中弹窗，并作为设置页彩蛋手势的唯一落点。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/state/theme_provider.dart';
import '../../core/ui/brand/fr_brand_lockup.dart';
import '../../core/ui/brand/fr_wordmark.dart';
import '../../core/ui/brand/pea_pod_art.dart';
import '../../core/ui/brand/pea_pod_palette.dart';
import '../../core/ui/global/modal/main.dart';
import '../../design_tokens/spacing.dart';
import 'character_profile_page.dart';

/// 彩蛋居中弹窗的定位 key（widget 测试 / 探针用）。
const Key kEasterEggModalKey = Key('easter-egg-modal');

/// 「人物小谱」菜单行的定位 key。
const Key kEasterEggProfileItemKey = Key('easter-egg-profile-item');

/// 打开彩蛋弹窗（FR 品牌风格 Q 弹居中 modal）。
Future<void> showEasterEggModal(BuildContext context) {
  return showSpringModal<void>(
    context: context,
    builder: (_) => const EasterEggModal(),
  );
}

class EasterEggModal extends ConsumerStatefulWidget {
  const EasterEggModal({super.key});

  @override
  ConsumerState<EasterEggModal> createState() => _EasterEggModalState();
}

class _EasterEggModalState extends ConsumerState<EasterEggModal> {
  /// 第四颗豆的动画入口：点弹窗里的豆荚 / 字标时同步跳出。
  final GlobalKey<FrWordmarkState> _beanKey = GlobalKey();

  void _openCharacterProfile() {
    HapticFeedback.selectionClick();
    // 先捕获 Navigator，再关弹窗；pop 后 modal 的 context 已出栈。
    final navigator = Navigator.of(context);
    navigator.pop();
    navigator.push(
      MaterialPageRoute(builder: (_) => const CharacterProfilePage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeNotifierProvider);
    final palette = PeaPodPalette.of(themeMode);
    final cs = Theme.of(context).colorScheme;

    return SpringModalPanel(
      key: kEasterEggModalKey,
      header: Center(
        child: FrBrandLockup(
          palette: palette,
          contentSize: 24,
          wordmarkSize: 23,
          wordmarkGap: 9,
          wordmarkKey: _beanKey,
          onPlay: () => _beanKey.currentState?.play(),
        ),
      ),
      title: '彩蛋菜单',
      subtitle: 'fr 藏在这里的一点小东西',
      divider: _BeanTrail(colors: palette.dots),
      items: [
        SpringModalItem(
          key: kEasterEggProfileItemKey,
          leading: IgnorePointer(
            child: SizedBox.square(
              dimension: 44,
              child: PeaPodArt(palette: palette, size: 44),
            ),
          ),
          title: '人物小谱',
          badge: const _EggBadge(),
          subtitle: '豆子的角色档案与故事章节',
          onTap: _openCharacterProfile,
        ),
      ],
      footer: Text(
        '连点设置页头 fr 图标 5 次，随时召回',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
      ),
    );
  }
}

/// 「彩蛋」小标：透明底 + 主题色描边（边框强调）。
class _EggBadge extends StatelessWidget {
  const _EggBadge();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: cs.primary.withValues(alpha: 0.6)),
      ),
      child: Text(
        '彩蛋',
        style: TextStyle(
          fontSize: 10,
          height: 1.3,
          fontWeight: FontWeight.w700,
          color: cs.primary,
        ),
      ),
    );
  }
}

/// 三颗豆的装饰分隔：颜色取豆荚调色板，入场时依次 Q 弹跳出。
class _BeanTrail extends StatefulWidget {
  const _BeanTrail({required this.colors});

  final List<Color> colors;

  @override
  State<_BeanTrail> createState() => _BeanTrailState();
}

class _BeanTrailState extends State<_BeanTrail>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 720),
  );

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _scaleFor(int index) {
    final start = 0.12 + index * 0.10;
    final end = start + 0.42;
    final raw = ((_controller.value - start) / (end - start)).clamp(0.0, 1.0);
    return Curves.easeOutBack.transform(raw);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < widget.colors.length; i++) ...[
              Transform.scale(
                scale: _scaleFor(i),
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: widget.colors[i],
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              if (i != widget.colors.length - 1)
                const SizedBox(width: AppSpacing.xs),
            ],
          ],
        );
      },
    );
  }
}
