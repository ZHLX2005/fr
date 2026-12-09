// Lab 页面骨架：demo 网格 + 下拉收藏面板。
//
// 本文件只负责三件事：装配页面、驱动展开动画、把两条通道（连续进度 /
// 离散状态）发布给各订阅方。其余职责都在同级模块里：
//   lab_panel/   面板常量、配色、状态机、手势收敛、内容、把手、painter
//   demo_grid/   demo 卡片、背景设置面板、网格与入场动画

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nav/nav_entry.dart';
import '../../core/nav/nav_route.dart';
import '../../lab/lab_container.dart';
import '../../core/ui/global/nav/main.dart';
import 'demo_detail_page.dart';
import 'demo_grid/demo_reveal_grid.dart';
import 'lab_panel/lab_panel_colors.dart';
import 'lab_panel/lab_panel_content.dart';
import 'lab_panel/lab_panel_gesture.dart';
import 'lab_panel/lab_panel_state_machine.dart';
import 'lab_perf_log.dart';

class LabPage extends ConsumerStatefulWidget {
  /// 是否排除游戏类 demo。默认 true：实验室语义下游戏统一由游戏中心承载。
  final bool excludeGames;

  const LabPage({super.key, this.excludeGames = true});

  @override
  ConsumerState<LabPage> createState() => _LabPageState();
}

class _LabPageState extends ConsumerState<LabPage>
    with TickerProviderStateMixin {
  final LabPullPanelStateMachine _sm = LabPullPanelStateMachine();
  final ScrollController _gridScrollController = ScrollController();
  final ScrollController _panelScrollController = ScrollController();

  /// demos 在 main.dart bootstrapLab() 同步注册完成、早于本页构建，
  /// 缓存一次即可，避免面板拖拽每帧 setState 时 getAll().toList() 重新分配。
  late final List<MapEntry<String, DemoPage>> _demos;

  /// 面板展开动画。必须在 initState 显式初始化：late 惰性初始化会让
  /// 「从未拉动面板就被销毁」的页面在 dispose 里才首次创建控制器 ——
  /// 此时元素已失活，TickerProvider 的祖先查找抛断言（widget 测试必现）。
  late final AnimationController _anim;

  Animation<double>? _progressAnim;
  double? _pendingAnimationTarget;
  double _lastViewportHeight = 0.0;
  late final TimingsCallback _timingsCallback = _onFrameTimings;

  /// 三路输入（指针流 / 滚动通知 / 把手拖拽）→ 状态机的转换全在这里，
  /// 本 State 只负责"收到 action 就播动画"。见 lab_page/panel_gesture.dart。
  late final LabPanelGestureCoordinator _gestures = LabPanelGestureCoordinator(
    stateMachine: _sm,
    onProgressChanged: _publish,
    onAction: _runAction,
    stopAnimation: _stopCurrentAnimation,
    viewportHeight: () => _lastViewportHeight,
    gridScrollController: () => _gridScrollController,
  );

  /// 面板展开进度的**连续**通道：拖拽/动画每帧只改它，不走 setState。
  /// 订阅方（AppBar 折叠、主内容位移、面板高度、面板内部变换、把手）各自
  /// ValueListenableBuilder，重建范围收敛到几个包装 widget；demo 网格与面板
  /// 列表实例在 build 里只造一次，靠 widget identity 短路，子树完全不重建。
  final ValueNotifier<double> _progressNotifier = ValueNotifier<double>(0.0);

  /// 状态机的**离散**通道：只有 state 真的换了才 setState（影响可交互性、
  /// 可滚动性、返回键拦截这些非每帧变化的东西）。
  LabPullPanelState _publishedState = LabPullPanelState.collapsed;

  // ── 顶部搜索框 ──
  // 布局参考（美团首页搜索条）：胶囊输入框 + 右端内嵌「搜索」按钮；
  // 颜色不参考，全部走主题 token。输入即过滤 demo 网格（标题 / 描述 / slug）。
  // 第 3 轮反馈：顶部不再有「Lab」title 行 —— 搜索条本身就是 AppBar 的
  // toolbar；被 push 打开时 automaticallyImplyLeading 仍给出返回箭头。
  static const double _kSearchBarHeight = 48;
  static const double _kSearchPillHeight = 36;

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: kLabPanelAnimationDuration,
    )..addStatusListener(_onAnimationStatusChanged);
    // demos 在 main.dart bootstrapLab() 同步注册完成、早于本页构建，
    // 缓存一次即可，避免面板拖拽每帧 setState 时 getAll().toList() 重新分配。
    //
    // 别名去重：demoRegistry.register(demo, key: alias) 会让同一 demo
    // 实例在 _bySlug 里出现多次（key 不同、value 同），getAll() 返回全部
    // 条目用于路由 / URL 生成 — UI 渲染需按 demo 实例 distinct，否则别名
    // 会在 lab 列表里重复显示多张相同卡片（如 rive-demo 的 main +
    // rive-pendulum + rive-data-bind + demo-lab 4 个 slug 指向同一实例）。
    // 按 entries 顺序保留首个 slug = 注册时最先写的主 slug。
    final seen = <DemoPage>{};
    // 按 excludeGames 过滤游戏，再按 demo 实例去重（保留注册时首个 slug）。
    final all = demoRegistry.getAll();
    _demos = (widget.excludeGames
            ? all.where((e) => e.value.type != DemoType.game)
            : all)
        .where((e) => seen.add(e.value))
        .toList();
    if (kLabPanelPerfDebug && kDebugMode) {
      SchedulerBinding.instance.addTimingsCallback(_timingsCallback);
    }
    // 订阅面板进度：进度 > 0 即通知主壳把浮层快捷底栏隐去，
    // 避免 Lab 面板铺满 IndexedStack 区域后被底栏遮挡。
    _progressNotifier.addListener(_syncBottomBarVisibility);
    _syncBottomBarVisibility();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 覆盖 initState 的那次同步；被 deactivate 后重新插回树时也会走到这里，
    // 保证底栏隐匿请求与面板进度重新对齐。
    _syncBottomBarVisibility();
  }

  @override
  void deactivate() {
    // 底栏隐匿请求的撤销不能放 dispose：dispose 期 riverpod 已禁用 ref，
    // 运行时抛 "Cannot use ref after the widget was disposed"（IndexedStack
    // 常驻页面掩盖了它，widget 测试整树卸载时必现）。deactivate 期 ref 仍可用。
    ref.read(bottomBarVisibilityProvider.notifier).setHidden(null);
    super.deactivate();
  }

  void _syncBottomBarVisibility() {
    final hide = _progress > LabPullPanelMetrics.collapsedEpsilon;
    // 隐匿请求按 nav id 记名：只有本页是选中页时主壳才生效。
    ref
        .read(bottomBarVisibilityProvider.notifier)
        .setHidden(hide ? kLabNavId : null);
  }

  double get _progress => _sm.progress;
  bool get _panelConsumesBack =>
      _progress > LabPullPanelMetrics.collapsedEpsilon ||
      _sm.state == LabPullPanelState.settling;

  /// 状态机变更后统一从这里出口：连续量走 notifier，离散量才 setState。
  /// 所有原先「改完 _sm 就 setState(() {})」的位置一律换成本方法。
  void _publish() {
    if (!mounted) return;
    _progressNotifier.value = _sm.progress;
    if (_publishedState != _sm.state) {
      _publishedState = _sm.state;
      setState(() {});
    }
  }

  @override
  void dispose() {
    if (kLabPanelPerfDebug && kDebugMode) {
      SchedulerBinding.instance.removeTimingsCallback(_timingsCallback);
    }
    _progressNotifier.removeListener(_syncBottomBarVisibility);
    // 底栏隐匿请求的撤销已移到 deactivate()（dispose 期 riverpod 已禁用 ref）。
    _progressAnim?.removeListener(_onAnimTick);
    _anim.dispose();
    _gridScrollController.dispose();
    _panelScrollController.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    _progressNotifier.dispose();
    super.dispose();
  }

  void _onFrameTimings(List<FrameTiming> timings) {
    if (!kLabPanelPerfDebug || !mounted) return;

    for (final timing in timings) {
      final buildMs = timing.buildDuration.inMicroseconds / 1000.0;
      final rasterMs = timing.rasterDuration.inMicroseconds / 1000.0;
      if (buildMs <= 8.0 && rasterMs <= 8.0) continue;
      labPerfLog(
        'slow frame build=${buildMs.toStringAsFixed(1)}ms '
        'raster=${rasterMs.toStringAsFixed(1)}ms '
        'progress=${_progress.toStringAsFixed(3)} '
        'state=${_sm.state.name} '
        'animating=${_anim.isAnimating}',
      );
    }
  }

  void _stopCurrentAnimation({bool settleToTarget = false}) {
    final target = _pendingAnimationTarget;
    if (_anim.isAnimating) {
      _anim.stop();
    }
    _progressAnim?.removeListener(_onAnimTick);
    _progressAnim = null;
    if (settleToTarget && target != null) {
      _sm.onAnimationCompleted(target);
    } else {
      _sm.syncProgress(_progress);
    }
    _pendingAnimationTarget = null;
  }

  void _animateTo(double target) {
    _stopCurrentAnimation();
    _pendingAnimationTarget = target;
    _sm.onAnimationStarted();
    labPerfLog(
      'animateTo target=${target.toStringAsFixed(3)} from=${_progress.toStringAsFixed(3)}',
    );

    _progressAnim = Tween<double>(begin: _progress, end: target).animate(
      CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic),
    )..addListener(_onAnimTick);

    _publish();
    _anim.forward(from: 0.0);
  }

  void _onAnimTick() {
    final animation = _progressAnim;
    if (animation == null) return;
    _sm.syncProgress(animation.value);
    _publish();
  }

  void _onAnimationStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed) {
      // 动画被中断（如新拖拽开始），保持当前状态由下一次手势接管
      labPerfLog(
        'animation dismissed pendingTarget=$_pendingAnimationTarget '
        'state=${_sm.state.name}',
      );
      return;
    }
    if (status != AnimationStatus.completed) return;
    final target = _pendingAnimationTarget;
    if (target == null) return;

    _progressAnim?.removeListener(_onAnimTick);
    _progressAnim = null;
    _pendingAnimationTarget = null;
    _sm.onAnimationCompleted(target);
    labPerfLog(
      'animation completed target=${target.toStringAsFixed(3)} state=${_sm.state.name}',
    );
    _publish();
  }

  void _runAction(LabPullPanelAction action) {
    switch (action.type) {
      case LabPullPanelActionType.none:
        _publish();
      case LabPullPanelActionType.animateTo:
        _animateTo(action.targetProgress!);
    }
  }

  void _collapsePanel() {
    if (!_panelConsumesBack) return;
    _animateTo(0.0);
  }

  // 手势相关的所有转换逻辑已搬到 LabPanelGestureCoordinator
  // （lab_page/panel_gesture.dart）：指针流、滚动通知、把手拖拽三路输入
  // 统一在那里落到状态机，本 State 只保留动画驱动与页面组装。

  void _openDemoPage(BuildContext context, DemoPage demo) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => DemoDetailPage(demo: demo)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final demos = _demos;
    final theme = Theme.of(context);
    final panelColors = LabPanelColors.resolve(
      theme.colorScheme,
      brightness: theme.brightness,
    );
    // 下面三块是「重活」：主内容网格、面板背景、面板内容。
    // 它们在一次 build 里各造一个实例，随后每帧的 ValueListenableBuilder 都把
    // **同一个实例**传下去 —— Element.update 遇到 identical(newWidget, oldWidget)
    // 直接短路，子树不进 build。这是"拖拽不再整页重建"的关键。
    final filteredDemos = _filterDemos(demos, _searchQuery);
    final mainContent = RepaintBoundary(
      child: demos.isEmpty
          ? _buildEmptyState(theme)
          : filteredDemos.isEmpty
          ? _buildNoResultState(theme)
          : _buildDemoGrid(filteredDemos),
    );

    final panelBackground = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            panelColors.gradientTop,
            panelColors.gradientMiddle,
            panelColors.gradientBottom,
          ],
        ),
      ),
    );

    return PopScope(
      canPop: !_panelConsumesBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _collapsePanel();
        }
      },
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(_kSearchBarHeight),
          child: RepaintBoundary(
            child: ValueListenableBuilder<double>(
              valueListenable: _progressNotifier,
              builder: (context, progress, child) {
                final reveal = (1.0 - progress).clamp(0.0, 1.0);
                return ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: reveal,
                    child: IgnorePointer(
                      ignoring: reveal <= 0.0,
                      child: Opacity(opacity: reveal, child: child),
                    ),
                  ),
                );
              },
              child: AppBar(
                toolbarHeight: _kSearchBarHeight,
                automaticallyImplyLeading: navCanPop(context),
                titleSpacing: 0,
                centerTitle: false,
                title: _LabSearchBar(
                  controller: _searchController,
                  focusNode: _searchFocus,
                  query: _searchQuery,
                  pillHeight: _kSearchPillHeight,
                  onChanged: _onSearchChanged,
                  onSearch: _commitSearch,
                ),
              ),
            ),
          ),
        ),
        body: Listener(
          onPointerDown: _gestures.handlePointerDown,
          onPointerMove: _gestures.handlePointerMove,
          onPointerUp: _gestures.handlePointerUp,
          onPointerCancel: _gestures.handlePointerCancel,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fullHeight = constraints.maxHeight;
              _lastViewportHeight = fullHeight;

              // 主内容层与面板内容层各自只造一次；下面的 VLB 每帧只重建
              // Stack / Transform / Positioned 这几个轻量包装。
              final mainLayer = IgnorePointer(
                ignoring: !_sm.mainContentInteractive,
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    return _gestures.handleScrollNotification(notification);
                  },
                  child: mainContent,
                ),
              );

              final panelContent = LabPanelContent(
                scrollController: _panelScrollController,
                demos: demos,
                panelColors: panelColors,
                scrollable: _sm.panelScrollable,
                progress: _progressNotifier,
                showCloseCue: _sm.showCloseCue,
                onHandleDragStart: _gestures.handleHandleDragStart,
                onHandleDragUpdate: _gestures.handleHandleDragUpdate,
                onHandleDragEnd: _gestures.handleHandleDragEnd,
                onDemoTap: (demo) => _openDemoPage(context, demo),
              );

              return ValueListenableBuilder<double>(
                valueListenable: _progressNotifier,
                builder: (context, progress, _) {
                  final mainPush =
                      fullHeight * LabPullPanelMetrics.mainPushRatio * progress;
                  return Stack(
                    children: [
                      Transform.translate(
                        offset: Offset(0, mainPush),
                        child: mainLayer,
                      ),
                      // 面板高度必须真的随 progress 收缩（把手要跟着上边缘走），
                      // 所以这里保持 Positioned + height，不能改成 Align 裁剪。
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: fullHeight * progress,
                        child: ClipRect(
                          child: Stack(
                            children: [
                              Positioned.fill(child: panelBackground),
                              panelContent,
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.science_outlined,
            size: 64,
            color: theme.colorScheme.outline,
          ),
          const SizedBox(height: 16),
          Text(
            '还没有可用的 demo',
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '请先在 main.dart 的 bootstrapLab() 里注册',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDemoGrid(List<MapEntry<String, DemoPage>> demos) {
    return DemoScrollRevealGrid(
      demos: demos,
      controller: _gridScrollController,
      onDemoTap: (demo) => _openDemoPage(context, demo),
      physics: _sm.mainContentInteractive
          ? const BouncingScrollPhysics()
          : const NeverScrollableScrollPhysics(),
    );
  }

  // ── 搜索 ──

  /// 按 标题 / 描述 / slug 不区分大小写过滤；空串返回原列表（不重建）。
  List<MapEntry<String, DemoPage>> _filterDemos(
    List<MapEntry<String, DemoPage>> demos,
    String raw,
  ) {
    final q = raw.trim().toLowerCase();
    if (q.isEmpty) return demos;
    return demos.where((e) {
      final d = e.value;
      return d.title.toLowerCase().contains(q) ||
          d.description.toLowerCase().contains(q) ||
          e.key.toLowerCase().contains(q);
    }).toList();
  }

  void _onSearchChanged(String value) {
    setState(() => _searchQuery = value);
    // 结果集收缩后视口可能落在已不存在的范围，回到顶部对准最新结果。
    if (_gridScrollController.hasClients) {
      _gridScrollController.jumpTo(0);
    }
  }

  /// 「搜索」按钮 / 键盘搜索键：收起键盘（过滤是即时的，无需二次触发）。
  void _commitSearch() {
    _searchFocus.unfocus();
  }

  Widget _buildNoResultState(ThemeData theme) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.search_off_rounded,
            size: 64,
            color: theme.colorScheme.outline,
          ),
          const SizedBox(height: 16),
          Text(
            '没有匹配「${_searchQuery.trim()}」的 demo',
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '换个关键词试试（标题 / 描述 / slug）',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶部搜索条 —— 布局参考美团首页搜索胶囊（只取结构，不取配色）：
/// 一条圆角胶囊，左端搜索图标 + 输入区，右端内嵌「搜索」按钮。
/// 颜色走主题 token：中性浅底 + 细描边，强调由右侧主色按钮承载。
class _LabSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String query;
  final double pillHeight;
  final ValueChanged<String> onChanged;
  final VoidCallback onSearch;

  const _LabSearchBar({
    required this.controller,
    required this.focusNode,
    required this.query,
    required this.pillHeight,
    required this.onChanged,
    required this.onSearch,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasText = query.trim().isNotEmpty;

    return Container(
      height: pillHeight + 12,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Container(
        height: pillHeight,
        padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
        decoration: BoxDecoration(
          color: cs.onSurface.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(pillHeight / 2),
          border: Border.all(color: cs.onSurface.withValues(alpha: 0.12)),
        ),
        child: Row(
          children: [
            Icon(Icons.search_rounded, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                onChanged: onChanged,
                onSubmitted: (_) => onSearch(),
                textInputAction: TextInputAction.search,
                textAlignVertical: TextAlignVertical.center,
                style: Theme.of(context).textTheme.bodyMedium,
                decoration: const InputDecoration.collapsed(
                  hintText: '搜索 demo',
                ),
              ),
            ),
            if (hasText)
              IconButton(
                icon: Icon(Icons.cancel_rounded,
                    size: 18, color: cs.onSurfaceVariant),
                tooltip: '清空',
                // 胶囊只有 36 高：显式收小点击区，避免默认 40+ 目标高度
                // 在 Row 里撑爆产生纵向溢出条纹。
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
              ),
            const SizedBox(width: 4),
            FilledButton(
              onPressed: onSearch,
              style: FilledButton.styleFrom(
                minimumSize: const Size(52, 28),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: const StadiumBorder(),
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
                elevation: 0,
              ),
              child: const Text('搜索'),
            ),
          ],
        ),
      ),
    );
  }
}
