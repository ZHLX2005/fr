// 左右滑外壳原型：把 lib/screens/ai 的手感搬进浏览器里调。
//
// 这个页面只负责「假数据 + 调参」，交互内核在
// lib/core/ui/global/swipe_shell/；后续 AI 外壳改造时直接消费同一个容器。

import 'package:flutter/material.dart';

import '../../../../core/ui/global/empty_state/main.dart';
import '../../../../core/ui/global/nav/main.dart';
import '../../../../core/ui/global/sheet/main.dart';
import '../../../../core/ui/global/swipe_shell/main.dart';
import '../../../../design_tokens/radius.dart';
import '../../../../design_tokens/spacing.dart';
import 'fake_columns.dart';
import 'tuning_panel.dart';

class SwipeShellPrototypePage extends StatefulWidget {
  const SwipeShellPrototypePage({super.key});

  @override
  State<SwipeShellPrototypePage> createState() =>
      _SwipeShellPrototypePageState();
}

class _SwipeShellPrototypePageState extends State<SwipeShellPrototypePage> {
  /// 沙箱起点对齐豆包的宽度分配：主卡始终先保底 56（只露菜单钮一竖条），
  /// 侧栏先长到 420（正常显示宽度），再宽才扩展主卡。
  static const SwipeRevealStyle _initialStyle = SwipeRevealStyle(
    maxSideWidth: 420,
    mainPeekWidth: 56,
  );

  final SwipeRevealShellController _shell = SwipeRevealShellController();

  SwipeRevealStyle _style = _initialStyle;

  // 交互保持原设计：左侧列表在下层、视觉次级；右侧主卡在上层、是主面板。
  // 主卡右移只是把下层列表露出来，不改成侧栏覆盖。
  int _activeIndex = 0;

  /// 各栏目页只构建一次，IndexedStack 保滚动位置与内部状态。
  late final List<Widget> _columnViews = [
    for (final column in kFakeColumns) _FakeColumnView(column: column),
  ];

  @override
  void dispose() {
    _shell.dispose();
    super.dispose();
  }

  void _selectColumn(int index) {
    if (_activeIndex != index) {
      setState(() => _activeIndex = index);
    }
    _shell.close();
  }

  Future<void> _openTuning() {
    return showBaseSheet<void>(
      context: context,
      builder: (_) => SwipeShellTuningPanel(
        style: _style,
        resetStyle: _initialStyle,
        controller: _shell,
        onStyleChanged: (style) {
          if (mounted) setState(() => _style = style);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: SwipeRevealShell(
        controller: _shell,
        style: _style,
        sideBuilder: (context, controller) => _FakeSidebar(
          activeIndex: _activeIndex,
          onSelect: _selectColumn,
          onOpenTuning: _openTuning,
          onClose: _shell.close,
        ),
        mainBuilder: (context, controller) => KeyedSubtree(
          key: const Key('swipe-main'),
          child: _FakeMain(
            controller: controller,
            activeIndex: _activeIndex,
            pages: _columnViews,
            onOpenTuning: _openTuning,
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// 下层侧栏
// ============================================================================

class _FakeSidebar extends StatelessWidget {
  const _FakeSidebar({
    required this.activeIndex,
    required this.onSelect,
    required this.onOpenTuning,
    required this.onClose,
  });

  final int activeIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onOpenTuning;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SidebarHeader(onClose: onClose),
            const _FakeSearchRow(),
            const _SectionLabel('栏目'),
            Expanded(
              child: ListView.builder(
                padding: EdgeInsets.zero,
                itemCount: kFakeColumns.length,
                itemBuilder: (context, index) => _SidebarRow(
                  column: kFakeColumns[index],
                  active: index == activeIndex,
                  onTap: () => onSelect(index),
                ),
              ),
            ),
            Divider(
              height: 1,
              indent: AppSpacing.md,
              endIndent: AppSpacing.md,
              color: scheme.outlineVariant.withValues(alpha: 0.6),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.xs,
                AppSpacing.md,
                AppSpacing.sm,
              ),
              child: Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: onOpenTuning,
                      icon: const Icon(Icons.tune_rounded, size: 18),
                      label: const Text('调参面板'),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '右滑展开 · 左滑收起',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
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

class _SidebarHeader extends StatelessWidget {
  const _SidebarHeader({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final wordStyle = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.6,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: scheme.primary,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          // 侧栏在窄视口 / 低占比参数下会变窄：字标可省略，badge 不被挤掉。
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'swipe'),
                  TextSpan(
                    text: 'shell',
                    style: TextStyle(color: scheme.primary),
                  ),
                ],
              ),
              style: wordStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: 2,
            ),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
            child: Text(
              'sandbox',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          IconButton(
            tooltip: '收起侧栏',
            icon: const Icon(Icons.close_rounded, size: 18),
            visualDensity: VisualDensity.compact,
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _FakeSearchRow extends StatelessWidget {
  const _FakeSearchRow();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(AppRadius.xl),
        ),
        child: Row(
          children: [
            Icon(
              Icons.search_rounded,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: AppSpacing.xs),
            Text(
              '搜索栏目（fake）',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.xxs,
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _SidebarRow extends StatelessWidget {
  const _SidebarRow({
    required this.column,
    required this.active,
    required this.onTap,
  });

  final FakeColumn column;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final toneColor = fakeToneColor(scheme, column.tone);
    final radius = BorderRadius.circular(AppRadius.lg);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs,
      ),
      child: Material(
        color: active ? scheme.surfaceContainerHighest : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: toneColor.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(column.icon, size: 17, color: toneColor),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        column.title,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        column.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (active)
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// 上层主卡
// ============================================================================

class _FakeMain extends StatelessWidget {
  const _FakeMain({
    required this.controller,
    required this.activeIndex,
    required this.pages,
    required this.onOpenTuning,
  });

  final SwipeRevealShellController controller;
  final int activeIndex;
  final List<Widget> pages;
  final VoidCallback onOpenTuning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final column = kFakeColumns[activeIndex];
    return Column(
      children: [
        AppNavBar.floating(
          leading: IconButton(
            icon: const Icon(Icons.menu_rounded),
            tooltip: '展开 / 收起栏目',
            onPressed: controller.toggle,
          ),
          title: Text(
            column.title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          centerTitleSlot: true,
          floatingActions: [
            IconButton(
              icon: const Icon(Icons.tune_rounded),
              tooltip: '调参',
              onPressed: onOpenTuning,
            ),
          ],
        ),
        Divider(
          height: 1,
          color: scheme.outlineVariant.withValues(alpha: 0.6),
        ),
        Expanded(
          child: IndexedStack(
            index: activeIndex,
            children: pages,
          ),
        ),
      ],
    );
  }
}

class _FakeColumnView extends StatelessWidget {
  const _FakeColumnView({required this.column});

  final FakeColumn column;

  @override
  Widget build(BuildContext context) {
    return switch (column.kind) {
      FakeColumnKind.chat => _ChatColumn(column: column),
      FakeColumnKind.chips => _ChipsColumn(column: column),
      FakeColumnKind.dismissible => _DismissibleColumn(column: column),
      FakeColumnKind.empty => _EmptyColumn(column: column),
      FakeColumnKind.guide => const _GuideColumn(),
    };
  }
}

class _ChatColumn extends StatelessWidget {
  const _ChatColumn({required this.column});

  final FakeColumn column;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.sm,
            ),
            itemCount: column.messages.length,
            itemBuilder: (context, index) =>
                _MessageBubble(message: column.messages[index]),
          ),
        ),
        const _FakeComposer(),
      ],
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message});

  final FakeMessage message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mine = message.mine;
    final maxWidth = MediaQuery.sizeOf(context).width * 0.68;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Text(
            '${message.author} · ${message.time}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 3),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: mine ? scheme.primary : scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(AppRadius.xl),
                  topRight: const Radius.circular(AppRadius.xl),
                  bottomLeft: Radius.circular(mine ? AppRadius.xl : AppRadius.xs),
                  bottomRight:
                      Radius.circular(mine ? AppRadius.xs : AppRadius.xl),
                ),
              ),
              child: Text(
                message.text,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: mine ? scheme.onPrimary : scheme.onSurface,
                  height: 1.45,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FakeComposer extends StatefulWidget {
  const _FakeComposer();

  @override
  State<_FakeComposer> createState() => _FakeComposerState();
}

class _FakeComposerState extends State<_FakeComposer> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _fakeSend() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    _controller.clear();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('沙箱：未接入发送，输入框只用来验证布局与手势')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.xs,
          AppSpacing.md,
          AppSpacing.sm,
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _fakeSend(),
                decoration: InputDecoration(
                  hintText: '沙箱输入框（不会发送）',
                  isDense: true,
                  filled: true,
                  fillColor: scheme.surfaceContainerHighest,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.sm,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.xl),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            IconButton.filled(
              onPressed: _fakeSend,
              tooltip: '假发送',
              icon: const Icon(Icons.arrow_upward_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChipsColumn extends StatefulWidget {
  const _ChipsColumn({required this.column});

  final FakeColumn column;

  @override
  State<_ChipsColumn> createState() => _ChipsColumnState();
}

class _ChipsColumnState extends State<_ChipsColumn> {
  static const List<String> _filters = ['全部', '交互', '视觉', '性能', '假数据'];

  int _selected = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 52,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.xs,
              AppSpacing.md,
              AppSpacing.xs,
            ),
            itemCount: _filters.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.xs),
            itemBuilder: (context, index) => ChoiceChip(
              label: Text(_filters[index]),
              selected: index == _selected,
              onSelected: (_) => setState(() => _selected = index),
            ),
          ),
        ),
        Divider(
          height: 1,
          color: scheme.outlineVariant.withValues(alpha: 0.6),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.md,
            ),
            itemCount: widget.column.messages.length,
            itemBuilder: (context, index) {
              final message = widget.column.messages[index];
              return Container(
                margin: const EdgeInsets.only(bottom: AppSpacing.xs),
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.lightbulb_outline_rounded,
                          size: 16,
                          color: scheme.secondary,
                        ),
                        const SizedBox(width: AppSpacing.xxs),
                        Expanded(
                          child: Text(
                            message.author,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          message.time,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      message.text,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DismissibleColumn extends StatelessWidget {
  const _DismissibleColumn({required this.column});

  final FakeColumn column;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.md,
      ),
      itemCount: column.messages.length,
      itemBuilder: (context, index) {
        final message = column.messages[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          child: Dismissible(
            key: ValueKey('${column.id}-$index'),
            direction: DismissDirection.endToStart,
            confirmDismiss: (_) async {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('假删除：原型不真的删，用来测方向闸门')),
              );
              return false;
            },
            background: Container(
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: AppSpacing.lg),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
              child: Icon(
                Icons.delete_outline_rounded,
                color: scheme.onErrorContainer,
              ),
            ),
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.notifications_none_rounded,
                    color: scheme.tertiary,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          message.author,
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          message.text,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    message.time,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _EmptyColumn extends StatelessWidget {
  const _EmptyColumn({required this.column});

  final FakeColumn column;

  @override
  Widget build(BuildContext context) {
    return BaseEmptyState(
      icon: column.icon,
      title: column.title,
      message: '这里是空状态在卡片内的排布；侧栏收起 / 展开都不应该挤压它。',
    );
  }
}

class _GuideColumn extends StatelessWidget {
  const _GuideColumn();

  static const List<String> _checks = [
    '主卡右滑拉出侧栏，展开态左滑收起；拖动 1:1 跟手。',
    '只认横向占优：竖向列表照常滚动，斜滑不接管。',
    '横向胶囊条（灵感栏目）优先于外壳，内层识别器先 resolve。',
    '左滑删除行（收件箱）在收起态不被外壳抢走。',
    '拖动期间主内容冻结，甩完列表立刻横拖不会继续滑行。',
    '松手按甩动速度（默认 500dp/s）或位置过半归位。',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.xl,
      ),
      children: [
        Text(
          '这个原型验证什么',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        for (final check in _checks)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.check_circle_outline_rounded,
                  size: 16,
                  color: scheme.primary,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    check,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: AppSpacing.md),
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '交互内核在哪',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'lib/core/ui/global/swipe_shell/ —— 这是跨域基础设施件。'
                'AI 外壳下一步会消费它，业务（侧栏内容 / 回退栈 / 选页）仍留在 '
                'lib/screens/ai/ai_container.dart，不跟着下沉。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}