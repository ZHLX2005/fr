import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:provider/provider.dart' as classic_provider;

import '../../api/goframe/ai/voice_chat_models.dart';
import '../../core/ai_chat/system_messages/system_events_controller.dart';
import '../../core/theme/state/theme_provider.dart';
import '../../core/ui/brand/fr_wordmark.dart';
import '../../core/ui/brand/pea_pod_palette.dart';
import '../../design_tokens/radius.dart';
import '../../design_tokens/spacing.dart';
import '../../services/ai_chat/agent_chat_provider.dart';
import 'ai_container.dart';

/// 「AI 助手」侧边栏 —— 内嵌在主页面左侧，主页面展开时压在其上。
///
/// 结构（参考豆包侧栏）：
/// - 头部：「fr·ai」品牌字标标题（语义仍「助手」）
/// - 功能列表：[kAssistantEntries] 里 `inSidebarList` 的条目，点选 → 主页面
///   就地切换（由外壳执行）
/// - 「最近对话」：服务端会话列表（游标分页），带当前会话高亮、快速切换与删除
/// - 「回到主对话」浮钮
/// - 底部：最左下角用户头像入口（直达用户登录页）+ 系统消息 + 设置
class AiAssistantSidebar extends ConsumerStatefulWidget {
  const AiAssistantSidebar({
    super.key,
    required this.activeId,
    required this.onSelectEntry,
    required this.onSelectSession,
    required this.onOpenLogin,
    required this.onBackToMain,
    required this.onOpenSettings,
    required this.onOpenSystemMessages,
    required this.bottomReserve,
  });

  /// 当前选中的条目 id（高亮用）。
  final String activeId;

  final ValueChanged<AssistantEntry> onSelectEntry;

  /// 选中某个历史会话（外壳切到语音助手并加载该会话消息）。
  final ValueChanged<int> onSelectSession;

  /// 打开用户登录页（侧栏左下角用户入口）。
  final VoidCallback onOpenLogin;

  final VoidCallback onBackToMain;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenSystemMessages;

  /// 主壳浮动底栏的占位高度（侧边栏底部要避开它）。
  final double bottomReserve;

  @override
  ConsumerState<AiAssistantSidebar> createState() => _AiAssistantSidebarState();
}

class _AiAssistantSidebarState extends ConsumerState<AiAssistantSidebar> {
  @override
  void initState() {
    super.initState();
    // 侧栏首次出现时拉一次会话列表（未登录 / 无端点时内部静默降级）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      classic_provider.Provider.of<AgentChatProvider>(context, listen: false)
          .refreshSessions();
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
              _buildFunctionList(theme),
              Divider(
                height: 1,
                indent: AppSpacing.lg,
                endIndent: AppSpacing.lg,
                color: scheme.outlineVariant.withValues(alpha: 0.6),
              ),
              // 会话列表吃掉中间剩余高度，下面的「回到主对话」与底栏压底。
              Expanded(child: _buildSessionSection(theme)),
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
        ],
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

  /// 「最近对话」区块：服务端会话列表（游标分页）。
  ///
  /// - 点击某行 → 切到语音助手并加载该会话消息
  /// - 行尾删除钮 → 删除该会话（当前会话会一并清空）
  /// - 列表尾部「加载更多」按 nextCursor 翻页（游标分页）
  Widget _buildSessionSection(ThemeData theme) {
    final scheme = theme.colorScheme;
    return classic_provider.Consumer<AgentChatProvider>(
      builder: (context, provider, _) {
        final sessions = provider.sessions;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.xxs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '最近对话',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (provider.sessionsLoading)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    IconButton(
                      icon: const Icon(Icons.refresh, size: 18),
                      tooltip: '刷新会话列表',
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      onPressed: () => provider.refreshSessions(),
                    ),
                ],
              ),
            ),
            Expanded(child: _buildSessionList(theme, provider, sessions)),
          ],
        );
      },
    );
  }

  Widget _buildSessionList(
    ThemeData theme,
    AgentChatProvider provider,
    List<VoiceChatSession> sessions,
  ) {
    final scheme = theme.colorScheme;
    if (sessions.isEmpty) {
      if (provider.sessionsLoading) {
        return const Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      }
      final err = provider.sessionsError;
      final looksUnauthorized = err != null &&
          (err.contains('401') || err.toLowerCase().contains('unauthorized'));
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              err == null
                  ? '暂无历史会话'
                  : looksUnauthorized
                      ? '登录后查看历史会话'
                      : '会话列表加载失败',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (err != null && !looksUnauthorized) ...[
              const SizedBox(height: 4),
              Text(
                err,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.error,
                ),
              ),
            ],
            if (looksUnauthorized) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: widget.onOpenLogin,
                icon: const Icon(Icons.login, size: 16),
                label: const Text('去登录'),
              ),
            ],
          ],
        ),
      );
    }

    final hasMore = provider.hasMoreSessions;
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      itemCount: sessions.length + (hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= sessions.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Center(
              child: provider.sessionsLoadingMore
                  ? const Padding(
                      padding: EdgeInsets.all(8),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : TextButton(
                      onPressed: () => provider.loadMoreSessions(),
                      child: const Text('加载更多'),
                    ),
            ),
          );
        }
        final s = sessions[index];
        final id = s.id;
        final title = s.title.trim();
        final active = provider.sessionId == '$id';
        final radius = BorderRadius.circular(AppRadius.lg);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
          child: Material(
            color: active ? scheme.surfaceContainerHighest : Colors.transparent,
            borderRadius: radius,
            child: InkWell(
              borderRadius: radius,
              onTap: () => widget.onSelectSession(id),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.sm,
                  AppSpacing.xs,
                  2,
                  AppSpacing.xs,
                ),
                child: Row(
                  children: [
                    Icon(
                      active
                          ? Icons.chat_bubble_rounded
                          : Icons.chat_bubble_outline,
                      size: 16,
                      color: active ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        title.isEmpty ? '未命名会话' : title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                          color: active
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, size: 16),
                      tooltip: '删除会话',
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints(minWidth: 30, minHeight: 30),
                      color: scheme.onSurfaceVariant,
                      onPressed: () => provider.deleteSession(id),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.xs,
        AppSpacing.sm,
        AppSpacing.xs,
      ),
      child: Row(
        children: [
          // 最左下角：用户头像入口 → 用户登录页（豆包底部用户位的落点）。
          Expanded(
            child: Tooltip(
              message: '用户登录',
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.lg),
                onTap: widget.onOpenLogin,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 14,
                        backgroundColor:
                            scheme.primary.withValues(alpha: 0.12),
                        child: Icon(
                          Icons.person_outline,
                          size: 16,
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(
                          '登录 / 账号',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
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
