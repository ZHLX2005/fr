import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/ai_chat/ai_chat_format/format_compatibility_page.dart';
import '../../core/ai_chat/ai_chat_settings_page.dart';
import '../../core/ai_chat/ai_chat_sports/agent_chat_page.dart';
import '../../core/ai_chat/pi/pi_chat_entry_page.dart';
import '../../core/ai_chat/receipt_ocr/receipt_ocr_page.dart';
import '../../core/ai_chat/system_messages/system_events_controller.dart';
import '../../core/ai_chat/system_messages/system_messages_page.dart';
import '../../core/ui/global/nav/main.dart';
import '../../design_tokens/radius.dart';
import 'ai_assistant_sidebar.dart';

/// AI 助手功能入口条目配置。
///
/// 一个条目 = 一份配置：纯数据 + 目标页面构造闭包，
/// 将「有哪些功能」与「怎么渲染」解耦。新增功能只需往
/// [kAssistantEntries] 追加一项。
class AssistantEntry {
  final IconData icon;
  final String title; // 主题
  final String subtitle; // 简介
  final Color Function(BuildContext) color; // 主题色（依赖 Theme）
  final Widget Function(BuildContext) builder; // 目标页面

  /// 可选徽章（如"未读消息数"小红点）。传 null 则不显示。
  /// 用 builder 是因为未读数通常是响应式数据（需要 ListenableBuilder）。
  final Widget Function(BuildContext)? badgeBuilder;

  const AssistantEntry({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.builder,
    this.badgeBuilder,
  });
}

/// 功能列表单一数据源。加第 N 个功能 = 在此追加一项。
///
/// 快捷导航目录 [buildNavCatalog] 复用此列表，使 AI 拆分与本页入口一致。
final List<AssistantEntry> kAssistantEntries = [
  AssistantEntry(
    icon: Icons.assistant,
    title: 'Agent',
    subtitle: '事件记录与分析',
    color: (context) => Theme.of(context).colorScheme.primary,
    builder: (context) => const AgentChatPage(title: 'Agent'),
  ),
  AssistantEntry(
    icon: Icons.format_align_left,
    title: 'Format',
    subtitle: '消息策略聚合（含登录/注册）',
    color: (context) => Theme.of(context).colorScheme.secondary,
    builder: (context) => const FormatCompatibilityPage(),
  ),
  AssistantEntry(
    icon: Icons.receipt_long,
    title: '小票',
    subtitle: 'OCR 识别 → 快速比价',
    color: (context) => Theme.of(context).colorScheme.tertiary,
    builder: (context) => const ReceiptOcrPage(),
  ),
  AssistantEntry(
    icon: Icons.smart_toy,
    title: '小助手',
    subtitle: '后台事件汇报（APK 下载 / 崩溃日志）',
    color: (context) => Theme.of(context).colorScheme.error,
    builder: (context) => const SystemMessagesPage(),
    // 未读系统消息数（响应式：监听 SystemEventsController）
    badgeBuilder: (context) => ListenableBuilder(
      listenable: SystemEventsController(),
      builder: (context, _) {
        final n = SystemEventsController().unreadCount;
        if (n == 0) return const SizedBox.shrink();
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.error,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            n > 99 ? '99+' : '$n',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      },
    ),
  ),
  AssistantEntry(
    icon: Icons.forum_outlined,
    title: 'pi',
    subtitle: 'nx-as 对话（流式）',
    color: (context) => Theme.of(context).colorScheme.primary,
    builder: (context) => const PiChatEntryPage(),
  ),
];

/// 「AI 助手」外壳：左侧内嵌侧边栏 + 右侧主页面（默认内嵌 Agent 对话）。
///
/// 交互（对齐原型）：
/// - 左上角菜单钮 / 向左滑动 → 展开侧边栏；主页面右移、左侧圆角 + 投影压在侧边栏上
/// - 侧边栏展开时点主页面 / 向右滑动 / 菜单钮 → 收起
/// - 侧边栏功能项 → 整页 push（子页保留自己的 AppBar 与返回）
/// - 侧边栏「最近」→ pi 真实会话；「设置」→ AI 聊天设置页
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  static const Duration _animDuration = Duration(milliseconds: 320);
  static const Curve _animCurve = Curves.easeOutCubic;

  /// 侧边栏展开阈值（拖动距离，dp）——与原型一致：左滑 >50 展开，右滑 >50 收起。
  static const double _swipeThreshold = 50;

  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: _animDuration,
  );

  /// 整页 push 返回后 bump 一次，让侧边栏「最近」重拉。
  final ValueNotifier<int> _recentRefresh = ValueNotifier<int>(0);

  bool _open = false;
  String _activeTitle = kAssistantEntries.first.title;
  double _dragDx = 0;

  @override
  void dispose() {
    _ctrl.dispose();
    _recentRefresh.dispose();
    super.dispose();
  }

  void _setOpen(bool open) {
    if (_open == open) return;
    setState(() => _open = open);
    if (open) {
      _ctrl.forward();
    } else {
      _ctrl.reverse();
    }
  }

  Future<void> _pushPage(Widget page) async {
    _setOpen(false);
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;
    _recentRefresh.value++;
  }

  void _openEntry(AssistantEntry entry) {
    setState(() => _activeTitle = entry.title);
    _pushPage(_safeEntryPage(entry));
  }

  /// 入口目标页构造/构建期异常不能表现为「点了没反应」或白屏：
  /// 包一层错误兜底，任何异常都渲染成可读错误页（可返回）。
  Widget _safeEntryPage(AssistantEntry entry) {
    return Builder(
      builder: (ctx) {
        try {
          return entry.builder(ctx);
        } catch (e) {
          return _EntryLoadErrorPage(title: entry.title, error: e);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 键盘弹起时主壳会隐藏浮动底栏，此时不预留占位。
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    final reserve =
        keyboardUp ? 0.0 : QuickNavBottomBar.bodyBottomReserve(context);

    return Scaffold(
      backgroundColor: scheme.surface,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => _dragDx = 0,
        onHorizontalDragUpdate: (details) =>
            _dragDx += details.primaryDelta ?? 0,
        onHorizontalDragEnd: (_) {
          if (!_open && _dragDx < -_swipeThreshold) {
            _setOpen(true);
          } else if (_open && _dragDx > _swipeThreshold) {
            _setOpen(false);
          }
          _dragDx = 0;
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final sbWidth = math.min(constraints.maxWidth * 0.86, 420.0);
            return Stack(
              children: [
                // 侧边栏：从左侧滑入，停在主页面之下。
                AnimatedBuilder(
                  animation: _ctrl,
                  builder: (context, child) {
                    final t = _animCurve.transform(_ctrl.value);
                    return Transform.translate(
                      offset: Offset(-sbWidth * (1 - t), 0),
                      child: child,
                    );
                  },
                  child: SizedBox(
                    width: sbWidth,
                    height: constraints.maxHeight,
                    child: AiAssistantSidebar(
                      activeTitle: _activeTitle,
                      onSelectEntry: _openEntry,
                      onBackToMain: () => _setOpen(false),
                      onOpenSettings: () => _pushPage(const AIChatSettingsPage()),
                      onOpenSystemMessages: () =>
                          _pushPage(const SystemMessagesPage()),
                      recentRefresh: _recentRefresh,
                      bottomReserve: reserve,
                    ),
                  ),
                ),
                // 主页面：展开时整页右移（不缩宽——缩宽会把内嵌对话挤爆溢出），
                // 左侧圆角 + 向左投影，超出屏幕的部分由 Stack 裁掉（原型 overflow: hidden）。
                AnimatedBuilder(
                  animation: _ctrl,
                  builder: (context, child) {
                    final t = _animCurve.transform(_ctrl.value);
                    final radius = BorderRadius.horizontal(
                      left: Radius.circular(AppRadius.xxl * t),
                    );
                    return Transform.translate(
                      offset: Offset(sbWidth * t, 0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          borderRadius: radius,
                          boxShadow: t <= 0
                              ? null
                              : [
                                  BoxShadow(
                                    color: scheme.shadow
                                        .withValues(alpha: 0.12 * t),
                                    blurRadius: 28 * t,
                                    offset: Offset(-8 * t, 0),
                                  ),
                                  BoxShadow(
                                    color: scheme.shadow
                                        .withValues(alpha: 0.06 * t),
                                    blurRadius: 8 * t,
                                    offset: Offset(-2 * t, 0),
                                  ),
                                ],
                        ),
                        child: ClipRRect(borderRadius: radius, child: child),
                      ),
                    );
                  },
                  child: GestureDetector(
                    behavior: _open
                        ? HitTestBehavior.opaque
                        : HitTestBehavior.translucent,
                    onTap: _open ? () => _setOpen(false) : null,
                    child: _buildMain(context, reserve),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildMain(BuildContext context, double reserve) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      children: [
        AppNavBar.floating(
          leading: IconButton(
            icon: const Icon(Icons.menu),
            tooltip: _open ? '收起菜单' : '展开菜单',
            onPressed: () => _setOpen(!_open),
          ),
          title: Text(
            'Agent',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          centerTitleSlot: true,
          floatingActions: [
            // 原型顶栏右侧是「电话」图标，FR 无对应能力；这里换成 Agent 的真实动作，
            // 避免内嵌后丢掉原本 AppBar 上的设置 / 清空入口。
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_horiz),
              tooltip: '更多',
              onSelected: (value) {
                if (value == 'settings') AgentChatPage.openSettings(context);
                if (value == 'clear') AgentChatPage.showClearDialog(context);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'settings', child: Text('设置')),
                PopupMenuItem(value: 'clear', child: Text('清空聊天记录')),
              ],
            ),
          ],
        ),
        Divider(
          height: 1,
          color: scheme.outlineVariant.withValues(alpha: 0.6),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: reserve),
            child: const AgentChatPage(title: 'Agent', embedded: true),
          ),
        ),
      ],
    );
  }
}

/// 入口目标页加载失败时的兜底页。
///
/// 存在的意义：`entry.builder` 是同步构造，若目标页构造期抛异常，用户看到的
/// 会是「点了没反应」；构建期抛异常则可能整片空白。这里统一变成可读错误页。
class _EntryLoadErrorPage extends StatelessWidget {
  final String title;
  final Object error;

  const _EntryLoadErrorPage({required this.title, required this.error});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.error_outline, size: 48, color: theme.colorScheme.error),
              const SizedBox(height: 12),
              Text('$title 加载失败', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              SelectableText('$error',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back),
                label: const Text('返回'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
