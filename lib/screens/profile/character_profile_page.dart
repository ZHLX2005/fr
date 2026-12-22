import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:rive/rive.dart' as rive;

import '../../core/nav/nav_route.dart';
import '../../core/ui/global/nav/main.dart';
import 'douzi_affection.dart';

/// 小豆子桌宠面板的定位 key（widget 测试 / 探针用）。
const Key kDouziPetPanelKey = Key('douzi-pet-panel');

/// 小豆子抓起时的表情气泡 key（widget 测试 / 探针用）。
const Key kDouziPetMoodKey = Key('douzi-pet-mood');

/// 彩蛋页：整页只放小豆子人物 rive。
///
/// #107 起删减重排：文字 / 标题 / 六边形雷达图 / 故事阅读器 / 双页翻页
/// 全部移除，单页全屏只保留人物 rive（拖拽 / 表情交互原样保留）；
/// 导航换全局组件 AppNavBar.compact（悬浮小玻璃返回钮）。
class CharacterProfilePage extends StatefulWidget {
  const CharacterProfilePage({super.key});

  @override
  State<CharacterProfilePage> createState() => _CharacterProfilePageState();
}

class _CharacterProfilePageState extends State<CharacterProfilePage>
    with WidgetsBindingObserver {
  /// 延迟到真正绘制 Rive 面板时才创建；`dispose()` 不得反向触发创建
  /// （否则页面未加载完就被关闭时，会在 dispose 里去加载原生库）。
  rive.FileLoader? _douziFileLoader;

  rive.FileLoader get _douziLoader =>
      _douziFileLoader ??= rive.FileLoader.fromAsset(
        'assets/rive/douzi.riv',
        riveFactory: rive.Factory.flutter,
      );

  /// 好感度当日计数接线（盘 ↔ VM affection），生命周期收口见
  /// [didChangeAppLifecycleState] / [dispose]。
  final DouziAffectionBinder _affectionBinder = DouziAffectionBinder();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        _affectionBinder.saveToStore();
      case AppLifecycleState.resumed:
        _affectionBinder.resetIfNewDay();
      case AppLifecycleState.detached:
        break; // dispose 已兜底；detached 阶段不保证还能落盘
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // 先回存好感度（VM 仍存活），再释放 rive 文件
    _affectionBinder.dispose();
    _douziFileLoader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Color.alphaBlend(
        colorScheme.primary.withValues(alpha: 0.05),
        colorScheme.surface,
      ),
      body: Stack(
        children: [
          // 唯一内容：全屏人物 rive（拖动回弹 / 抓起表情 / VM held 原样保留）
          Positioned.fill(
            child: _DouziPetPanel(
              fileLoader: _douziLoader,
              onViewModel: _affectionBinder.attach,
            ),
          ),
          // 全局导航：compact 无 title 版（小玻璃返回钮悬浮在内容上）。
          // compact 组件本身无 navCanPop 闸门，按 A10 由调用方条件传 onBack。
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AppNavBar.compact(
              onBack: context.navCanPop
                  ? () => Navigator.maybePop(context)
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// 小豆子桌宠面板：按住可拖动，松手欠阻尼弹簧回锚（带过冲小跳）。
///
/// 拖拽跟手 + 按移动速度做倾斜与拉伸挤压（果冻感），抓起放大、放下回弹，
/// 同时亮起圆形柔光与气泡表情（Flutter 侧兜底反馈）。
/// 抓起/放下同步写 runtime 数据绑定的 VM 布尔属性 `held`（Douzi VM），
/// 驱动 `Douzi Behavior` 状态机的 Grab/Release 切换；VM 的 `Tap` trigger
/// 由 riv 内部点击行为自触发，Flutter 侧不参与。
///
/// 手势用 pan；页面已单页全屏化，无翻页容器参与手势竞技场，RiveWidget
/// 自身也不走手势竞技场，其内部 listener 的点击行为保持不变。
///
/// VM 清单（douzi.riv 12-22 实测 dump，rive_native 0.1.11）：
/// trigger Tap/poke/sneeze/wake，boolean held/headPress/headMove/moved6/
/// angry/asleep，number affection。`onViewModel` 把自动绑定的 VM 实例
/// 交给页面层（好感度持久化接线，见 [DouziAffectionBinder]）。
///
/// 已知边界：pan 无重入守卫——弹簧未收敛时再次抓起，会以当前飞行偏移为
/// 新基准续拖（视觉上偏移可叠加）；实测未复现异常，未做防御。
class _DouziPetPanel extends StatefulWidget {
  const _DouziPetPanel({required this.fileLoader, this.onViewModel});

  final rive.FileLoader fileLoader;

  /// 文件加载完成（VM 实例就绪）时回调；好感度接线用，可空。
  final void Function(rive.ViewModelInstance? vm)? onViewModel;

  @override
  State<_DouziPetPanel> createState() => _DouziPetPanelState();
}

class _DouziPetPanelState extends State<_DouziPetPanel>
    with TickerProviderStateMixin {
  /// 松手回锚弹簧：欠阻尼，回锚时过冲一段再弹回
  static final SpringDescription _returnSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 190,
    ratio: 0.52,
  );

  /// 回锚模拟值：1（拖拽位置）→ 0（锚点），过冲时为负值
  late final AnimationController _spring =
      AnimationController.unbounded(vsync: this)..addListener(_onSpringTick);

  /// 抓起程度 0..1：按下放大、放下回弹
  late final AnimationController _grab = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 130),
    value: 0,
  )..addListener(_onVisualTick);

  /// 面板尺寸（LayoutBuilder 写入），拖动范围按其一半夹紧
  Size _panelSize = Size.zero;

  /// runtime VM 布尔属性 `held`（Douzi VM），加载完成后绑定
  rive.ViewModelInstanceBoolean? _moodProp;

  Offset _offset = Offset.zero;
  Offset _releaseOffset = Offset.zero;
  double _tilt = 0;
  double _tiltAtRelease = 0;
  double _dragVx = 0;
  double _releaseVx = 0;
  bool _dragging = false;

  @override
  void dispose() {
    _spring.dispose();
    _grab.dispose();
    super.dispose();
  }

  void _onSpringTick() {
    final s = _spring.value;
    setState(() {
      _offset = _releaseOffset * s;
      _tilt = _tiltAtRelease * s;
    });
  }

  void _onVisualTick() {
    setState(() {});
  }

  void _onPanStart(DragStartDetails details) {
    _spring.stop();
    _dragging = true;
    _dragVx = 0;
    _releaseVx = 0;
    setState(() {
      _releaseOffset = _offset;
      _tiltAtRelease = _tilt;
    });
    _grab.forward();
    _setMood(true);
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (!_dragging || _panelSize == Size.zero) return;
    final halfW = math.max(0.0, _panelSize.width / 2);
    final halfH = math.max(0.0, _panelSize.height / 2);
    _dragVx = _dragVx * 0.7 + details.delta.dx * 0.3;
    setState(() {
      _offset = Offset(
        (_offset.dx + details.delta.dx).clamp(-halfW, halfW).toDouble(),
        (_offset.dy + details.delta.dy).clamp(-halfH, halfH).toDouble(),
      );
      _tilt = (_dragVx * 0.014).clamp(-0.26, 0.26).toDouble();
    });
  }

  void _onPanEnd(DragEndDetails details) => _release();

  void _onPanCancel() => _release();

  void _release() {
    if (!_dragging) return;
    _dragging = false;
    _releaseVx = _dragVx;
    _dragVx = 0;
    _setMood(false);
    _grab.reverse();
    setState(() {
      _releaseOffset = _offset;
      _tiltAtRelease = _tilt;
    });
    _spring
      ..reset()
      ..animateWith(SpringSimulation(_returnSpring, 1, 0, 0));
  }

  void _setMood(bool grabbed) {
    final prop = _moodProp;
    if (prop != null && prop.value != grabbed) {
      prop.value = grabbed;
    }
  }

  Matrix4 _petMatrix() {
    // 松手后速度沿回锚弹簧一起衰减，避免拖完残留拉伸
    final vx = _dragging ? _dragVx : _releaseVx * _spring.value;
    final stretchX = (vx.abs() * 0.012).clamp(0.0, 0.10).toDouble();
    final squashY = (vx.abs() * 0.008).clamp(0.0, 0.06).toDouble();
    final sx = 1 + 0.05 * _grab.value + stretchX;
    final sy = 1 - 0.03 * _grab.value - squashY;
    return Matrix4.identity()
      ..translateByDouble(_offset.dx, _offset.dy, 0, 1)
      ..rotateZ(_tilt)
      ..scaleByDouble(sx, sy, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final grab = _grab.value.clamp(0.0, 1.0).toDouble();
    return LayoutBuilder(
      builder: (context, constraints) {
        _panelSize = Size(constraints.maxWidth, constraints.maxHeight);
        return GestureDetector(
          key: kDouziPetPanelKey,
          behavior: HitTestBehavior.opaque,
          onPanStart: _onPanStart,
          onPanUpdate: _onPanUpdate,
          onPanEnd: _onPanEnd,
          onPanCancel: _onPanCancel,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 抓起时的柔光：Flutter 侧兜底反馈，与 runtime 输入解耦
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      radius: 0.85,
                      colors: [
                        colorScheme.primary.withValues(alpha: 0.18 * grab),
                        colorScheme.primary.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
              Transform(
                alignment: Alignment.center,
                transform: _petMatrix(),
                child: rive.RiveWidgetBuilder(
                  fileLoader: widget.fileLoader,
                  dataBind: rive.DataBind.auto(),
                  onLoaded: (state) {
                    _moodProp = state.viewModelInstance?.boolean('held');
                    widget.onViewModel?.call(state.viewModelInstance);
                  },
                  builder: (context, state) => switch (state) {
                    rive.RiveLoading() => const SizedBox.shrink(),
                    rive.RiveFailed() => const SizedBox.shrink(),
                    rive.RiveLoaded(:final controller) => rive.RiveWidget(
                      controller: controller,
                      fit: rive.Fit.contain,
                      hitTestBehavior: rive.RiveHitTestBehavior.opaque,
                    ),
                  },
                ),
              ),
              Positioned(
                top: 10,
                right: 10,
                child: IgnorePointer(
                  child: Opacity(
                    key: kDouziPetMoodKey,
                    opacity: grab,
                    child: Transform.translate(
                      offset: Offset(0, 6 * (1 - grab)),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer
                              .withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: colorScheme.primary.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.sentiment_very_satisfied_rounded,
                              size: 14,
                              color: colorScheme.onPrimaryContainer,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '嘿咻～',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    color: colorScheme.onPrimaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
