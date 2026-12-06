// 彩蛋菜单 —— 设置页页头 fr 品牌 lockup 连点 5 次唤起。
//
// 视觉与设置页页头同源：豆荚 + 「fr」字标 + 第四颗豆（FrBrandLockup），
// 弹层骨架复用全局 BaseSheetScaffold（圆角浮卡 + 把手 + 遮罩）。菜单本身
// 只负责「有哪些彩蛋」；具体页面仍留在各自业务域（当前为人物小谱）。
//
// 旧版是 ProfilePage 底部的 AlertDialog：样式与 fr 品牌脱节。这里统一成
// 同一种入口，并作为设置页彩蛋手势的唯一落点。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/state/theme_provider.dart';
import '../../core/ui/brand/fr_brand_lockup.dart';
import '../../core/ui/brand/fr_wordmark.dart';
import '../../core/ui/brand/pea_pod_art.dart';
import '../../core/ui/brand/pea_pod_palette.dart';
import '../../core/ui/global/sheet/main.dart';
import '../../design_tokens/radius.dart';
import '../../design_tokens/spacing.dart';
import 'character_profile_page.dart';

/// 彩蛋菜单弹层的定位 key（widget 测试 / 探针用）。
const Key kEasterEggMenuSheetKey = Key('easter-egg-menu-sheet');

/// 「人物小谱」菜单行的定位 key。
const Key kEasterEggProfileTileKey = Key('easter-egg-profile-tile');

/// 打开彩蛋菜单（FR 品牌风格底部浮卡）。
Future<void> showEasterEggMenuSheet(BuildContext context) {
  return showBaseSheet<void>(
    context: context,
    builder: (_) => const EasterEggMenuSheet(),
  );
}

class EasterEggMenuSheet extends ConsumerStatefulWidget {
  const EasterEggMenuSheet({super.key});

  @override
  ConsumerState<EasterEggMenuSheet> createState() => _EasterEggMenuSheetState();
}

class _EasterEggMenuSheetState extends ConsumerState<EasterEggMenuSheet> {
  /// 第四颗豆的动画入口：点弹层里的豆荚 / 字标时同步跳出。
  final GlobalKey<FrWordmarkState> _beanKey = GlobalKey();

  void _openCharacterProfile() {
    HapticFeedback.selectionClick();
    // 先捕获 Navigator，再关弹层；pop 后 sheet 的 context 已出栈。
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
    final textTheme = Theme.of(context).textTheme;

    return BaseSheetScaffold(
      key: kEasterEggMenuSheetKey,
      shrinkToContent: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 品牌 lockup：与设置页页头同一套图形与墨迹补偿。
            Center(
              child: FrBrandLockup(
                palette: palette,
                contentSize: 24,
                wordmarkSize: 23,
                wordmarkGap: 9,
                wordmarkKey: _beanKey,
                onPlay: () => _beanKey.currentState?.play(),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              '彩蛋菜单',
              textAlign: TextAlign.center,
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              'fr 藏在这里的一点小东西',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.sm),
            _BeanTrail(colors: palette.dots),
            const SizedBox(height: AppSpacing.md),
            _EasterEggTile(palette: palette, onTap: _openCharacterProfile),
            const SizedBox(height: AppSpacing.md),
            Text(
              '连点设置页头 fr 图标 5 次，随时召回',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// 菜单行：「人物小谱」—— 豆子的角色档案与故事章节。
class _EasterEggTile extends StatelessWidget {
  const _EasterEggTile({required this.palette, required this.onTap});

  final PeaPodPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Material(
      // 底 = 父级弹层表面色（无内外色差），强调只由描边承担。
      color: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        side: BorderSide(color: cs.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: kEasterEggProfileTileKey,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.xs,
            AppSpacing.sm,
          ),
          child: Row(
            children: [
              // 豆荚只是菜单行的品牌标记；点按必须落到整行 InkWell 上，
              // 不能让 PeaPodArt 自带的点按手势吞掉导航。
              IgnorePointer(
                child: SizedBox.square(
                  dimension: 44,
                  child: PeaPodArt(palette: palette, size: 44),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '人物小谱',
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        const _EggBadge(),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '豆子的角色档案与故事章节',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
            ],
          ),
        ),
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

/// 三颗豆的装饰分隔：颜色直接取豆荚调色板，和品牌图形同源。
class _BeanTrail extends StatelessWidget {
  const _BeanTrail({required this.colors});

  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < colors.length; i++) ...[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: colors[i], shape: BoxShape.circle),
          ),
          if (i != colors.length - 1) const SizedBox(width: AppSpacing.xs),
        ],
      ],
    );
  }
}
