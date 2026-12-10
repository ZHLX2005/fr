// Layer 5: SwipeRevealShell —— 左右滑基础设施容器。
//
// 来源：lib/screens/ai/ai_container.dart 的 AI 助手外壳（第 12 轮反馈后）。
// 抽取时把「业务」全部留在原地，只带走可复用的交互与视觉：
//
//   · 主卡右滑拉出左侧栏、展开态左滑推回（拖动 1:1 跟手）
//   · 方向闸门：收起态只认右滑、展开态只认左滑
//   · 横向占优闸门：斜滑 / 竖滑交给内容自己的滚动识别器
//   · 拖动期冻结主卡（停惯性滚动 + AbsorbPointer），松手解冻
//   · 松手按甩动速度或位置过半归位
//   · 主卡位移 / 单侧圆角 / 双层投影；侧栏缩放 + 渐显
//
// 不负责：Navigator、回退栈、业务选中态、底部导航。宿主通过
// [SwipeRevealShellController] 或 builder 里的 controller 决定开合。
//
// 落点说明：这是跨域基础设施件，按 Eb01/Eb02 放在
// lib/core/ui/global/swipe_shell/；消费方是 AI 助手外壳
// （lib/screens/ai/ai_container.dart）与浏览器原型台
// （lib/dev/ui_lab/prototypes/swipe_shell/）。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'swipe_reveal_style.dart';

/// 外壳开合控制器。
///
/// 一个外壳一个控制器；不需要从外部驱动时可以不传，外壳会自己建一个并只把
/// 它交给 builder。控制器只发布「开 / 合」离散状态，拖动进度由外壳内部逐帧
/// 消费，不通过它广播（避免每帧重建宿主）。
class SwipeRevealShellController extends ChangeNotifier {
  _SwipeRevealShellState? _state;
  bool _openWhenDetached = false;

  /// 当前是否展开。未挂载到外壳时返回最近一次请求的状态。
  bool get isOpen => _state?._open ?? _openWhenDetached;

  /// 当前进度（0 = 全合，1 = 全开）。未挂载时按开合状态给 0 / 1。
  double get progress => _state?._progress.value ?? (_openWhenDetached ? 1 : 0);

  /// 展开。
  void open() => _setOpen(true);

  /// 收起。
  void close() => _setOpen(false);

  /// 切换开合。
  void toggle() => _setOpen(!isOpen);

  /// 当前这一轮归位动画完成的 future（宿主做「收起后再切页」之类的时序用）。
  ///
  /// 未挂载或已落定时立即完成。拖动中返回的 future 在本次松手归位后完成；
  /// 中途再次开合会让它提前完成（以最新一次归位为准）。
  Future<void> get settle => _state?._settleFuture ?? Future<void>.value();

  /// 测试钩子：直接写动画进度（裸 value，拖动中间态渲染用）。
  ///
  /// 不做 @visibleForTesting：宿主的测试钩子（如 AI 外壳的
  /// `HomePageState.testSetControllerValue`）需要转调它，跨库会被 lint 拦。
  void debugSetProgress(double value) => _state?._progress.value = value;

  /// 测试钩子：补间到全开（不等落定；需要时序时配合 [settle]）。
  void debugAnimateOpen() => open();

  void _setOpen(bool open) {
    final state = _state;
    if (state != null) {
      state._setOpen(open);
      return;
    }
    if (_openWhenDetached == open) return;
    _openWhenDetached = open;
    notifyListeners();
  }

  void _attach(_SwipeRevealShellState state) {
    _state = state;
  }

  void _detach(_SwipeRevealShellState state) {
    if (!identical(_state, state)) return;
    _openWhenDetached = state._open;
    _state = null;
  }

  void _notifyOpenChanged(bool open) {
    _openWhenDetached = open;
    notifyListeners();
  }
}

/// 侧栏 / 主卡的构建签名。controller 可直接用来开合。
typedef SwipeRevealBuilder =
    Widget Function(
      BuildContext context,
      SwipeRevealShellController controller,
    );

/// 左右滑外壳：下层侧栏 + 上层主卡。
///
/// 交互契约：
/// - 收起态：任意位置**右滑**拉出侧栏；左滑 / 竖滑不认。
/// - 展开态：任意位置**左滑**推回；点主卡也收起。
/// - 拖动进度用「按下 x → 当前全局 x」的总位移驱动，1:1 跟手。
/// - 松手速度 > [SwipeRevealStyle.flingVelocity] 按方向定档，否则按
///   [SwipeRevealStyle.openThreshold] 过半定档。
///
/// 布局契约：外壳会铺满父级；[mainBuilder] 必须能吃掉 tight 约束，
/// [sideBuilder] 拿到的是 `sideWidth × 高度` 的 tight 约束。
class SwipeRevealShell extends StatefulWidget {
  const SwipeRevealShell({
    super.key,
    required this.sideBuilder,
    required this.mainBuilder,
    this.controller,
    this.style = const SwipeRevealStyle(),
    this.initialOpen = false,
    this.onOpenChanged,
  });

  /// 下层侧栏（固定铺在左侧、不参与拖动）。
  final SwipeRevealBuilder sideBuilder;

  /// 上层主卡（随拖动整卡右移）。
  final SwipeRevealBuilder mainBuilder;

  /// 可选外部控制器；不传则外壳自建。
  final SwipeRevealShellController? controller;

  /// 视觉 / 手感参数。默认值 = 原型台定稿的标准（豆包式宽度分配、变浅、抬升阴影）。
  final SwipeRevealStyle style;

  /// 初始是否展开。
  final bool initialOpen;

  /// 开合状态变化回调（拖动定档、点按、程序化开合都会触发）。
  final ValueChanged<bool>? onOpenChanged;

  @override
  State<SwipeRevealShell> createState() => _SwipeRevealShellState();
}

class _SwipeRevealShellState extends State<SwipeRevealShell>
    with SingleTickerProviderStateMixin {
  /// 控制器允许的越界上限。style.maxOverscroll 在该范围内生效；
  /// 用固定 bounds 避免运行期改参数时重建 AnimationController。
  static const double _kControllerOverscroll = 0.08;

  late final bool _ownsController;
  late final SwipeRevealShellController _controller;
  late final AnimationController _progress;

  /// 拖动期间为 true：主卡仍横向跟手，但内部手势 / 滚动 / 点击锁住。
  final ValueNotifier<bool> _frozen = ValueNotifier<bool>(false);

  /// 主卡内容子树根：冻结时遍历其中的 Scrollable 停掉惯性滚动。
  final GlobalKey _mainKey = GlobalKey();

  /// 侧栏实际宽度（LayoutBuilder 每帧写回，拖动时读取）。
  double _sideWidth = 0;

  bool _open = false;

  /// 拖动跟手：起手瞬间的动画进度与手指全局 x。
  ///
  /// 必须用「当前全局 x − 起手全局 x」的总位移；不能用
  /// DragUpdateDetails.primaryDelta（那是本次增量，逐次累加只会走最后一步）。
  double _dragStartT = 0;
  double _dragStartX = 0;

  /// 本次归位动画的完成回调（[SwipeRevealShellController.settle] 的数据源）。
  Completer<void>? _settleCompleter;

  Future<void> get _settleFuture =>
      _settleCompleter?.future ?? Future<void>.value();

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? SwipeRevealShellController();
    _open = widget.initialOpen || _controller.isOpen;
    _progress = AnimationController(
      vsync: this,
      duration: widget.style.duration,
      lowerBound: -_kControllerOverscroll,
      upperBound: 1 + _kControllerOverscroll,
      value: _open ? 1 : 0,
    );
    _controller._attach(this);
  }

  @override
  void didUpdateWidget(covariant SwipeRevealShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    assert(
      oldWidget.controller == widget.controller,
      'SwipeRevealShell 不支持运行期替换 controller',
    );
    if (oldWidget.style.duration != widget.style.duration) {
      _progress.duration = widget.style.duration;
    }
  }

  @override
  void dispose() {
    _completeSettle();
    _controller._detach(this);
    if (_ownsController) _controller.dispose();
    _progress.dispose();
    _frozen.dispose();
    super.dispose();
  }

  /// 方向闸门：收起态只认右滑（+1），展开态只认左滑（-1）。
  double _dragDirection() => _open ? -1 : 1;

  void _onShellDragDown(DragDownDetails details) {
    // 基准点取按下位置：越过 touch slop 的那一小段也计入总位移。
    _dragStartX = details.globalPosition.dx;
  }

  void _onShellDragStart(DragStartDetails details) {
    _progress.stop();
    // 拖动打断上一轮归位：先让上一轮的 settle future 完成，再挂新一轮的。
    _completeSettle();
    _dragStartT = _progress.value;
    _freezeMain();
  }

  void _onShellDragUpdate(DragUpdateDetails details) {
    final dx = details.globalPosition.dx - _dragStartX;
    final width = _effectiveSideWidth;
    if (width <= 0) return;
    final raw = _dragStartT + dx / width;
    _progress.value = _applyOverscroll(raw);
  }

  void _onShellDragEnd(DragEndDetails details) {
    _unfreezeMain();
    final velocity = details.primaryVelocity ?? 0;
    final bool open;
    if (velocity.abs() > widget.style.flingVelocity) {
      open = velocity > 0;
    } else {
      open = _progress.value > widget.style.openThreshold;
    }
    _setOpen(open);
  }

  void _onShellDragCancel() {
    _unfreezeMain();
    _animateToOpenState();
  }

  void _setOpen(bool open) {
    if (!mounted) return;
    if (_open != open) {
      setState(() => _open = open);
      widget.onOpenChanged?.call(open);
      _controller._notifyOpenChanged(open);
    }
    _animateToOpenState();
  }

  void _animateToOpenState() {
    final completer = _settleCompleter ??= Completer<void>();
    _progress
        .animateTo(
          _open ? 1 : 0,
          duration: widget.style.duration,
          curve: widget.style.curve,
        )
        .whenCompleteOrCancel(() {
          // 被新的 animateTo 打断时，旧的 completer 已经换掉；只有仍是本轮才收尾。
          if (identical(_settleCompleter, completer)) {
            _settleCompleter = null;
            if (!completer.isCompleted) completer.complete();
          }
        });
  }

  void _completeSettle() {
    final completer = _settleCompleter;
    _settleCompleter = null;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  /// 越界阻尼：maxOverscroll == 0 时硬边界（原版行为）。
  double _applyOverscroll(double raw) {
    // 控制器 bounds 是固定的 ±_kControllerOverscroll；style 里的值不能超过它，
    // 否则 setValue 会触发 AnimationController 的 bounds 断言。
    final max = math.max(
      0.0,
      math.min(widget.style.maxOverscroll, _kControllerOverscroll),
    );
    final resistance = widget.style.overscrollResistance.clamp(0.0, 1.0);
    if (raw > 1) {
      if (max <= 0) return 1;
      return math.min(1 + max, 1 + (raw - 1) * resistance);
    }
    if (raw < 0) {
      if (max <= 0) return 0;
      return math.max(-max, raw * resistance);
    }
    return raw;
  }

  /// 侧栏宽度（对齐豆包的宽度分配顺序）：
  ///
  /// 1. 主卡永远至少保留 [SwipeRevealStyle.mainPeekWidth]（只露左上角菜单钮）；
  /// 2. 窗口变宽时先长侧栏，直到正常显示宽度 [SwipeRevealStyle.maxSideWidth]；
  /// 3. 侧栏到顶后，剩余空间才全部给主卡。
  ///
  /// 即 `clamp(width - peek, 0, maxSideWidth)`：窄屏侧栏吃满，宽屏侧栏固定。
  double _sideWidthFor(double width) {
    final peek = widget.style.mainPeekWidth;
    final available = peek > 0 ? width - peek : width;
    return available.clamp(0.0, widget.style.maxSideWidth);
  }

  double get _effectiveSideWidth {
    if (_sideWidth > 0) return _sideWidth;
    return _sideWidthFor(MediaQuery.sizeOf(context).width);
  }

  void _freezeMain() {
    _stopScrollBallistics(_mainKey);
    _frozen.value = true;
  }

  void _unfreezeMain() => _frozen.value = false;

  /// 把 [key] 所在子树里每个 Scrollable 的惯性滚动就地停住。
  ///
  /// `jumpTo(当前像素)` 走的是 `goIdle()` + 原像素写回：只取消滚动活动，
  /// 不产生位移。没有这一步时「甩完列表立刻横拖」列表会继续滑行。
  void _stopScrollBallistics(GlobalKey key) {
    final root = key.currentContext;
    if (root == null) return;

    void visit(Element element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        final position = (element.state as ScrollableState).position;
        if (position.hasPixels) position.jumpTo(position.pixels);
      }
      element.visitChildren(visit);
    }

    root.visitChildElements(visit);
  }

  /// 主卡内容。[tapToClose] = true 时，展开态点主卡收起。
  ///
  /// [interactive] = false 时主卡内部整体冻结：滚动、内部点击都不响应
  /// （展开态 / 拖动中都冻结），只留下外壳自己的「点主卡收起」。
  Widget _buildMainContent(
    BuildContext context, {
    required bool tapToClose,
    required bool interactive,
  }) {
    return GestureDetector(
      behavior: tapToClose && _open
          ? HitTestBehavior.opaque
          : HitTestBehavior.translucent,
      onTap: tapToClose && _open ? () => _setOpen(false) : null,
      child: ValueListenableBuilder<bool>(
        valueListenable: _frozen,
        builder: (context, frozen, child) =>
            AbsorbPointer(absorbing: frozen || !interactive, child: child),
        child: KeyedSubtree(
          key: _mainKey,
          child: SizedBox.expand(
            child: widget.mainBuilder(context, _controller),
          ),
        ),
      ),
    );
  }

  /// 卡片堆叠：侧栏在下层，主卡右移露出左缘。
  List<Widget> _buildPushLayers(
    BuildContext context,
    ColorScheme scheme,
    double sideWidth,
    double height,
  ) {
    return [
      // 同色底衬：侧栏四边等距收缩时露出的缝隙由它垫住。
      Positioned.fill(child: ColoredBox(color: scheme.surface)),
      // 侧栏：固定铺在下层、不参与拖动。渐显 + 向四周增大；
      // 动效套在 RepaintBoundary 外，只动合成参数，不重录光栅。
      Positioned(
        left: 0,
        top: 0,
        bottom: 0,
        width: sideWidth,
        child: AnimatedBuilder(
          animation: _progress,
          child: RepaintBoundary(
            child: SizedBox(
              width: sideWidth,
              height: height,
              child: widget.sideBuilder(context, _controller),
            ),
          ),
          builder: (context, child) {
            final t = _progress.value.clamp(0.0, 1.0);
            final inset = (1 - t) * (1 - t) * widget.style.sideInset;
            final sx = sideWidth > 0
                ? (1 - 2 * inset / sideWidth).clamp(0.0, 1.0)
                : 1.0;
            final sy = height > 0
                ? (1 - 2 * inset / height).clamp(0.0, 1.0)
                : 1.0;
            final opacity =
                (widget.style.sideMinOpacity +
                        (1 - widget.style.sideMinOpacity) * t)
                    .clamp(0.0, 1.0);
            // Opacity 套在 RepaintBoundary 外层：面板光栅只录一次，每帧只是
            // 合成层的 opacity + scale 变化，不重画面板内容。
            return IgnorePointer(
              // 收起态侧栏完全被主卡盖住；禁止命中，避免动画尾帧误触。
              ignoring: t <= 0.001,
              child: Opacity(
                opacity: opacity,
                child: Transform.scale(
                  scaleX: sx,
                  scaleY: sy,
                  alignment: Alignment.center,
                  child: child,
                ),
              ),
            );
          },
        ),
      ),
      // 主卡：整卡右移，露出下层侧栏；左侧圆角 + 向左投影。
      //
      // 性能结构（拖动 1:1 跟手时每帧只做合成 + 一次纯色填充）：
      // - 投影 / 卡面内容各自包一层 RepaintBoundary，光栅只生成一次；
      // - 模糊投影（blur 40）不再逐帧重画 —— 这是「掉帧」的主因；
      // - 每帧只改最外层 Transform（位移，合成层变换）与遮罩的实色 alpha
      //   （一次全屏圆角 fill，比 Opacity 的 saveLayer 便宜得多）；
      // - 各层都带稳定 Key：投影按 t>0 进出时，卡面元素的身份不变，
      //   不会因为 Stack children 下标位移而被迫重建、重录光栅。
      // - 主卡内容作为 AnimatedBuilder 的 child 只建一次，不进每帧重建。
      // - 主卡外层刻意**不包** RepaintBoundary：遮罩每帧都在变，包边界等于
      //   每帧上传一整张全屏纹理，反而更贵。
      Positioned.fill(
        child: AnimatedBuilder(
          animation: _progress,
          child: _buildMainContent(
            context,
            tapToClose: true,
            // 展开态整卡冻结：不滚动、不响应内部点击，避免误操作。
            interactive: !_open,
          ),
          builder: (context, child) {
            // 拖动段裸 value 1:1 跟手，不套曲线；曲线只用于补间。
            final raw = _progress.value;
            final t = raw.clamp(0.0, 1.0);
            // 负向越界不移动主卡（避免右侧露缝），正向越界保留阻尼。
            final translateT = raw < 0 ? 0.0 : raw;
            // 收起态 0（页面与屏幕齐平）；一开始拖动就固定为完整圆角，
            // 拖动过程中不再随进度变化（反馈：这个角不要变化）。
            final radiusValue = t <= 0 ? 0.0 : widget.style.mainRadius;
            final radius = BorderRadius.horizontal(
              left: Radius.circular(radiusValue),
            );
            final hasShadow =
                widget.style.shadowAlpha > 0 ||
                widget.style.shadowSecondaryAlpha > 0;
            // 投影只在 t>0 时出现（与旧行为一致：拖动一开始就固定、不渐显），
            // 不做逐帧 Opacity —— 全屏 saveLayer 是拖动掉帧的头号开销。
            final showShadow = hasShadow && t > 0;
            return Transform.translate(
              offset: Offset(sideWidth * translateT, 0),
              child: Stack(
                // 投影向主卡左侧溢出，不能被这层裁掉；屏幕边界由外层 Stack 裁。
                clipBehavior: Clip.none,
                children: [
                  // 1) 投影层：只画模糊阴影（无底色），光栅缓存一次。
                  if (showShadow)
                    Positioned.fill(
                      key: const Key('swipe-reveal-shadow-layer'),
                      child: RepaintBoundary(
                        child: DecoratedBox(
                          key: const Key('swipe-reveal-shadow'),
                          decoration: BoxDecoration(
                            borderRadius: radius,
                            boxShadow: [
                              BoxShadow(
                                color: scheme.shadow.withValues(
                                  alpha: widget.style.shadowAlpha,
                                ),
                                blurRadius: widget.style.shadowBlur,
                                offset: Offset(-widget.style.shadowOffset, 0),
                              ),
                              BoxShadow(
                                color: scheme.shadow.withValues(
                                  alpha: widget.style.shadowSecondaryAlpha,
                                ),
                                blurRadius: widget.style.shadowSecondaryBlur,
                                offset: Offset(
                                  -widget.style.shadowSecondaryOffset,
                                  0,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  // 2) 卡面 + 内容层：圆角裁剪、底色与内容一起缓存。
                  Positioned.fill(
                    key: const Key('swipe-reveal-card-layer'),
                    child: RepaintBoundary(
                      child: ClipRRect(
                        borderRadius: radius,
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: scheme.surface),
                          child: child,
                        ),
                      ),
                    ),
                  ),
                  // 3) 展开态主卡「变浅」：表面色盖在内容上。
                  //    刻意不包 RepaintBoundary、也不套 Opacity：
                  //    · 内容每帧都变（alpha 随进度），包边界只会多一次全屏纹理
                  //      上传，毫无缓存收益；
                  //    · 直接改实色 alpha 就是一次全屏圆角 fill，比 saveLayer 便宜；
                  //    卡面内容在下一层自己的 RepaintBoundary 里，不会被带着重画。
                  if (widget.style.mainVeilAlpha > 0 && t > 0)
                    Positioned.fill(
                      key: const Key('swipe-reveal-veil-layer'),
                      child: IgnorePointer(
                        child: DecoratedBox(
                          key: const Key('swipe-reveal-veil'),
                          decoration: BoxDecoration(
                            color: scheme.surface.withValues(
                              alpha: widget.style.mainVeilAlpha * t,
                            ),
                            borderRadius: radius,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final height = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : MediaQuery.sizeOf(context).height;
        // 侧栏宽度：主卡先保底 mainPeekWidth，其余空间先给侧栏、到 420 才停，
        // 再宽才轮到主卡（详见 _sideWidthFor）。
        final sideWidth = _sideWidthFor(width);
        _sideWidth = sideWidth;

        final layers = _buildPushLayers(context, scheme, sideWidth, height);

        return RawGestureDetector(
          behavior: HitTestBehavior.translucent,
          gestures: {
            _SwipeRevealDragRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  _SwipeRevealDragRecognizer
                >(
                  () => _SwipeRevealDragRecognizer(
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
          child: Stack(clipBehavior: Clip.hardEdge, children: layers),
        );
      },
    );
  }
}

/// 外侧滑手势识别器：收起态右滑展开、展开态左滑收起。
///
/// 两道闸门：
/// 1. 方向闸门：净位移朝 [direction] 方向越过 touch slop 才认领；反方向
///    （列表 Dismissible 的左滑删除、胶囊条回滚）一律不认。
/// 2. 横向占优闸门：累计横向位移必须压过累计纵向位移；斜滑 / 竖滑交给
///    内容自己的滚动识别器。
class _SwipeRevealDragRecognizer extends HorizontalDragGestureRecognizer {
  _SwipeRevealDragRecognizer({required this.direction, super.debugOwner}) {
    dragStartBehavior = DragStartBehavior.down;
    // 竞技场里只有本识别器时会在按下瞬间直接判赢；置 true 后必须先过闸门
    // 才会 onStart，避免「只是碰了一下」就冻结主卡。
    onlyAcceptDragOnThreshold = true;
  }

  /// 方向闸门：+1 = 只认右滑；-1 = 只认左滑。
  final double Function() direction;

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
    final slop = computeHitSlop(pointerDeviceKind, gestureSettings);
    final moved = globalDistanceMoved;
    if (direction() > 0 ? moved <= slop : moved >= -slop) return false;
    return _dx.abs() > _dy.abs();
  }
}
