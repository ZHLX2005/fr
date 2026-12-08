import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/ai_chat/ai_chat_format/format_compatibility_page.dart';
import '../../core/ai_chat/ai_chat_sports/agent_chat_page.dart';
import '../../core/ai_chat/pi/pi_chat_entry_page.dart';
import '../../core/ai_chat/receipt_ocr/receipt_ocr_page.dart';
import '../../core/ai_chat/system_messages/system_events_controller.dart';
import '../../core/ai_chat/system_messages/system_messages_panel.dart';
import '../../core/ui/global/dialog/main.dart';
import '../../core/ui/global/nav/main.dart';
import '../../design_tokens/radius.dart';
import 'ai_assistant_settings_hub.dart';
import 'ai_assistant_sidebar.dart';

/// AI 助手功能入口条目配置。
///
/// 一个条目 = 一份配置：纯数据 + 内嵌目标页构造闭包，
/// 将「有哪些功能」与「怎么渲染」解耦。新增功能只需往
/// [kAssistantEntries] 追加一项。
class AssistantEntry {
  final IconData icon;
  final String title; // 主题
  final String subtitle; // 简介
  final Color Function(BuildContext) color; // 主题色（依赖 Theme）

  /// 内嵌主页面用的目标页（embedded 模式：不带 Scaffold/AppBar，
  /// 顶栏由外壳统一提供，见 [HomePage]）。
  final Widget Function(BuildContext) builder;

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
/// 侧边栏功能列表消费此列表，点选后在主页面就地切换（不再整页 push）。
final List<AssistantEntry> kAssistantEntries = [
  AssistantEntry(
    icon: Icons.assistant,
    title: 'Agent',
    subtitle: '事件记录与分析',
    color: (context) => Theme.of(context).colorScheme.primary,
    builder: (context) =>
        const AgentChatPage(title: 'Agent', embedded: true),
  ),
  AssistantEntry(
    icon: Icons.format_align_left,
    title: 'Format',
    subtitle: '消息策略聚合（含登录/注册）',
    color: (context) => Theme.of(context).colorScheme.secondary,
    builder: (context) => const FormatCompatibilityPage(embedded: true),
  ),
  AssistantEntry(
    icon: Icons.receipt_long,
    title: '小票',
    subtitle: 'OCR 识别 → 快速比价',
    color: (context) => Theme.of(context).colorScheme.tertiary,
    builder: (context) => const ReceiptOcrPage(embedded: true),
  ),
  AssistantEntry(
    icon: Icons.smart_toy,
    title: '小助手',
    subtitle: '后台事件汇报（APK 下载 / 崩溃日志）',
    color: (context) => Theme.of(context).colorScheme.error,
    builder: (context) => const SystemMessagesPanel(),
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
    builder: (context) => const PiChatEntryPage(embedded: true),
  ),
];

/// 「AI 助手」外壳：左侧内嵌侧边栏 + 右侧主页面。
///
/// 主页面 = 侧边栏选中的助手对应的页面（第 2 轮反馈更正）：
///
/// 交互：
/// - **主页面右滑**（或菜单钮）→ 侧边栏滑出，主页面右移、左侧圆角 + 投影
///   压在侧边栏上；拖动跟手，松手按速度/位置归位
/// - 侧边栏展开时**左滑** / 点主页面 / 菜单钮 → 回到主页面
/// - 侧边栏功能项 → 主页面**就地切换**为该助手的内嵌页
///   （IndexedStack 保各页状态，切换不丢输入/列表）
/// - 侧边栏「最近」→ pi 真实会话；「设置」→ 多应用设置聚合页（Tab 切换）
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  static const Duration _animDuration = Duration(milliseconds: 320);
  static const Curve _animCurve = Curves.easeOutCubic;

  /// 甩动判定速度（dp/s）：松手速度超过它按甩动方向开合，否则按位置过半。
  static const double _flingVelocity = 500;

  /// 收起态从左缘拖出侧边栏的边缘条宽度（dp）。
  ///
  /// 只在这个窄条上注册「右滑拉出」手势，而不是整页——整页横拖会和页面内
  /// 的横滑内容（pi 列表 Dismissible、Format 胶囊条、竖列表的斜滑）在
  /// 手势竞技场里互抢，抢到一半易主时页面横向跳一下再弹回（反馈第 3 轮
  /// 的「抖动」即此成因之一）。
  static const double _edgeDragZoneWidth = 24;

  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: _animDuration,
  );

  /// 整页 push 返回后 bump 一次，让侧边栏「最近」重拉。
  final ValueNotifier<int> _recentRefresh = ValueNotifier<int>(0);

  bool _open = false;

  /// 主页面当前展示的助手下标（IndexedStack 保各页状态）。
  int _activeIndex = 0;

  /// 拖动跟手：按下瞬间的动画进度。
  double _dragStartT = 0;

  /// 各助手内嵌页（构建一次复用；IndexedStack 按位置匹配保状态）。
  late final List<Widget> _entryPages = [
    for (final e in kAssistantEntries) _safeEntryPage(e),
  ];

  @override
  void dispose() {
    _ctrl.dispose();
    _recentRefresh.dispose();
    super.dispose();
  }

  double _sidebarWidth(BuildContext context) =>
      math.min(MediaQuery.sizeOf(context).width * 0.86, 420.0);

  void _setOpen(bool open) {
    if (_open == open) {
      // 已在目标态但拖动中途松手没过阈值：把进度补间回当前态。
      _ctrl.animateTo(open ? 1 : 0, duration: _animDuration, curve: _animCurve);
      return;
    }
    setState(() => _open = open);
    if (open) {
      _ctrl.forward();
    } else {
      _ctrl.reverse();
    }
  }

  /// 侧边栏点选功能项 → 主页面就地切换 + 收起侧边栏露出该页。
  void _selectEntry(AssistantEntry entry) {
    final index = kAssistantEntries.indexOf(entry);
    if (index < 0) return;
    // 小助手进入即视为已读（对齐独立 SystemMessagesPage 的行为）。
    if (entry.title == '小助手') SystemEventsController().markAllRead();
    if (_activeIndex != index) {
      setState(() => _activeIndex = index);
    }
    _setOpen(false);
  }

  Future<void> _pushPage(Widget page) async {
    _setOpen(false);
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;
    _recentRefresh.value++;
  }

  /// 内嵌页构建/构建期异常不能表现为「点了没反应」或白屏：
  /// 包一层错误兜底，任何异常都渲染成可读错误页。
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
      // 收起态左缘窄条手势：右滑拉出侧边栏（只占 24dp，不与页面内容抢手势）。
      // 展开态的「左滑推回」在主页面包装层（_buildMain 的手势）。
      body: _EdgeDragZone(
        enabled: !_open,
        edgeWidth: _edgeDragZoneWidth,
        sidebarWidth: () => _sidebarWidth(context),
        controller: _ctrl,
        dragStartT: () => _dragStartT,
        setDragStartT: (v) => _dragStartT = v,
        flingVelocity: _flingVelocity,
        onSettle: _setOpen,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final sbWidth = math.min(constraints.maxWidth * 0.86, 420.0);
            return Stack(
              children: [
                // 侧边栏：从左侧滑入，停在主页面之下。
                AnimatedBuilder(
                  animation: _ctrl,
                  builder: (context, child) {
                    // 拖动段用裸 value（1:1 跟手指，不套曲线——套了曲线
                    // 页面会比手指「抢跑」，观感即抖动；曲线只用于
                    // animateTo 的补间，由 _settleCurve 驱动）。
                    final t = _ctrl.value;
                    return Transform.translate(
                      offset: Offset(-sbWidth * (1 - t), 0),
                      child: child,
                    );
                  },
                  child: SizedBox(
                    width: sbWidth,
                    height: constraints.maxHeight,
                    child: AiAssistantSidebar(
                      activeTitle: kAssistantEntries[_activeIndex].title,
                      onSelectEntry: _selectEntry,
                      onBackToMain: () =>
                          _selectEntry(kAssistantEntries.first),
                      onOpenSettings: () =>
                          _pushPage(const AiAssistantSettingsHub()),
                      onOpenSystemMessages: () => _selectEntry(
                        kAssistantEntries
                            .firstWhere((e) => e.title == '小助手'),
                      ),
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
                    // 同上：拖动段裸 value 1:1 跟手，不套曲线。
                    final t = _ctrl.value;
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
                    // 展开态：可见的右侧窄条上点一下 / 左滑推回侧边栏。
                    // 收起态两个回调都为 null——不注册手势，不与页面内容
                    // （Dismissible / 胶囊条 / 斜滑）抢竞技场。
                    behavior:
                        _open ? HitTestBehavior.opaque : HitTestBehavior.translucent,
                    onTap: _open ? () => _setOpen(false) : null,
                    onHorizontalDragStart: _open
                        ? (_) {
                            _ctrl.stop();
                            _dragStartT = _ctrl.value;
                          }
                        : null,
                    onHorizontalDragUpdate: _open
                        ? (details) {
                            final dx = details.primaryDelta ?? 0;
                            _ctrl.value = (_dragStartT +
                                    dx / _sidebarWidth(context))
                                .clamp(0.0, 1.0);
                          }
                        : null,
                    onHorizontalDragEnd: _open
                        ? (details) {
                            final v = details.primaryVelocity ?? 0;
                            final bool open;
                            if (v.abs() > _flingVelocity) {
                              open = v > 0;
                            } else {
                              open = _ctrl.value > 0.5;
                            }
                            _setOpen(open);
                          }
                        : null,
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
    final entry = kAssistantEntries[_activeIndex];
    final menuItems = _entryMenuItems(entry);
    return Column(
      children: [
        AppNavBar.floating(
          leading: IconButton(
            icon: const Icon(Icons.menu),
            tooltip: _open ? '收起菜单' : '展开菜单',
            onPressed: () => _setOpen(!_open),
          ),
          title: Text(
            entry.title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          centerTitleSlot: true,
          floatingActions: [
            // 顶栏右侧动作跟随当前助手（原型此处是「电话」图标，FR 无对应能力）。
            if (menuItems.isNotEmpty)
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_horiz),
                tooltip: '更多',
                onSelected: (value) => _onMenuSelected(context, value),
                itemBuilder: (_) => menuItems,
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
            child: IndexedStack(
              index: _activeIndex,
              children: _entryPages,
            ),
          ),
        ),
      ],
    );
  }

  /// 外壳顶栏「更多」菜单项——随当前助手切换（pi 的动作内嵌在列表头部行）。
  List<PopupMenuItem<String>> _entryMenuItems(AssistantEntry entry) {
    switch (entry.title) {
      case 'Agent':
        return const [
          PopupMenuItem(value: 'settings', child: Text('设置')),
          PopupMenuItem(value: 'clear', child: Text('清空聊天记录')),
        ];
      case 'Format':
        return const [
          PopupMenuItem(value: 'reset', child: Text('重置面板')),
        ];
      case '小票':
        return const [
          PopupMenuItem(value: 'settings', child: Text('设置')),
        ];
      case '小助手':
        return const [
          PopupMenuItem(value: 'clear-system', child: Text('清空全部')),
        ];
      default:
        return const [];
    }
  }

  void _onMenuSelected(BuildContext context, String value) {
    switch (value) {
      case 'settings':
        AgentChatPage.openSettings(context);
      case 'clear':
        AgentChatPage.showClearDialog(context);
      case 'reset':
        FormatCompatibilityPage.resetPanel();
      case 'clear-system':
        _confirmClearSystemMessages(context);
    }
  }

  Future<void> _confirmClearSystemMessages(BuildContext context) {
    final controller = SystemEventsController();
    return BaseConfirmDialog.show(
      context: context,
      title: '清空系统消息',
      message: '确定要清空全部系统消息吗？此操作不可撤销。',
      confirmLabel: '清空',
      onConfirm: controller.clear,
    );
  }

  /// 测试钩子：直接驱动动画进度（裸 value），验证拖动中间态渲染。
  @visibleForTesting
  void testSetControllerValue(double v) => _ctrl.value = v;

  /// 测试钩子：按补间动画展开到全开。
  @visibleForTesting
  Future<void> testAnimateOpen() async {
    setState(() => _open = true);
    await _ctrl.forward();
  }
}

/// 左缘窄条拖出手势层（收起态专用）。
///
/// 只在屏幕最左 [edgeWidth] 内注册横拖——整页横拖会和页面内的横滑内容
/// （pi 列表 Dismissible、Format 胶囊条、竖列表斜滑）在手势竞技场互抢，
/// 抢到一半易主时页面横向跳一下再弹回（反馈第 3 轮的「抖动」成因）。
/// 拖动进度写进 [controller]（裸 value 1:1 跟手），松手按甩动速度或
/// 位置过半回调 [onSettle] 归位。
class _EdgeDragZone extends StatelessWidget {
  final bool enabled;
  final double edgeWidth;
  final double Function() sidebarWidth;
  final AnimationController controller;
  final double Function() dragStartT;
  final ValueChanged<double> setDragStartT;
  final double flingVelocity;
  final ValueChanged<bool> onSettle;
  final Widget child;

  const _EdgeDragZone({
    required this.enabled,
    required this.edgeWidth,
    required this.sidebarWidth,
    required this.controller,
    required this.dragStartT,
    required this.setDragStartT,
    required this.flingVelocity,
    required this.onSettle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        if (enabled)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: edgeWidth,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: (_) {
                controller.stop();
                setDragStartT(controller.value);
              },
              onHorizontalDragUpdate: (details) {
                final dx = details.primaryDelta ?? 0;
                controller.value =
                    (dragStartT() + dx / sidebarWidth()).clamp(0.0, 1.0);
              },
              onHorizontalDragEnd: (details) {
                final v = details.primaryVelocity ?? 0;
                final bool open;
                if (v.abs() > flingVelocity) {
                  open = v > 0;
                } else {
                  open = controller.value > 0.5;
                }
                onSettle(open);
              },
            ),
          ),
      ],
    );
  }
}

/// 内嵌页加载失败时的兜底页。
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
