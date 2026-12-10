import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai_chat/system_messages/system_events_controller.dart';
import '../../core/theme/state/theme_provider.dart';
import '../../core/ui/brand/fr_wordmark.dart';
import '../../core/ui/brand/pea_pod_palette.dart';
import '../../design_tokens/radius.dart';
import '../../design_tokens/spacing.dart';
import 'ai_container.dart';
import 'ai_recent_sessions.dart';

/// 「AI 助手」侧边栏 —— 内嵌在主页面左侧，主页面展开时压在其上。
///
/// 结构（对齐交互原型）：
/// - 头部：「fr·ai」品牌字标标题（语义仍「助手」）+ 搜索钮（就地过滤「最近」）
/// - 功能列表：[kAssistantEntries] 里 `inSidebarList` 的条目，点选 → 主页面
///   就地切换（由外壳执行）
/// - 「最近」：pi 真实会话（[AiRecentSessions]）
/// - 「回到主对话」浮钮
/// - 底部：系统消息（带未读数）+ 设置——都是正文主卡里的页，不另开路由
///
/// 原型里没有真实落点的元素（用户信息「。。/免费体验」、底部对勾图标）不做。
class AiAssistantSidebar extends ConsumerStatefulWidget {
  const AiAssistantSidebar({
    super.key,
    required this.activeId,
    required this.onSelectEntry,
    required this.onBackToMain,
    required this.onOpenSettings,
    required this.onOpenSystemMessages,
    required this.recentRefresh,
    required this.bottomReserve,
  });

  /// 当前选中的条目 id（高亮用）。
  final String activeId;

  final ValueChanged<AssistantEntry> onSelectEntry;
  final VoidCallback onBackToMain;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenSystemMessages;

  /// 透传给「最近」区块：外壳 push 返回后 bump 触发重拉。
  final ValueListenable<int> recentRefresh;

  /// 主壳浮动底栏的占位高度（侧边栏底部要避开它）。
  final double bottomReserve;

  @override
  ConsumerState<AiAssistantSidebar> createState() => _AiAssistantSidebarState();
}

class _AiAssistantSidebarState extends ConsumerState<AiAssistantSidebar> {
  final TextEditingController _searchController = TextEditingController();
  bool _searching = false;
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _query = '';
        _searchController.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: widget.bottomReserve),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(theme),
              if (_searching) _buildSearchField(theme),
              _buildFunctionList(theme),
              Divider(
                height: 1,
                indent: AppSpacing.lg,
                endIndent: AppSpacing.lg,
                color: scheme.outlineVariant.withValues(alpha: 0.6),
              ),
              Expanded(
                child: AiRecentSessions(
                  refresh: widget.recentRefresh,
                  query: _query,
                ),
              ),
              _buildBackToMain(theme),
              _buildFooter(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    // 品牌字标标题（第 8 轮）：「fr」+ 豆点 +「ai」——设置页页头同源的品牌
    // 语言，「ai」取豆色收尾成双色字标。语义仍标「助手」，屏幕阅读器与
    // 自动化对页面的认知不跟着视觉变（同设置页页头的做法）。
    final bean = PeaPodPalette.of(ref.watch(themeNotifierProvider)).dots.first;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              label: '助手',
              excludeSemantics: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  FrWordmark(beanColor: bean, fontSize: 28),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    'ai',
                    style: TextStyle(
                      fontFamily: 'Nunito',
                      fontSize: 28,
                      height: 1.0,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: bean,
                    ),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            icon: Icon(_searching ? Icons.close : Icons.search),
            tooltip: _searching ? '收起搜索' : '搜索最近对话',
            onPressed: _toggleSearch,
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField(ThemeData theme) {
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: TextField(
        controller: _searchController,
        autofocus: true,
        onChanged: (v) => setState(() => _query = v),
        decoration: InputDecoration(
          hintText: '搜索最近对话…',
          isDense: true,
          filled: true,
          fillColor: scheme.surfaceContainerHighest,
          prefixIcon: const Icon(Icons.search, size: 20),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            borderSide: BorderSide.none,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
        ),
      ),
    );
  }

  Widget _buildFunctionList(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in kAssistantEntries)
          if (entry.inSidebarList)
            _FunctionRow(
              entry: entry,
              active: entry.id == widget.activeId,
              onTap: () => widget.onSelectEntry(entry),
            ),
      ],
    );
  }

  Widget _buildBackToMain(ThemeData theme) {
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Center(
        child: Material(
          color: scheme.surface,
          elevation: 2,
          borderRadius: BorderRadius.circular(AppRadius.xxl),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.xxl),
            onTap: widget.onBackToMain,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xs,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.assistant, size: 18, color: scheme.primary),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    '回到主对话',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFooter() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.xs,
        AppSpacing.sm,
        AppSpacing.xs,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          _FooterIcon(
            icon: Icons.notifications_none,
            tooltip: '系统消息',
            onTap: widget.onOpenSystemMessages,
            badge: ListenableBuilder(
              listenable: SystemEventsController(),
              builder: (context, _) {
                final n = SystemEventsController().unreadCount;
                if (n == 0) return const SizedBox.shrink();
                return _UnreadBadge(count: n);
              },
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          _FooterIcon(
            icon: Icons.settings_outlined,
            tooltip: '设置',
            onTap: widget.onOpenSettings,
          ),
        ],
      ),
    );
  }
}

/// 功能列表行：圆形图标 + 名称；选中态用中性托盘色（不引入强调色浅底）。
class _FunctionRow extends StatelessWidget {
  const _FunctionRow({
    required this.entry,
    required this.active,
    required this.onTap,
  });

  final AssistantEntry entry;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = entry.color(context);
    final badge = entry.badgeBuilder?.call(context);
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
              vertical: AppSpacing.sm,
            ),
            child: Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(entry.icon, size: 16, color: color),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    entry.title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (badge != null) badge,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FooterIcon extends StatelessWidget {
  const _FooterIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        IconButton(
          icon: Icon(icon, color: scheme.onSurfaceVariant),
          tooltip: tooltip,
          onPressed: onTap,
        ),
        if (badge != null)
          Positioned(right: 4, top: 4, child: badge!),
      ],
    );
  }
}

class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.error,
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: TextStyle(
          color: scheme.onError,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
