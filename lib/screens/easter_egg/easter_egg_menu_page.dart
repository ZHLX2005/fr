// 彩蛋菜单页 —— 设置页页头 fr 品牌 lockup / 个人页底部小字，单击进入。
//
// #113 起不再走居中弹窗（showSpringModal / showGeneralDialog）：单击入口后经
// [EasterEggMenuRoute]（Q 弹整页过渡，沿用 SpringModalPanel 的动效语言）直接
// 进入本页。本页把原弹窗的内容整页化 —— 品牌 lockup / 标题「彩蛋菜单」/
// 副标题 / 豆点分隔 /「人物小谱」菜单行 / 召回脚注，点菜单行进人物小谱页。
//
// 对比原弹窗：去掉居中卡片框与右上角关闭钮，改为整页 + AppNavBar.compact
// 返回钮；品牌 lockup 播放句点动画、三颗豆分隔 Q 弹、菜单行错峰入场均保留。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nav/nav_route.dart';
import '../../core/theme/state/theme_provider.dart';
import '../../core/ui/brand/fr_brand_lockup.dart';
import '../../core/ui/brand/fr_wordmark.dart';
import '../../core/ui/brand/pea_pod_art.dart';
import '../../core/ui/brand/pea_pod_palette.dart';
import '../../core/ui/global/modal/main.dart';
import '../../core/ui/global/nav/main.dart';
import '../../design_tokens/spacing.dart';
import 'character_profile_page.dart';

/// 彩蛋菜单页的定位 key（widget 测试 / 探针用）。
const Key kEasterEggMenuPageKey = Key('easter-egg-menu-page');

/// 「人物小谱」菜单行的定位 key。
const Key kEasterEggProfileItemKey = Key('easter-egg-profile-item');

/// 单击进入彩蛋菜单页（Q 弹整页过渡，不再弹窗）。
void openEasterEggMenuPage(BuildContext context) {
  Navigator.of(context).push(
    EasterEggMenuRoute(reduceMotion: MediaQuery.disableAnimationsOf(context)),
  );
}

/// 进入菜单页的整页过渡：沿用 SpringModalPanel 的 Q 弹语言 —— 从屏幕中心
/// easeOutBack 放大（0.88→1.0，过冲 ~1%）带轻微上浮 + 淡入，底部原页轻压暗；
/// 退场 easeInCubic/easeIn 收敛。MediaQuery.disableAnimations 时直接落到终态。
class EasterEggMenuRoute extends PageRouteBuilder<void> {
  EasterEggMenuRoute({bool reduceMotion = false})
      : super(
          transitionDuration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 380),
          reverseTransitionDuration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 240),
          opaque: false,
          pageBuilder: (context, animation, secondaryAnimation) =>
              const EasterEggMenuPage(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (reduceMotion) return child;
            return AnimatedBuilder(
              animation: animation,
              child: child,
              builder: (context, child) {
                final t = animation.value;
                final reversing = animation.status == AnimationStatus.reverse;
                final spring = reversing
                    ? Curves.easeInCubic.transform(t)
                    : Curves.easeOutBack.transform(t);
                final fade = reversing
                    ? Curves.easeIn.transform(t)
                    : Curves.easeOut.transform(t);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    // 原页轻压暗，强化「从中心展开」的层次（呼应旧弹窗 barrier）。
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.30 * fade),
                      ),
                    ),
                    Opacity(
                      opacity: fade,
                      child: Transform.translate(
                        offset: Offset(0, 20 * (1 - spring)),
                        child: Transform.scale(
                          scale: 0.88 + 0.12 * spring,
                          child: child,
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
}

/// 彩蛋菜单页（原弹窗内容整页化）。
class EasterEggMenuPage extends ConsumerStatefulWidget {
  const EasterEggMenuPage({super.key});

  @override
  ConsumerState<EasterEggMenuPage> createState() => _EasterEggMenuPageState();
}

class _EasterEggMenuPageState extends ConsumerState<EasterEggMenuPage>
    with SingleTickerProviderStateMixin {
  /// 第四颗豆的动画入口：点页内豆荚 / 字标时同步跳出。
  final GlobalKey<FrWordmarkState> _beanKey = GlobalKey();

  /// 整页内容的错峰入场（与 SpringModalPanel._StaggeredEntry 同口径）。
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  );

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _enter.value = 1;
    } else {
      _enter.forward();
    }
  }

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
  }

  void _openCharacterProfile() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const CharacterProfilePage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeNotifierProvider);
    final palette = PeaPodPalette.of(themeMode);
    final cs = Theme.of(context).colorScheme;
    final headline = cs.onSurface;

    return Scaffold(
      key: kEasterEggMenuPageKey,
      backgroundColor: cs.surface,
      body: Stack(
        children: [
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.lg,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Stagger(
                        index: 0,
                        controller: _enter,
                        child: Center(
                          child: FrBrandLockup(
                            palette: palette,
                            contentSize: 24,
                            wordmarkSize: 23,
                            wordmarkGap: 9,
                            wordmarkKey: _beanKey,
                            onPlay: () => _beanKey.currentState?.play(),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      _Stagger(
                        index: 1,
                        controller: _enter,
                        child: Column(
                          children: [
                            Text(
                              '彩蛋菜单',
                              textAlign: TextAlign.center,
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: headline,
                                  ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              'fr 藏在这里的一点小东西',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      _Stagger(
                        index: 2,
                        controller: _enter,
                        child: _BeanTrail(colors: palette.dots),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      _Stagger(
                        index: 3,
                        controller: _enter,
                        child: SpringModalItem(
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
                      ),
                      const SizedBox(height: AppSpacing.md),
                      _Stagger(
                        index: 4,
                        controller: _enter,
                        child: Text(
                          '单击设置页头 fr 图标，随时召回',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AppNavBar.compact(
              onBack: context.navCanPop
                  ? () => Navigator.maybePop(context)
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// 与 SpringModalPanel._StaggeredEntry 同口径的错峰入场：55ms 一阶，
/// easeOutBack 缩放（0.96→1）+ 上浮 14px + 淡入。
class _Stagger extends StatelessWidget {
  const _Stagger({
    required this.index,
    required this.controller,
    required this.child,
  });

  final int index;
  final Animation<double> controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final start = (0.10 + index * 0.055).clamp(0.0, 0.55).toDouble();
    final end = (start + 0.34).clamp(0.0, 1.0).toDouble();
    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, child) {
        final raw = ((controller.value - start) / (end - start))
            .clamp(0.0, 1.0)
            .toDouble();
        final eased = Curves.easeOutBack.transform(raw);
        return Opacity(
          opacity: Curves.easeOut.transform(raw),
          child: Transform.translate(
            offset: Offset(0, 14 * (1 - eased)),
            child: Transform.scale(scale: 0.96 + 0.04 * eased, child: child),
          ),
        );
      },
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