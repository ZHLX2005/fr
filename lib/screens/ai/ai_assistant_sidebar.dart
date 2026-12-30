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

/// 豆包侧栏 1:1 复刻的排版基准（dp）。
///
/// 来源：豆包侧栏截图 869×1920（≈@2.228，逻辑宽 390dp，侧栏 334dp）逐项实测：
/// - 标题「豆包」左缘 25dp、字号约 23~24dp；「最近」标签左缘 27dp、字号约 14dp
/// - 功能行：图标左缘 27dp、图标约 22dp、文字左缘 61dp、行节距 40dp、字号 16~17dp
/// - 会话行：无前置图标，文字左缘 26dp、行节距 40dp、字号 16~17dp
/// - 高亮底：左右各留 12dp、高约 40dp、圆角
/// - 底栏：图标 22dp、节距 44dp
///
/// 统一按「内容左缘 24dp、行高 40dp、条目字号 17dp / 行高 1.35」落版，
/// 这样图标、标题、会话文字在 334dp 宽的侧栏里落在同一套栅格上。
class AiSidebarMetrics {
  AiSidebarMetrics._();

  /// 标题 / 分区标签 / 会话文字 / 行内容共用的左缘。
  static const double contentInset = 24;

  /// 行高亮容器距侧栏左右边缘的外边距。
  static const double rowOuterInset = 12;

  /// 行高（豆包实测 89~93px / 2.228 ≈ 40dp）。
  static const double rowHeight = 40;

  /// 功能行图标尺寸与图文间距（24 + 24 + 12 = 60dp 文字左缘）。
  static const double iconSize = 22;
  static const double iconBoxSize = 24;
  static const double iconTextGap = 12;

  /// 条目文字：字号 / 行高 / 字距（豆包 36px/字 ÷ 2.228 ≈ 16.2dp 字宽 → 17sp）。
  static const double itemFontSize = 17;
  static const double itemLineHeight = 1.35;
  static const double itemLetterSpacing = 0;

  /// 分区标签「最近」字号。
  static const double sectionLabelFontSize = 14;

  /// 顶部品牌标题字号。
  static const double headerFontSize = 24;

  /// 底栏按钮尺寸与图标尺寸（豆包图标节距 44dp）。
  static const double iconButtonSize = 44;
  static const double footerIconSize = 22;
}

/// 「AI 助手」侧边栏 —— 内嵌在主页面左侧，主页面展开时压在其上。
///
/// 结构（1:1 参考豆包侧栏的缩进与字号比例）：
/// - 头部：「fr·ai」品牌字标标题（语义仍「助手」）
/// - 功能列表：[kAssistantEntries] 里 `inSidebarList` 的条目，点选 → 主页面
///   就地切换（由外壳执行）
/// - 「最近」：服务端会话列表（游标分页），带当前会话高亮、快速切换与删除
/// - 「回到主对话」浮钮
/// - 底部：快速跳转用户登录页的图标钮 + 系统消息 + 设置（不展示账号信息）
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

  /// 打开用户登录页（底栏快速图标钮，只做跳转，不展示账号）。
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
                indent: AppSpacing.sm,
                endIndent: AppSpacing.sm,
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
        AiSidebarMetrics.contentInset,
        12,
        AiSidebarMetrics.contentInset,
        10,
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
                  FrWordmark(
                    beanColor: bean,
                    fontSize: AiSidebarMetrics.headerFontSize,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    'ai',
                    style: TextStyle(
                      fontFamily: 'Nunito',
                      fontSize: AiSidebarMetrics.headerFontSize,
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
                AiSidebarMetrics.contentInset,
                18,
                AiSidebarMetrics.rowOuterInset,
                4,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '最近',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontSize: AiSidebarMetrics.sectionLabelFontSize,
                        letterSpacing: 0,
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w400,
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
          horizontal: AiSidebarMetrics.contentInset,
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
      padding: const EdgeInsets.symmetric(
        horizontal: AiSidebarMetrics.rowOuterInset,
      ),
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
        // 豆包会话行：无前置图标，文字直接落在 24dp 左缘，行高 40dp，
        // 17sp / 行高 1.35、常规字重、近黑正文色（不缩进到图标后面）。
        return SizedBox(
          height: AiSidebarMetrics.rowHeight,
          child: Material(
            color: active ? scheme.surfaceContainerHighest : Colors.transparent,
            borderRadius: radius,
            child: InkWell(
              borderRadius: radius,
              onTap: () => widget.onSelectSession(id),
              child: Padding(
                padding: const EdgeInsets.only(
                  left: AiSidebarMetrics.rowOuterInset,
                  right: 2,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title.isEmpty ? '未命名会话' : title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: AiSidebarMetrics.itemFontSize,
                          height: AiSidebarMetrics.itemLineHeight,
                          letterSpacing: AiSidebarMetrics.itemLetterSpacing,
                          fontWeight:
                              active ? FontWeight.w500 : FontWeight.w400,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, size: 16),
                      tooltip: '删除会话',
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints(minWidth: 28, minHeight: 28),
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        2,
        AppSpacing.sm,
        2,
      ),
      child: Row(
        children: [
          // 快速跳转用户登录页：只放一个图标钮，不展示账号 / 头像 / 文案。
          _FooterIcon(
            icon: Icons.person_outline,
            tooltip: '用户登录',
            onTap: widget.onOpenLogin,
          ),
          const Spacer(),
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
    final badge = entry.badgeBuilder?.call(context);
    final radius = BorderRadius.circular(AppRadius.lg);
    // 豆包功能行的排版：12dp 外边距 + 12dp 内边距 → 图标左缘 24dp；
    // 24dp 图标盒 + 12dp 间距 → 文字左缘 60dp；行高 40dp；17sp / 行高 1.35。
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AiSidebarMetrics.rowOuterInset,
      ),
      child: SizedBox(
        height: AiSidebarMetrics.rowHeight,
        child: Material(
          color: active ? scheme.surfaceContainerHighest : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AiSidebarMetrics.rowOuterInset,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: AiSidebarMetrics.iconBoxSize,
                    height: AiSidebarMetrics.iconBoxSize,
                    child: Icon(
                      entry.icon,
                      size: AiSidebarMetrics.iconSize,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(width: AiSidebarMetrics.iconTextGap),
                  Expanded(
                    child: Text(
                      entry.title,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: AiSidebarMetrics.itemFontSize,
                        height: AiSidebarMetrics.itemLineHeight,
                        letterSpacing: AiSidebarMetrics.itemLetterSpacing,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  if (badge != null) badge,
                ],
              ),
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
    return SizedBox(
      width: AiSidebarMetrics.iconButtonSize,
      height: AiSidebarMetrics.iconButtonSize,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          IconButton(
            icon: Icon(
              icon,
              color: scheme.onSurface,
              size: AiSidebarMetrics.footerIconSize,
            ),
            tooltip: tooltip,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(
              width: AiSidebarMetrics.iconButtonSize,
              height: AiSidebarMetrics.iconButtonSize,
            ),
            onPressed: onTap,
          ),
          if (badge != null)
            Positioned(right: 4, top: 4, child: badge!),
        ],
      ),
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
