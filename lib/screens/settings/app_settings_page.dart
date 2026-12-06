// 应用设置：钉选快捷区（OS 通知栏快捷开关式编排）。
//
// 主页面只显示当前已钉的入口格子：点按打开、长按拖动排序，拖起时底部浮现
// 垃圾桶，拖入直接删除（拖拽手感对齐 ⋯ 溢出面板的 q 弹配置，见
// const_settings）。网格与垃圾桶交互见 pinned_grid.dart。
// 全量清单（tag 分组 + 搜索 + 点选钉/拔）收进右上「管理」拉起的圆角弹窗，
// 见 pin_editor_sheet.dart。通用项（主题 / 底栏容量）保留为底部一组卡片。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nav/nav_catalog.dart';
import '../../core/nav/nav_pins_notifier.dart';
import '../../core/theme/state/theme_provider.dart';
import '../../core/ui/brand/fr_brand_lockup.dart';
import '../../core/ui/brand/fr_wordmark.dart';
import '../../core/ui/brand/pea_pod_palette.dart';
import '../../core/ui/global/nav/main.dart';
import '../containers/theme_container.dart';
import '../profile/easter_egg_menu_sheet.dart';
import 'const_settings.dart';
import 'pin_editor_sheet.dart';
import 'pinned_grid.dart';

class AppSettingsPage extends ConsumerStatefulWidget {
  const AppSettingsPage({super.key});

  @override
  ConsumerState<AppSettingsPage> createState() => _AppSettingsPageState();
}

class _AppSettingsPageState extends ConsumerState<AppSettingsPage> {
  /// 有钉选格子正在被拖动（仅用于显隐屏幕底部垃圾桶 FAB）。
  bool _dragging = false;

  /// 「第四颗豆」句点的联动入口：豆荚 onPlay 时经它调 play()。
  /// 挂在页面 State 上，主题切换重建 _Header 也不会丢句点的动画状态。
  final GlobalKey<FrWordmarkState> _brandBeanKey = GlobalKey();

  // ---------- 页头品牌 lockup 连点彩蛋 ----------
  int _brandTapCount = 0;
  DateTime? _lastBrandTap;

  /// 连点页头 fr 图标 5 次唤起彩蛋菜单；相邻两点超过 2 秒重新计数。
  void _onBrandTap() {
    final now = DateTime.now();
    if (_lastBrandTap == null ||
        now.difference(_lastBrandTap!) > kSettingsEasterEggTapWindow) {
      _brandTapCount = 1;
    } else {
      _brandTapCount++;
    }
    _lastBrandTap = now;

    if (_brandTapCount >= kSettingsEasterEggTapCount) {
      _brandTapCount = 0;
      _lastBrandTap = null;
      HapticFeedback.mediumImpact();
      showEasterEggMenuSheet(context);
    }
  }
  // ---------- /页头品牌 lockup 连点彩蛋 ----------

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pins = ref.watch(navPinsProvider);
    final themeMode = ref.watch(themeNotifierProvider);
    final entries = pins.pinIds
        .map(navEntryById)
        .whereType<NavEntry>()
        .toList();

    // 底部垃圾桶用页面级 Stack 浮层（不能走 Scaffold FAB 槽——
    // QuickNavBottomBar 是 MainScreen 层浮层，会盖在 FAB 之上）。
    // 位置：底栏 reserve 之上、右下角；横向宽扁投放条（几何见
    // const_settings），命中区比旧 48px 圆钮大数倍，拖到角落松手即删。
    return Stack(
      children: [
        Scaffold(
          // 页底 highest，卡面 surface —— 靠明度分层，不用投影。
          backgroundColor: cs.surfaceContainerHighest,
          // 底栏浮层：勿 SafeArea(bottom)，否则留白露出 Scaffold 色条。
          body: SafeArea(
            bottom: false,
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                16 + QuickNavBottomBar.bodyBottomReserve(context),
              ),
              children: [
                _Header(
                  onManage: () => showPinEditorSheet(context),
                  onBrandTap: _onBrandTap,
                  themeMode: themeMode,
                  beanKey: _brandBeanKey,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 12),
                  child: Text(
                    '点按打开 · 长按拖动排序 · 拖到右下垃圾桶删除',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ),
                PinnedGrid(
                  entries: entries,
                  onDraggingChanged: (v) {
                    if (_dragging == v) return;
                    setState(() => _dragging = v);
                  },
                ),
                _GeneralCard(
                  themeLabel: AppTheme.getThemeDisplayName(themeMode),
                  capacity: pins.capacity,
                  onCapacity: (c) =>
                      ref.read(navPinsProvider.notifier).setCapacity(c),
                ),
              ],
            ),
          ),
        ),
        if (_dragging)
          Positioned(
            right: 16,
            bottom: QuickNavBottomBar.bodyBottomReserve(context) + 12,
            child: _TrashFab(
              onAccept: (id) {
                HapticFeedback.heavyImpact();
                ref.read(navPinsProvider.notifier).removePin(id);
              },
            ),
          ),
      ],
    );
  }
}

/// 拖动中出现的删除投放条：横向宽扁矩形（图标 + 文案），比旧 48px 圆钮
/// 命中区大数倍，拖到右下角即可松手删除；候选悬停时染错色 + 微放大。
class _TrashFab extends StatelessWidget {
  const _TrashFab({required this.onAccept});

  final ValueChanged<String> onAccept;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 投放条是页面级 Stack 浮层（在 Scaffold 之外），没有 Material 兜底的
    // DefaultTextStyle → 文案会落到 Flutter 的 fallback 样式（monospace +
    // 下划线），中文渲染成豆腐块。包一层透明 Material 拿回主题字体。
    return Material(
      type: MaterialType.transparency,
      child: DragTarget<String>(
        onAcceptWithDetails: (details) => onAccept(details.data),
        builder: (context, candidate, rejected) {
          final hovering = candidate.isNotEmpty;
          final fg = hovering ? cs.onErrorContainer : cs.onSurfaceVariant;
          return AnimatedContainer(
            key: kSettingsTrashBarKey,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            width: kSettingsTrashBarWidth,
            height: kSettingsTrashBarHeight,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: hovering ? cs.errorContainer : cs.surface,
              borderRadius: BorderRadius.circular(kSettingsTrashBarRadius),
              border: Border.all(
                color: hovering ? cs.error : cs.outlineVariant,
                width: hovering ? 1.5 : 1,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black26,
                  blurRadius: 12,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: AnimatedScale(
              scale: hovering ? kSettingsTrashBarHoverScale : 1.0,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.delete_outline_rounded,
                    size: kSettingsTrashBarIconSize,
                    color: fg,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '拖到这里删除',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: kSettingsTrashBarLabelSize,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.onManage,
    required this.onBrandTap,
    required this.themeMode,
    required this.beanKey,
  });

  final VoidCallback onManage;
  final VoidCallback onBrandTap;
  final AppThemeMode themeMode;
  final GlobalKey<FrWordmarkState> beanKey;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final palette = PeaPodPalette.of(themeMode);
    return Row(
      children: [
        // 品牌 lockup 取代「设置」二字：豆荚做标志、「fr」做字标、豆色句点收尾。
        // 默认静止；点豆荚播一轮 Q 弹，句点经 onPlay 同步跳出回落。
        // 语义仍标为「设置」—— 页面不写字，屏幕阅读器与自动化测试对页面的
        // 认知不应跟着丢掉。Listener 统计品牌区连点，不抢豆荚自己的点按手势。
        Semantics(
          label: '设置',
          button: true,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => onBrandTap(),
            child: FrBrandLockup(
              palette: palette,
              contentSize: kSettingsBrandContentSize,
              wordmarkSize: kSettingsWordmarkSize,
              wordmarkGap: kSettingsWordmarkGap,
              artKey: kSettingsBrandArtKey,
              wordmarkKey: beanKey,
              onPlay: () => beanKey.currentState?.play(),
            ),
          ),
        ),
        const Spacer(),
        FilledButton.tonal(
          style: FilledButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            backgroundColor: cs.surface,
            foregroundColor: cs.onSurface,
          ),
          onPressed: onManage,
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.tune, size: 16),
              SizedBox(width: 6),
              Text('管理', style: TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ],
    );
  }
}

/// 通用项（非钉选目录内的系统设置）。
class _GeneralCard extends StatelessWidget {
  const _GeneralCard({
    required this.themeLabel,
    required this.capacity,
    required this.onCapacity,
  });

  final String themeLabel;
  final int capacity;
  final ValueChanged<int> onCapacity;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Material(
        color: cs.surface,
        elevation: 0,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          // 必须 stretch：默认 center 会按最宽子项（4 段 SegmentedButton）
          // 把双行的底栏容量区块整体居中——标题与选择器无故右移、选择器
          // 贴不满行宽（fr #41 golden 实测偏移 37.8px）。
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: const Text('主题'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    themeLabel,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
              onTap: () {
                Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => const ThemePage()));
              },
            ),
            // 底栏容量不用 ListTile：4 段 SegmentedButton 的固有宽度会
            // 把 title 挤成一字一行竖排（trailing 吃掉行宽，标题只剩 ~80px）。
            // 改 Material 3 设置项的双行布局——标题独占一行，选择器整行铺满。
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('底栏容量（含 ⋯）'),
                  const SizedBox(height: 10),
                  SegmentedButton<int>(
                    style: ButtonStyle(
                      foregroundColor: WidgetStateProperty.resolveWith((
                        states,
                      ) {
                        if (states.contains(WidgetState.selected)) {
                          return cs.onPrimary;
                        }
                        return cs.onSurfaceVariant;
                      }),
                      backgroundColor: WidgetStateProperty.resolveWith((
                        states,
                      ) {
                        if (states.contains(WidgetState.selected)) {
                          return cs.primary;
                        }
                        return cs.surfaceContainerHighest;
                      }),
                    ),
                    // 档位与校验同源（NavPinsNotifier.kCapacityChoices，3–6）
                    segments: [
                      for (final c in NavPinsNotifier.kCapacityChoices)
                        ButtonSegment(value: c, label: Text('$c')),
                    ],
                    selected: {capacity},
                    onSelectionChanged: (s) => onCapacity(s.first),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
