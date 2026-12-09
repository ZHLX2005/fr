import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai_chat/ai_chat_format/format_compatibility_page.dart';
import '../../core/ai_chat/ai_chat_sports/agent_chat_page.dart';
import '../../core/ai_chat/pi/pi_chat_entry_page.dart';
import '../../core/ai_chat/receipt_ocr/receipt_ocr_page.dart';
import '../../core/ai_chat/system_messages/system_events_controller.dart';
import '../../core/ai_chat/system_messages/system_messages_panel.dart';
import '../../core/nav/nav_catalog.dart';
import '../../core/nav/nav_pins_notifier.dart';
import '../../core/nav/nav_selection_request.dart';
import '../../core/ui/global/dialog/main.dart';
import '../../core/ui/global/nav/main.dart';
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

/// 把 [key] 所在子树里每个 Scrollable 的惯性滚动就地停住。
///
/// `jumpTo(当前像素)` 走的是 `goIdle()` + 原像素写回：只取消滚动活动，不产生
/// 位移、不触发重排。没有这一步时「甩完列表立刻横拖」列表会继续滑行，观感上
/// 就是右侧没被冻结（反馈第 9 轮第 3 条）。
///
/// 顶层函数而不是私有方法：临时测试要拿真实列表的真实惯性滚来验证它。
@visibleForTesting
void stopScrollBallistics(GlobalKey key) {
  final root = key.currentContext;
  if (root == null) return;
  void visit(Element e) {
    if (e is StatefulElement && e.state is ScrollableState) {
      final pos = (e.state as ScrollableState).position;
      if (pos.hasPixels) pos.jumpTo(pos.pixels);
    }
    e.visitChildren(visit);
  }

  root.visitChildElements(visit);
}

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
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => HomePageState();
}

/// 公开状态类：测试钩子（@visibleForTesting）只有在类可见时才能被测试跨库触达。
class HomePageState extends ConsumerState<HomePage>
    with SingleTickerProviderStateMixin {
  static const Duration _animDuration = Duration(milliseconds: 320);
  static const Curve _animCurve = Curves.easeOutCubic;

  /// 甩动判定速度（dp/s）：松手速度超过它按甩动方向开合，否则按位置过半。
  static const double _flingVelocity = 500;

  /// 侧边栏入场「向四周增大」的总收缩量（px，四边等距；随进度 t 二次缓动消耗）。
  ///
  /// 第 9 轮更正：上一轮是「自底部上移 36px」，方向不对且距离过大；现改为
  /// 以中心为锚点四边等距向内收缩 12px，展开时向四周增大到位。
  static const double _sidebarInset = 12;

  /// 主页面卡片展开时的左侧圆角。拖到 40% 进度即达全量——滑动过程中圆角
  /// 就要明显够大（反馈第 9 轮：此前 24·t 拖动中途只有十几 px，看不出卡片感；
  /// 第 10 轮再加大一档：32 → 44，接近豆包卡片堆叠的圆润感）。
  static const double _mainRadius = 44;
  static const double _mainRadiusRamp = 2.5;

  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: _animDuration,
  );

  /// 整页 push 返回后 bump 一次，让侧边栏「最近」重拉。
  final ValueNotifier<int> _recentRefresh = ValueNotifier<int>(0);

  /// 拖动期间为 true：冻结主页面——它仍横向跟手，但纵向滚动与内部手势锁住
  /// （反馈第 9 轮第 3 条）。只在真实拖动段置位，程序化开合动画不冻结。
  final ValueNotifier<bool> _frozen = ValueNotifier<bool>(false);

  /// 主页面内容子树根：冻结时遍历其中的 Scrollable 停掉惯性滚动。
  final GlobalKey _mainKey = GlobalKey();

  bool _open = false;

  /// 主页面当前展示的助手下标（IndexedStack 保各页状态）。
  int _activeIndex = 0;

  /// 拖动跟手：起手瞬间的动画进度与手指全局 x。
  ///
  /// 进度必须用「当前全局 x − 起手全局 x」的总位移驱动；不能用
  /// [DragUpdateDetails.primaryDelta]——那是**本次增量**，真实设备一次拖动会
  /// 拆成几十个小增量，逐次加到起手进度上等于只走了最后一步，页面跟不住
  /// 手指（反馈第 4 轮根因）。
  double _dragStartT = 0;
  double _dragStartX = 0;

  /// 各助手内嵌页（构建一次复用；IndexedStack 按位置匹配保状态）。
  late final List<Widget> _entryPages = [
    for (final e in kAssistantEntries) _safeEntryPage(e),
  ];

  @override
  void dispose() {
    _ctrl.dispose();
    _recentRefresh.dispose();
    _frozen.dispose();
    super.dispose();
  }

  double _sidebarWidth(BuildContext context) =>
      math.min(MediaQuery.sizeOf(context).width * 0.86, 420.0);

  /// 方向闸门：收起态只认右滑（+1），展开态只认左滑（-1）。
  double _dragDirection() => _open ? -1 : 1;

  void _onShellDragDown(DragDownDetails details) {
    // 基准点取**按下位置**（不是越阈时的位置）：拖动总位移从手指按下算起，
    // 页面与手指严格 1:1（含越过 touch slop 的那一小段）。
    _dragStartX = details.globalPosition.dx;
  }

  void _onShellDragStart(DragStartDetails details) {
    _ctrl.stop();
    _dragStartT = _ctrl.value;
    _freezeMain();
  }

  void _onShellDragUpdate(DragUpdateDetails details) {
    // 总位移（不是 primaryDelta 增量）：拖动段渲染裸 value，1:1 跟手。
    final dx = details.globalPosition.dx - _dragStartX;
    _ctrl.value = (_dragStartT + dx / _sidebarWidth(context)).clamp(0.0, 1.0);
  }

  void _onShellDragEnd(DragEndDetails details) {
    _unfreezeMain();
    final v = details.primaryVelocity ?? 0;
    final bool open;
    if (v.abs() > _flingVelocity) {
      open = v > 0;
    } else {
      open = _ctrl.value > 0.5;
    }
    _setOpen(open);
  }

  void _onShellDragCancel() {
    _unfreezeMain();
    // 手势被页面内容抢走时的兜底：把进度补间回当前开合态。
    // 正常情况下我们只在越过阈值（已认领）后才动控制器，这里只是防御。
    _ctrl.animateTo(_open ? 1 : 0, duration: _animDuration, curve: _animCurve);
  }

  /// 冻结主页面（拖动开始）：先停掉进行中的惯性滚动，再锁住内部手势。
  void _freezeMain() {
    stopScrollBallistics(_mainKey);
    _frozen.value = true;
  }

  void _unfreezeMain() => _frozen.value = false;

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
    // AI 中心入口 hidesBottomBar=true（反馈第 11 轮）：主壳不再画浮层底栏，
    // 外壳不再给底栏留占位——内嵌页自己用 SafeArea 吃掉系统底部 inset，
    // 输入条贴到真实底部（此前被 64+16 的底栏高度顶得「偏上」）。
    final safeBottom = MediaQuery.paddingOf(context).bottom;

    final scaffold = Scaffold(
      backgroundColor: scheme.surface,
      // 侧滑手势挂在整个外壳上（父级 translucent：子内容照常命中、点击不被挡）。
      // 主页面**任意位置右滑**拉出侧边栏（与展开态任意位置左滑推回对称，
      // 反馈第 5 轮）；方向/横向占优由识别器把关，不抢页面内容自己的手势。
      body: RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: {
          _ShellDragGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<_ShellDragGestureRecognizer>(
            () => _ShellDragGestureRecognizer(
              debugOwner: this,
              direction: _dragDirection,
            ),
            (instance) {
              instance
                ..onDown = _onShellDragDown
                ..onStart = _onShellDragStart
                ..onUpdate = _onShellDragUpdate
                ..onEnd = _onShellDragEnd
                ..onCancel = _onShellDragCancel;
            },
          ),
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final sbWidth = math.min(constraints.maxWidth * 0.86, 420.0);
            return Stack(
              children: [
                // 侧边栏：固定铺在下层、不参与拖动（豆包式卡片堆叠——上层主卡
                // 右滑时先露出它的**左缘**）。入场动效（第 9 轮更正）：渐显 +
                // **向四周增大**——以中心为锚点、四边等距向内收缩 12px，展开时
                // 向四周撑开到位；收缩量按 t 二次缓动消耗（前快后缓的落定感）。
                // 动效套在 RepaintBoundary **外**，只动合成参数不重录光栅，保有
                // 第 7 轮「拖动全程侧栏零重绘」的成果；四边露出的缝隙由下面同色
                // 底衬垫住（侧栏底色与衬底同为 surface）。
                Positioned.fill(
                  child: ColoredBox(color: scheme.surface),
                ),
                AnimatedBuilder(
                  animation: _ctrl,
                  builder: (context, child) {
                    final t = _ctrl.value;
                    final inset = (1 - t) * (1 - t) * _sidebarInset;
                    final h = constraints.maxHeight;
                    // 四边等距 ⇒ 横向/纵向缩放系数分别按各自尺寸折算。
                    final sx = sbWidth > 0 ? 1 - 2 * inset / sbWidth : 1.0;
                    final sy = h > 0 && h.isFinite ? 1 - 2 * inset / h : 1.0;
                    return Opacity(
                      opacity: (0.2 + 0.8 * t).clamp(0.0, 1.0),
                      child: Transform.scale(
                        scaleX: sx,
                        scaleY: sy,
                        alignment: Alignment.center,
                        child: child,
                      ),
                    );
                  },
                  child: RepaintBoundary(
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
                        bottomReserve: safeBottom,
                      ),
                    ),
                  ),
                ),
                // 主页面：上层卡片，展开时整页右移（不缩宽——缩宽会把内嵌对话
                // 挤爆溢出），左侧圆角 + 向左投影，超出屏幕的部分由 Stack 裁掉。
                // 投影参数固定（alpha/blur 不随 t 变）：逐帧重算 blur 是第 7 轮
                // 卡顿的另一主因；可见性只在 t=0 边界翻转一次，无观感跳变。
                // ClipRRect 内的 RepaintBoundary 让页面内容的光栅缓存住——
                // 每帧只有圆角裁剪层和阴影重录，不再重录整页内容。
                AnimatedBuilder(
                  animation: _ctrl,
                  builder: (context, child) {
                    // 拖动段裸 value 1:1 跟手，不套曲线——套了曲线页面会比
                    // 手指「抢跑」（第 3 轮抖动根因）；曲线只用于 animateTo
                    // 的补间（由 _animCurve 驱动）。
                    final t = _ctrl.value;
                    // 圆角在 50% 进度就到位（不是线性跟到全开）：滑动途中
                    // 卡片感要足够明显（反馈第 9 轮第 1 条）。
                    final radius = BorderRadius.horizontal(
                      left: Radius.circular(
                        _mainRadius *
                            (t * _mainRadiusRamp).clamp(0.0, 1.0),
                      ),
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
                                        .withValues(alpha: 0.14),
                                    blurRadius: 28,
                                    offset: const Offset(-8, 0),
                                  ),
                                  BoxShadow(
                                    color: scheme.shadow
                                        .withValues(alpha: 0.06),
                                    blurRadius: 8,
                                    offset: const Offset(-2, 0),
                                  ),
                                ],
                        ),
                        child: ClipRRect(
                          borderRadius: radius,
                          child: RepaintBoundary(child: child),
                        ),
                      ),
                    );
                  },
                  child: GestureDetector(
                    // 展开态：点主页面 → 收起侧边栏。收起态不注册任何手势。
                    // 横拖统一由外壳的 _ShellDragGestureRecognizer 负责，这里
                    // 不再放横拖识别器（否则两个识别器同时进竞技场互相抢）。
                    behavior: _open
                        ? HitTestBehavior.opaque
                        : HitTestBehavior.translucent,
                    onTap: _open ? () => _setOpen(false) : null,
                    // 拖动期间冻结（反馈第 9 轮第 3 条）：AbsorbPointer 只挡
                    // 主页面子树的新命中（内部手势、列表滚动、点击），外壳根上
                    // 的 RawGestureDetector 是祖先且 translucent，拖动照常跟手。
                    // 已在滑行的惯性滚动由 _onShellDragStart 里的
                    // stopScrollBallistics 先行停住。
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _frozen,
                      builder: (context, frozen, child) => AbsorbPointer(
                        absorbing: frozen,
                        child: child,
                      ),
                      child: KeyedSubtree(
                        key: _mainKey,
                        child: _buildMain(context),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );

    return PopScope(
      // 回退栈（反馈第 11 轮）：点击进入 → 主页面；主页面回退 → 侧边栏；
      // 侧边栏回退 → 退出外壳（切回首页；AI 已是首页时交回系统默认）。
      // 设置页是普通 push 路由，pop 回外壳后继续沿用同一栈。
      canPop: false,
      onPopInvokedWithResult: _onShellPopInvoked,
      child: scaffold,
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
    if (!_open) {
      _setOpen(true);
      return;
    }
    // 离开前把侧边栏收起：外壳 State 在主壳 IndexedStack 里常驻，不收的话
    // 重新进入会直接停在展开态（反馈第 11 轮「点击进入首先看到的是主页面」）。
    _setOpen(false);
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
    unawaited(SystemNavigator.pop());
  }

  Widget _buildMain(BuildContext context) {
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
        // 不再包底栏占位 Padding（反馈第 11 轮：底栏已隐）——内嵌页各自的
        // SafeArea / 底部内边距直接贴到系统底部。
        Expanded(
          child: IndexedStack(
            index: _activeIndex,
            children: _entryPages,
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

  /// 测试钩子：读当前动画进度（裸 value，= 主页面平移比例）。
  @visibleForTesting
  double get testControllerValue => _ctrl.value;

  /// 测试钩子：按补间动画展开到全开。
  @visibleForTesting
  Future<void> testAnimateOpen() async {
    setState(() => _open = true);
    await _ctrl.forward();
  }
}

/// 外壳侧滑手势识别器：主页面右滑拉出侧边栏、展开态左滑推回。
///
/// 两个闸门让它「只在该认的时候认」，不抢页面内容自己的手势（反馈第 3 轮
/// 抖动成因之一是整页横拖与页面内容互抢、抢到一半易主时页面横跳）：
///
/// 1. **方向闸门**：只有净位移朝 [direction] 方向越过 touch slop 才认领；
///    反方向（pi 列表 Dismissible 的左滑删除、胶囊条回滚）一律不认。
/// 2. **横向占优闸门**：累计横向位移必须压过累计纵向位移——斜滑 / 竖滑
///    交给页面内容自己的滚动识别器，避免「只是想滚列表，页面却跟着横移」。
///
/// 起手位置不限（第 5 轮：主页面右滑要与侧边栏左滑对称，不能只在左缘生效）。
/// 页面内真正的横向滚动内容（Format 胶囊条）与本识别器同时越过阈值时，
/// 内层识别器先加入竞技场、先 resolve，稳赢——外壳不接管。
///
/// 拖动进度由 [HomePageState._onShellDragUpdate] 用「按下 x → 当前全局 x」的
/// 总位移驱动（裸 value 1:1 跟手，不用 primaryDelta 增量）。
class _ShellDragGestureRecognizer extends HorizontalDragGestureRecognizer {
  _ShellDragGestureRecognizer({
    required this.direction,
    super.debugOwner,
  }) {
    // 基准点取按下位置：越阈前的位移也计入总位移，页面从手指按下起就 1:1 跟手。
    dragStartBehavior = DragStartBehavior.down;
    // 竞技场里只有本识别器一个成员时（手指落在页面里没有任何竞争识别器的
    // 区域），竞技场会在**按下瞬间**直接判它赢——此时不设这个开关的话
    // onStart 会在手指还没动的时候就派发，下面的两道闸门被整个跳过：竖滑 /
    // 斜滑 / 反方向滑都会拖动主页面，冻结也会在「只是碰了一下」时误触发。
    // 置 true 后无论怎么赢下竞技场，都必须先过闸门才会开始拖动。
    onlyAcceptDragOnThreshold = true;
  }

  /// 方向闸门：+1 = 只认右滑；-1 = 只认左滑。
  final double Function() direction;

  /// 自己记账的累计横/纵向位移（判「横向是否压过纵向」）。
  double _dx = 0;
  double _dy = 0;
  Offset? _lastPosition;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _dx = 0;
    _dy = 0;
    _lastPosition = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      final last = _lastPosition;
      if (last != null) {
        _dx += event.position.dx - last.dx;
        _dy += event.position.dy - last.dy;
      }
      _lastPosition = event.position;
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final double slop = computeHitSlop(pointerDeviceKind, gestureSettings);
    final double moved = globalDistanceMoved;
    if (direction() > 0 ? moved <= slop : moved >= -slop) return false;
    // 横向必须压过纵向：斜滑 / 竖滑交给页面内容自己的识别器。
    return _dx.abs() > _dy.abs();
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
