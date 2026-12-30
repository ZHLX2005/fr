import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:provider/provider.dart' as classic_provider;

import '../../core/ai_chat/ai_chat_format/format_compatibility_page.dart';
import '../../core/ai_chat/ai_chat_sports/agent_chat_page.dart';
import '../../core/ai_chat/assistant_shell_scope.dart';
import '../../core/ai_chat/realtime_call/realtime_audio_io.dart';
import '../../core/ai_chat/realtime_call/realtime_call_page.dart';
import '../../core/ai_chat/realtime_call/realtime_call_provider.dart';
import '../../core/ai_chat/realtime_call/realtime_call_settings_page.dart';
import '../../core/ai_chat/system_messages/system_events_controller.dart';
import '../../core/ai_chat/system_messages/system_messages_panel.dart';
import '../../core/nav/nav_catalog.dart';
import '../../core/nav/nav_pins_notifier.dart';
import '../../core/nav/nav_selection_request.dart';
import '../../core/ui/global/dialog/main.dart';
import '../../core/ui/global/nav/main.dart';
import '../../core/ui/global/swipe_shell/main.dart';
import '../../services/ai_chat/agent_chat_provider.dart';
import 'ai_assistant_settings_hub.dart';
import 'ai_assistant_sidebar.dart';
import 'user_login_page.dart';

// ============================================================================
// 数据模型：侧栏与正文同源
// ============================================================================
//
// AI 外壳的内容只有一个数据源 [kAssistantEntries]。每个条目同时描述
// 「侧栏怎么列它」和「正文主卡里渲染什么」：
//
//   · 侧栏列表   —— inSidebarList == true 的条目，按顺序列成功能行；
//   · 正文主卡   —— 全部条目都是主卡 IndexedStack 里的一页，选中即就地切换；
//   · 底栏动作   —— inSidebarList == false 的条目（如「设置」）只在正文里存在，
//                   由侧栏底部的固定入口打开，不在列表里重复占位。
//
// 这样「左右滑唤出左侧列表 → 选一项 → 主卡就地换页」对设置页同样成立，
// 不需要再为它单独 push 一个路由。

/// 顶栏「更多」菜单项：纯数据，外壳负责渲染成 PopupMenu。
class AssistantMenuAction {
  final String id;
  final String label;

  const AssistantMenuAction(this.id, this.label);
}

/// AI 助手内容单元：侧栏条目与正文页同源的一份配置。
class AssistantEntry {
  /// 稳定标识：选中态、菜单、测试都按它匹配，不随标题文案变化。
  final String id;

  final IconData icon;
  final String title; // 主题
  final String subtitle; // 简介
  final Color Function(BuildContext) color; // 主题色（依赖 Theme）

  /// 正文主卡里的页面（embedded 模式：不带 Scaffold/AppBar，
  /// 顶栏由外壳统一提供，见 [_buildMain]）。
  final Widget Function(BuildContext) builder;

  /// 可选徽章（如"未读消息数"小红点）。传 null 则不显示。
  /// 用 builder 是因为未读数通常是响应式数据（需要 ListenableBuilder）。
  final Widget Function(BuildContext)? badgeBuilder;

  /// 是否出现在左侧栏的条目列表里。
  ///
  /// false = 只作为正文页存在，由侧栏底部的固定入口进入（如「设置」）。
  final bool inSidebarList;

  /// 外壳顶栏「更多」菜单（空 = 不显示菜单钮）。
  final List<AssistantMenuAction> menu;

  const AssistantEntry({
    required this.id,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.builder,
    this.badgeBuilder,
    this.inSidebarList = true,
    this.menu = const [],
  });
}

/// 正文页里「设置」的条目 id：侧栏底栏按钮直达，不占列表位。
const String kAssistantSettingsId = 'settings';

/// 正文页里「小助手」的条目 id：侧栏底栏通知钮直达。
const String kAssistantSystemId = 'system';

/// 正文页里「用户登录」的条目 id：侧栏最左下角用户入口直达。
const String kAssistantLoginId = 'user_login';

/// 功能列表单一数据源。加第 N 个功能 = 在此追加一项。
///
/// 侧栏功能列表消费 [AssistantEntry.inSidebarList] 为 true 的项，点选后
/// 在正文主卡就地切换（不再整页 push）。
final List<AssistantEntry> kAssistantEntries = [
  AssistantEntry(
    id: 'agent',
    icon: Icons.mic_none_rounded,
    title: '语音助手',
    subtitle: '多轮语音对话（SSE 流式）',
    color: (context) => Theme.of(context).colorScheme.primary,
    builder: (context) =>
        const AgentChatPage(title: 'Agent', embedded: true),
    menu: const [
      AssistantMenuAction('settings', '设置'),
      AssistantMenuAction('clear', '清空聊天记录'),
    ],
  ),
  AssistantEntry(
    id: 'format',
    icon: Icons.format_align_left,
    title: 'Format',
    subtitle: '消息策略聚合（含登录/注册）',
    color: (context) => Theme.of(context).colorScheme.secondary,
    builder: (context) => const FormatCompatibilityPage(embedded: true),
    menu: const [AssistantMenuAction('reset', '重置面板')],
  ),
  // 实时通话：火山引擎豆包实时语音 3.0（Seeduplex 全双工）直连。
  // 配置入口在顶栏「更多 → 设置」以及通话页内的设置钮，打开隐藏条目
  // [kRealtimeCallSettingsId]（不进侧栏列表）。
  AssistantEntry(
    id: kRealtimeCallId,
    icon: Icons.phone_in_talk_rounded,
    title: '实时通话',
    subtitle: '火山 Seeduplex 全双工语音对话',
    color: (context) => Theme.of(context).colorScheme.tertiary,
    builder: (context) => const RealtimeCallPage(embedded: true),
    menu: const [
      AssistantMenuAction('realtime-settings', '设置'),
      AssistantMenuAction('realtime-clear', '清空对话'),
    ],
  ),
  AssistantEntry(
    id: kAssistantSystemId,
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
    menu: const [AssistantMenuAction('clear-system', '清空全部')],
  ),
  // 用户登录：只进正文主卡，不在侧栏列表里重复出现（由底栏左下角用户入口进入）。
  AssistantEntry(
    id: kAssistantLoginId,
    icon: Icons.person_outline,
    title: '用户登录',
    subtitle: '统一登录 / 扫码批准 / 退出登录',
    color: (context) => Theme.of(context).colorScheme.primary,
    builder: (context) => const UserLoginPage(),
    inSidebarList: false,
  ),
  // 设置：只进正文主卡，不在侧栏列表里重复出现（由底栏齿轮进入）。
  AssistantEntry(
    id: kAssistantSettingsId,
    icon: Icons.settings_outlined,
    title: '设置',
    subtitle: 'Agent、Format 共用的模型配置',
    color: (context) => Theme.of(context).colorScheme.onSurfaceVariant,
    builder: (context) => const AiAssistantSettingsHub(embedded: true),
    inSidebarList: false,
  ),
  // 实时通话设置：独立于上面的共用模型配置（火山 API Key / 音色 / SP 等），
  // 只从实时通话条目的菜单或通话页内的设置钮进入，不进侧栏列表。
  AssistantEntry(
    id: kRealtimeCallSettingsId,
    icon: Icons.tune_rounded,
    title: '实时通话设置',
    subtitle: '火山引擎 Seeduplex 配置',
    color: (context) => Theme.of(context).colorScheme.tertiary,
    builder: (context) => const RealtimeCallSettingsPage(embedded: true),
    inSidebarList: false,
  ),
];

/// 按 id 取条目（找不到时退回第一项，避免外壳因数据缺失白屏）。
AssistantEntry assistantEntryById(String id) {
  for (final entry in kAssistantEntries) {
    if (entry.id == id) return entry;
  }
  return kAssistantEntries.first;
}

// ============================================================================
// 外壳
// ============================================================================

/// 「AI 助手」外壳：左侧内嵌侧边栏 + 右侧主页面。
///
/// 交互内核已抽到基础设施容器 [SwipeRevealShell]（`core/ui/global/swipe_shell`），
/// 本文件只保留业务：选页、回退栈、菜单。
///
/// 交互：
/// - **主页面右滑**（或菜单钮）→ 侧边栏滑出，主页面右移、左侧圆角 + 投影
///   压在侧边栏上；拖动跟手，松手按速度/位置归位
/// - 侧边栏展开时**左滑** / 点主页面 / 菜单钮 → 回到主页面
/// - 侧边栏功能项 → 主页面**就地切换**为该助手的内嵌页
///   （IndexedStack 保各页状态，切换不丢输入/列表）
/// - 侧边栏「设置」→ 正文里的设置页（不再是 push 路由）
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => HomePageState();
}

/// 公开状态类：测试钩子（@visibleForTesting）只有在类可见时才能被测试跨库触达。
class HomePageState extends ConsumerState<HomePage> {
  /// 视觉 / 手感参数取沙箱定稿的标准值（见 SwipeRevealStyle 默认值）。
  static const SwipeRevealStyle _style = SwipeRevealStyle();

  /// 开合控制器：侧栏点选、菜单钮、回退栈都通过它驱动外壳。
  final SwipeRevealShellController _shell = SwipeRevealShellController();

  /// 正文主卡当前展示的条目下标（IndexedStack 保各页状态）。
  int _activeIndex = 0;

  /// 各助手内嵌页（构建一次复用；IndexedStack 按位置匹配保状态）。
  late final List<Widget> _entryPages = [
    for (final entry in kAssistantEntries) _safeEntryPage(entry),
  ];

  @override
  void dispose() {
    _shell.dispose();
    super.dispose();
  }

  /// 侧边栏点选条目 → 主卡就地切换 + 收起侧边栏露出该页。
  void _selectEntry(AssistantEntry entry) {
    final index = kAssistantEntries.indexOf(entry);
    if (index < 0) return;
    // 小助手进入即视为已读（对齐独立 SystemMessagesPage 的行为）。
    if (entry.id == kAssistantSystemId) {
      SystemEventsController().markAllRead();
    }
    if (_activeIndex != index) {
      setState(() => _activeIndex = index);
    }
    _shell.close();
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
    // AI 中心入口 hidesBottomBar=true（反馈第 11 轮）：主壳不再画浮层底栏，
    // 外壳不再给底栏留占位——内嵌页自己用 SafeArea 吃掉系统底部 inset，
    // 输入条贴到真实底部（此前被 64+16 的底栏高度顶得「偏上」）。
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final activeEntry = kAssistantEntries[_activeIndex];

    return PopScope(
      // 回退栈（反馈第 11 轮）：点击进入 → 主页面；主页面回退 → 侧边栏；
      // 侧边栏回退 → 退出外壳（切回首页；AI 已是首页时交回系统默认）。
      canPop: false,
      onPopInvokedWithResult: _onShellPopInvoked,
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: SwipeRevealShell(
          controller: _shell,
          style: _style,
          // 侧栏：功能列表 + 最近会话 + 底栏动作，全部通过回调交给宿主。
          sideBuilder: (context, controller) => AiAssistantSidebar(
            activeId: activeEntry.id,
            onSelectEntry: _selectEntry,
            onSelectSession: (sessionId) {
              _selectEntry(assistantEntryById('agent'));
              classic_provider.Provider.of<AgentChatProvider>(
                context,
                listen: false,
              ).openSession(sessionId);
            },
            onOpenLogin: () =>
                _selectEntry(assistantEntryById(kAssistantLoginId)),
            onBackToMain: () => _selectEntry(kAssistantEntries.first),
            onOpenSettings: () =>
                _selectEntry(assistantEntryById(kAssistantSettingsId)),
            onOpenSystemMessages: () =>
                _selectEntry(assistantEntryById(kAssistantSystemId)),
            bottomReserve: safeBottom,
          ),
          // 主卡：外壳顶栏（菜单钮 + 标题 + 更多）+ 当前条目的内嵌页。
          mainBuilder: (context, controller) => _buildMain(
            context,
            controller,
            activeEntry,
          ),
        ),
      ),
    );
  }

  /// 外壳回退栈（反馈第 11 轮，第 12 轮补路由壳分支）：
  /// - 收起态回退 → 展开侧边栏（先见侧边栏，再见退出）；
  /// - 展开态回退 → 退出外壳，按进入方式分两路：
  ///   · 路由壳（设置页钉选格等 Navigator.push 进来）：直接 pop 自己，
  ///     落回来源页——「切回首页 tab」只切底下主壳、顶上的外壳路由还在，
  ///     表现为无法退出（反馈第 12 轮）；
  ///   · 标签壳（快捷导航进入）：主壳选中页切回首页（AI 不是首页时）；
  ///     AI 已是首页时交回系统默认（Android 退出应用；iOS 系统不执行程序化退出）。
  void _onShellPopInvoked(bool didPop, Object? result) {
    if (didPop) return;
    if (!_shell.isOpen) {
      _shell.open();
      return;
    }
    // 离开前把侧边栏收起：外壳 State 在主壳 IndexedStack 里常驻，不收的话
    // 重新进入会直接停在展开态（反馈第 11 轮「点击进入首先看到的是主页面」）。
    _shell.close();
    // 导航器还能 pop = 下面压着来源页（路由壳）；pop 自己即退出外壳。
    // 标签壳是主壳根路由，canPop 为 false，走下方 tab 切换/退出。
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    final homeId = ref.read(navPinsProvider).homeId;
    if (homeId != kAiNavId) {
      ref.read(navSelectionRequestProvider.notifier).request(homeId);
      return;
    }
    // 实时通话进行中：返回键只把 App 退到后台（不 finish Activity、不销毁
    // Flutter 引擎），配合麦克风类型前台服务让通话在后台/锁屏继续；挂断后
    // 再按返回才是真正退出应用。
    final realtimeCall = classic_provider.Provider.of<RealtimeCallProvider>(
      context,
      listen: false,
    );
    if (realtimeCall.isInCall) {
      unawaited(_minimizeAppKeepingCall());
      return;
    }
    unawaited(SystemNavigator.pop());
  }

  /// 通话中退到后台：Android 走 moveTaskToBack 保留引擎；失败且已不在通话中
  /// 则按原逻辑退出，仍在通话中则留在前台，避免直接中断通话。
  Future<void> _minimizeAppKeepingCall() async {
    final minimized = await minimizeAppForBackgroundCall();
    if (minimized || !mounted) return;
    final stillInCall = classic_provider.Provider.of<RealtimeCallProvider>(
      context,
      listen: false,
    ).isInCall;
    if (!stillInCall) {
      unawaited(SystemNavigator.pop());
    }
  }

  Widget _buildMain(
    BuildContext context,
    SwipeRevealShellController controller,
    AssistantEntry entry,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      children: [
        AppNavBar.floating(
          // 左上角：菜单钮 + 语音助手页的「新建会话」（对齐豆包顶栏）。
          leading: AnimatedBuilder(
            animation: controller,
            builder: (context, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.menu),
                  tooltip: controller.isOpen ? '收起菜单' : '展开菜单',
                  onPressed: controller.toggle,
                ),
                if (entry.id == 'agent')
                  IconButton(
                    icon: const Icon(Icons.edit_square),
                    tooltip: '新建会话',
                    onPressed: () => classic_provider.Provider.of<AgentChatProvider>(
                      context,
                      listen: false,
                    ).newSession(),
                  ),
              ],
            ),
          ),
          title: entry.id == 'agent'
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      entry.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'AI 生成可能有误 注意核实',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontSize: 10,
                      ),
                    ),
                  ],
                )
              : Text(
                  entry.title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
          centerTitleSlot: true,
          floatingActions: [
            // 顶栏右侧动作跟随当前条目（数据在 AssistantEntry.menu 里）。
            if (entry.menu.isNotEmpty)
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_horiz),
                tooltip: '更多',
                onSelected: (value) => _onMenuSelected(context, value),
                itemBuilder: (_) => [
                  for (final action in entry.menu)
                    PopupMenuItem(
                      value: action.id,
                      child: Text(action.label),
                    ),
                ],
              ),
          ],
        ),
        Divider(
          height: 1,
          color: scheme.outlineVariant.withValues(alpha: 0.6),
        ),
        // 不再包底栏占位 Padding（反馈第 11 轮：底栏已隐）——内嵌页各自的
        // SafeArea / 底部内边距直接贴到系统底部。
        Expanded(
          child: AssistantShellScope(
            openEntry: (id) => _selectEntry(assistantEntryById(id)),
            child: IndexedStack(
              index: _activeIndex,
              children: _entryPages,
            ),
          ),
        ),
      ],
    );
  }

  void _onMenuSelected(BuildContext context, String value) {
    switch (value) {
      case 'settings':
        // Agent / Format 的「设置」都指向正文里的设置页（不再 push 路由）。
        _selectEntry(assistantEntryById(kAssistantSettingsId));
      case 'clear':
        AgentChatPage.showClearDialog(context);
      case 'reset':
        FormatCompatibilityPage.resetPanel();
      case 'clear-system':
        _confirmClearSystemMessages(context);
      case 'realtime-settings':
        _selectEntry(assistantEntryById(kRealtimeCallSettingsId));
      case 'realtime-clear':
        classic_provider.Provider.of<RealtimeCallProvider>(context, listen: false).clearTurns();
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
  void testSetControllerValue(double v) => _shell.debugSetProgress(v);

  /// 测试钩子：读当前动画进度（裸 value，= 主页面平移比例）。
  @visibleForTesting
  double get testControllerValue => _shell.progress;

  /// 测试钩子：按补间动画展开到全开。
  @visibleForTesting
  Future<void> testAnimateOpen() async {
    _shell.debugAnimateOpen();
    await _shell.settle;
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
