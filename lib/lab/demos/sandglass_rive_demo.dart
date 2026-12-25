import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rive/rive.dart' as rive;
import 'package:sensors_plus/sensors_plus.dart';

import '../lab_container.dart';
import 'sandglass_rive_demo_gravity.dart';

/// 沙漏倒计时 Lab Demo
///
/// 进入后由 Rive 全屏提供整页画面（卡牌、控制面板、流沙与倒计时生命周期
/// 都在 .riv 内），Flutter 侧只做宿主的传感器向量写入：加速度计的平面分量
/// 经低通滤波后写入 ViewModel 的 `gravityX` / `gravityY`，沙图脚本把它镜像成
/// `gravityDeg` / `gravityMag`。模长直接作为自然流速的节流；手机正立时
/// 平面向量为 (0, 1)，即标准的上→下流沙。
class SandglassRiveDemo extends DemoPage {
  @override
  String get title => '沙漏倒计时';

  @override
  String get slug => 'sandglass-rive';

  @override
  String get iconAsset => '56-sandglass';

  @override
  String get description => 'Rive 全屏流沙倒计时 · 传感器方向 + 模长驱动';

  @override
  bool get preferFullScreen => true;

  @override
  IconData? get navIcon => Icons.hourglass_bottom;

  @override
  Widget buildPage(BuildContext context) => const _SandglassPage();
}

class _SandglassPage extends StatefulWidget {
  const _SandglassPage();

  @override
  State<_SandglassPage> createState() => _SandglassPageState();
}

class _SandglassPageState extends State<_SandglassPage>
    with WidgetsBindingObserver {
  static const String _asset = 'assets/rive/sandglass/sand-fill.riv';

  /// 与 AGENTS.md 中沙图脚本的约定一致：只写分量形式，极坐标由沙图镜像。
  static const String _keyGravityX = 'gravityX';
  static const String _keyGravityY = 'gravityY';

  /// 标准重力（m/s²），用于把传感器读数归一到 0...1 的模长。
  static const double _g = 9.80665;

  /// 两次写入之间的最小变化量，避免每帧都把相同的值推给沙图。
  static const double _epsilon = 0.005;

  /// 用 Flutter 渲染器：沙图的 Luau 脚本、数据绑定、文字与指针命中在它
  /// 上面端到端实测可用；Factory.rive 走原生纹理与额外的原生生图上下文，
  /// 本地无从验证。页面每帧只有四次 drawPath，Flutter 画布足够。
  late final rive.FileLoader _fileLoader = rive.FileLoader.fromAsset(
    _asset,
    riveFactory: rive.Factory.flutter,
  );

  StreamSubscription<AccelerometerEvent>? _sensorSub;
  rive.ViewModelInstanceNumber? _gravityX;
  rive.ViewModelInstanceNumber? _gravityY;

  double _filteredRight = 0;
  double _filteredDown = 0;
  double _writtenX = 0;
  double _writtenY = 0;
  bool _subsActive = false;
  bool _bindAttempted = false;
  bool _immersive = false;
  bool _portraitLocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _enterFullscreen();
    _subscribeSensor();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sensorSub?.cancel();
    _fileLoader.dispose();
    // 根 ViewModel 由 RiveWidgetBuilder 持有并 dispose，属性随根一起释放。
    _restoreSystemUi();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _unsubscribeSensor();
    } else if (state == AppLifecycleState.resumed && !_subsActive) {
      _subscribeSensor();
    }
  }

  Future<void> _enterFullscreen() async {
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      _immersive = true;
    } catch (_) {
      _immersive = false;
    }
    if (!mounted) return;
    try {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
      ]);
      _portraitLocked = true;
    } catch (_) {
      _portraitLocked = false;
    }
  }

  Future<void> _restoreSystemUi() async {
    if (_immersive) {
      try {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      } catch (_) {}
      _immersive = false;
    }
    if (_portraitLocked) {
      try {
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      } catch (_) {}
      _portraitLocked = false;
    }
  }

  void _subscribeSensor() {
    _sensorSub ??= accelerometerEventStream(
      samplingPeriod: SensorInterval.uiInterval,
    ).listen(
      _onAccelerometer,
      onError: (_) {},
      cancelOnError: false,
    );
    _subsActive = true;
  }

  void _unsubscribeSensor() {
    _sensorSub?.cancel();
    _sensorSub = null;
    _subsActive = false;
  }

  /// 把传感器读数转成“屏幕向右 / 屏幕向下”的重力分量。
  ///
  /// Android 的加速度计返回支撑力（手机正立时 y≈+g，右侧压下时 x<0）；
  /// iOS 返回重力本身，符号相反。只写平面向量，模长与方向都由沙图脚本
  /// 从这两个分量推导，避免宿主与脚本各自镜像同一份状态互相打架。
  void _onAccelerometer(AccelerometerEvent event) {
    if (!event.x.isFinite || !event.y.isFinite) return;

    final double right;
    final double down;
    if (Platform.isIOS) {
      right = event.x / _g;
      down = -event.y / _g;
    } else {
      right = -event.x / _g;
      down = event.y / _g;
    }

    final vector = sandgravityVector(
      right: right,
      down: down,
      previousRight: _filteredRight,
      previousDown: _filteredDown,
    );
    final x = vector[0];
    final y = vector[1];
    _filteredRight = x;
    _filteredDown = y;

    if ((x - _writtenX).abs() < _epsilon &&
        (y - _writtenY).abs() < _epsilon) {
      return;
    }
    _writtenX = x;
    _writtenY = y;
    _gravityX?.value = x;
    _gravityY?.value = y;
  }

  void _bind(rive.RiveLoaded state) {
    if (_bindAttempted) return;
    _bindAttempted = true;
    try {
      final vmi = state.viewModelInstance;
      if (vmi == null) return;
      _gravityX = vmi.number(_keyGravityX);
      _gravityY = vmi.number(_keyGravityY);
      // 调试手柄默认关闭；非调试模式下磁盘不可见也不接收指针。
      vmi.boolean('debugMode')?.value = false;
      _gravityX?.value = _writtenX;
      _gravityY?.value = _writtenY;
    } catch (_) {
      _gravityX = null;
      _gravityY = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: rive.RiveWidgetBuilder(
        fileLoader: _fileLoader,
        dataBind: rive.DataBind.auto(),
        builder: (context, state) {
          if (state is rive.RiveLoaded && !_bindAttempted) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _bind(state));
          }
          return switch (state) {
            rive.RiveLoading() => Center(
                child: CircularProgressIndicator(
                  color: theme.colorScheme.primary,
                ),
              ),
            rive.RiveFailed() => Center(
                child: Text(
                  '沙漏加载失败：${state.error}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            rive.RiveLoaded() => rive.RiveWidget(
                controller: state.controller,
                fit: rive.Fit.contain,
                // 默认 opaque 让整张画面的指针事件都交给沙图脚本（包括空白玻璃）。
              ),
          };
        },
      ),
    );
  }
}

void registerSandglassRiveDemo() {
  demoRegistry.register(SandglassRiveDemo());
}
