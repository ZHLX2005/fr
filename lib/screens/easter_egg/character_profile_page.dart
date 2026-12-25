import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:rive/rive.dart' as rive;

import '../../core/nav/nav_route.dart';
import '../../core/ui/global/button/main.dart';
import '../../core/ui/global/nav/main.dart';
import 'douzi_affection.dart';
import 'douzi_wardrobe.dart';

/// 小豆子桌宠面板的定位 key（widget 测试 / 探针用）。
const Key kDouziPetPanelKey = Key('douzi-pet-panel');

/// 小豆子抓起时的表情气泡 key（widget 测试 / 探针用）。
const Key kDouziPetMoodKey = Key('douzi-pet-mood');

/// 衣柜按钮 key（widget 测试 / 探针用）。
const Key kDouziWardrobeKey = Key('douzi-wardrobe');

/// fr 侧功能按钮（桌宠页左侧竖排栏）统一尺寸规格（#133 第 5 轮）。
///
/// 布局参考稿 `yuanbao_html_20261222`（手机画布 390×844 上限）：左侧布局区
/// 占宽 18%（≈70dp）、自 top 15% 起高 60%，功能钮在左侧区自上而下排。
/// 人物占位 0.5×0.5 居中（#113 [kDouziPetScale]），静止左缘在 W/4（390→97.5dp）。
/// 取值理由：
/// - 边长 48dp：Material 触摸目标最小规格（Android 48dp、iOS 44pt，取更严的
///   48 覆盖两端）；48 + 左留白 12 = 60 < 70，整颗钮落在 18% 左侧区内、
///   不越入人物占位区（60 < 97.5，静止不遮挡人物）。
/// - 图标 24dp：边长的 1/2，视觉居中、留白充足（BaseIconButton 默认规格）。
/// - 圆角 24dp（全圆）：glass 变体 `BorderRadius.circular(999)` 渲染即全圆，
///   半径恒等于边长/2 = [kDouziSideRailButtonSize]/2，无需单独常量。
/// - 间距 12dp：Material 相邻触摸目标建议 ≥8dp 间隔，取 12 更透气、更防误触。
/// - 左留白 12dp：贴左侧区左缘，与参考稿 left 区内边距观感一致。
/// - 顶 15%：参考稿左侧区 top=15% 画布高；实际取 max(15% 高, 安全区+导航
///   下沿 [kDouziSideRailNavClearance])，矮屏下保证首颗钮不压左上角返回钮。
const double kDouziSideRailButtonSize = 48;
const double kDouziSideRailButtonIconSize = 24;
const double kDouziSideRailGap = 12;
const double kDouziSideRailLeftInset = 12;
const double kDouziSideRailTopFraction = 0.15;

/// 左侧栏顶的导航让位（逻辑像素）：6（compact 导航 pad top）+ 32（返回钮高）
/// + 8（返回钮与首颗功能钮间距），保证矮屏下竖排栏不与左上返回钮重叠。
const double kDouziSideRailNavClearance = 46;

/// 彩蛋页：整页只放小豆子人物 rive。
///
/// #107 起删减重排：文字 / 标题 / 六边形雷达图 / 故事阅读器 / 双页翻页
/// 全部移除，单页全屏只保留人物 rive（拖拽 / 表情交互原样保留）；
/// 导航换全局组件 AppNavBar.compact（悬浮小玻璃返回钮）。
///
/// #117 加衣柜入口：左侧功能按钮区（#107 布局预留位）挂小玻璃钮。
/// #124 起自由搭配：三槽（衣服/帽饰/配饰）写 VM number `clothes` /
/// `hat` / `accessory`（rive 侧 Clothes Mix / Hat Mix / Access Mix 状态机
/// 层驱动 + Q 弹 + 星光）；旧 runtime riv 无新属性时停用，见 [DouziWardrobe]。
/// #140 r6：衣柜呈现整体转 rive 内托盘——点击入口只写 VM `wardrobeUI`
/// 切换托盘滑入/滑出，托盘色块由 rive 状态机 Listener 自写三槽，fr 挂
/// listener 镜像落盘；#124 的模态底栏面板已删（Flutter 侧无衣柜 UI）。
class CharacterProfilePage extends StatefulWidget {
  const CharacterProfilePage({super.key, this.onViewModel});

  /// 文件加载完成（VM 实例就绪）时回调，转发自 [_DouziPetPanel]；
  /// 好感度接线与测试用，可空。
  final void Function(rive.ViewModelInstance? vm)? onViewModel;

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

  /// 衣柜自由搭配接线（面板三区 → VM number `clothes`/`hat`/`accessory`）。
  /// 旧 riv 无新属性时停用（按钮灰置不可点，不报错）。
  final DouziWardrobe _wardrobe = DouziWardrobe();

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
    // 先回存好感度（VM 仍存活），再解除衣柜绑定，最后释放 rive 文件
    _affectionBinder.dispose();
    _wardrobe.dispose();
    _douziFileLoader?.dispose();
    super.dispose();
  }

  /// RiveWidgetBuilder onLoaded（VM 就绪）：接衣柜 + 接好感度 + 原转发。
  ///
  /// 衣柜先行（旧 riv 无三槽属性 → 停用态，setState 刷新按钮灰置）；
  /// 好感度接线恒定执行（#140 r6：互动加分依赖 binder 绑定 VM affection，
  /// 测试注入的 [CharacterProfilePage.onViewModel] 只做额外转发，不再
  /// 顶替好感度接线）。
  void _onVmReady(rive.ViewModelInstance? vm) {
    _wardrobe.attach(vm);
    _affectionBinder.attach(vm);
    if (mounted) setState(() {});
    widget.onViewModel?.call(vm);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Color.alphaBlend(
        colorScheme.primary.withValues(alpha: 0.05),
        colorScheme.surface,
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          // #133 第 5 轮：功能钮统一贴左、自上而下竖排。栏顶 = max(15% 高,
          // 安全区+导航让位)，矮屏下不与左上返回钮重叠。
          final safeTop = MediaQuery.of(context).padding.top;
          final railTop = math.max(
            constraints.maxHeight * kDouziSideRailTopFraction,
            safeTop + kDouziSideRailNavClearance,
          );
          return Stack(
            children: [
              // 唯一内容：全屏人物 rive（拖动回弹 / 抓起表情 / VM held 原样保留）
              Positioned.fill(
                child: _DouziPetPanel(
                  fileLoader: _douziLoader,
                  onViewModel: _onVmReady,
                  // #140 r6：互动好感加分（点击 +1 / 拖拽 +2，封顶 100）
                  onInteraction: _affectionBinder.addInteraction,
                ),
              ),
              // 左侧功能按钮栏（#107 左侧功能位，自上而下竖排）。
              // 旧 riv 无新属性时灰置停用（点击无效不报错）。
              Positioned(
                left: kDouziSideRailLeftInset,
                top: railTop,
                child: _DouziSideRail(
                  children: [_buildWardrobeButton()],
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
          );
        },
      ),
    );
  }

  /// 衣柜入口钮（左栏第一位）：#107 预留左侧功能位，玻璃圆钮。
  /// 旧 riv 无三槽属性时灰置停用（点击无效不报错），换带三槽属性的新 riv
  /// 后自动点亮；点击切换 rive 内托盘滑入/滑出（#140 r6：写 VM
  /// `wardrobeUI`，不再弹 Flutter 底部面板）。
  Widget _buildWardrobeButton() {
    return Opacity(
      opacity: _wardrobe.available ? 1.0 : 0.45,
      child: BaseIconButton(
        key: kDouziWardrobeKey,
        icon: Icons.checkroom_rounded,
        tooltip: '衣柜',
        size: kDouziSideRailButtonSize,
        iconSize: kDouziSideRailButtonIconSize,
        variant: BaseIconButtonVariant.glass,
        onTap: _wardrobe.available
            ? () => setState(_wardrobe.toggleTray)
            : null,
      ),
    );
  }
}

/// fr 侧功能按钮左栏：左侧自上而下竖排（#133 第 5 轮）。
///
/// 尺寸 / 间距参数见顶部 `kDouziSideRail*` 常量。栏高随内容（mainAxisSize.min），
/// 整栏由 [CharacterProfilePage] 用 `Positioned` 贴到左上（顶 [kDouziSideRailTopFraction]
/// 画布高、左留白 [kDouziSideRailLeftInset]），与参考稿「左侧区」对齐。
class _DouziSideRail extends StatelessWidget {
  const _DouziSideRail({required this.children});

  /// 竖排的按钮（自上而下）；调用方保证顺序。
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: kDouziSideRailGap),
          children[i],
        ],
      ],
    );
  }
}

/// 小豆子桌宠面板：按住可拖动，松手欠阻尼弹簧回锚（带过冲小跳）。
///
/// #113：人物占位从全屏减半为居中 0.5×0.5（[kDouziPetScale]），拖拽/回弹/
/// 表情/睡眠链交互原样保留；拖动夹紧仍按整块面板（人物中心不越界）。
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
/// r18 交互修复：
/// - **单击=鼓掌（tap→Tap 不再被拖拽脸盖掉）**：0.1.11 下 riv 的按下
///   listener 是电平触发——指针按住的每一帧 advance 都把 `held` 重写为
///   true，松手（up）才写 false，所以单击期间 held 全程为真、fr 侧无法
///   用同步/帧末写入抢赢。真凶是「拖拽脸混进单击」：旧版 held=true 即刻
///   进抓取脸，单击必然闪出拖拽脸+松手分档脸，把鼓掌盖掉。修复在状态机
///   原生物：Held 层加 Pend 门闩（held 持续 ≥15 帧=250ms 才进抓取脸，
///   真实单击 60-250ms 内松手→up 清 held→门闩放行不出脸；按住不动
///   >250ms 仍出抓取脸，语义合理）。fr 侧 [_DouziPetPanelState._panActive]
///   期间照常写 held， [_DouziPetPanelState._release] 松手复位；另在
///   post-frame 兜底拨 held=false（防 up listener 缺席的极端情形）。
/// - **r22（#116）单击不再进拖动态**：#107 单页化删掉翻页容器后，本面板
///   GestureDetector 的 pan 识别器成了手势竞技场唯一成员——Flutter 对
///   唯一成员是「按下即判胜」，于是单击也触发 [onPanStart]（写 held=true
///   + 抓起柔光 + 嘿咻气泡），真机上手指微位移还会真的拖动人物几像素，
///   表现即「单击进拖动态」。修复：补 [onTap] 空实现让 Tap 识别器进竞技
///   场竞争——无位移的按下在 up 时判给 tap（pan 不启动）；位移越过 slop
///   才由 pan 接管。riv 的 Tap trigger 由其内部 click listener 自触发，
///   与这里的 Flutter tap 竞争者互不影响。
/// - **r23（#119）单击仍然进拖动态**：r22 只恢复了竞技场竞争，但 onPanStart
///   有**两条**触发路径，单击的手指滚动都能走到（纯框架探针实测）：
///   (a) pan 自认领——pan slop 按**累计路径**算（真机 FlutterView 把
///   ViewConfiguration.getScaledTouchSlop() 喂进 DeviceGestureSettings，
///   panSlop≈16dp；测试环境 kPanSlop=36px），来回滚动累计就过线；
///   (b) Tap 自退——Tap 识别器在净位移 > touchSlop（真机≈8dp，测试 18px）
///   时自我否决，pan 成了竞技场唯一成员，按「默认判胜」拿下手势。
///   r23 把「进拖动态」从 onPanStart 挪到净位移（落点 → 当前位置）
///   ≥ [_DouziPetPanelState._kDragNetSlop] 之后：单击滚回原点净位移≈0，
///   真实拖拽必然持续远离落点。24 > 18/16，两条路径都盖得住。
/// - **r24（#123）滑动点按仍进拖动态**：模拟器（emulator-5554 探针日志）
///   实测两类残留路径——(a) 真机「普通点击」的手指在玻璃上常见 24-36
///   逻辑 px（≈4-6mm）滑移，r23 的纯位移门槛照样放行（实测 ENTER-DRAG
///   + 嘿咻气泡 + 柔光，松手才回弹）；(b) riv 的 Grab listener（dragStart）
///   在 ≤2 逻辑 px 的微动上就触发，把 held 写 true 一帧——post-frame
///   兜底只能保证下一帧复位，那一帧已被状态机看见。修复双管齐下：
///   (a) 拖拽门槛改双 lane——净位移 ≥24 **且按压 ≥220ms**（点按保护窗，
///   点按类交互 100-200ms 内必抬手）走常规 lane，净位移一步 ≥48（≈7.6mm，
///   任何点按都到不了）走即时 lane 保住快速甩拽；(b) held 压制提前到
///   同步——父 Listener 与 riv listener 同事件分发、顺序靠后（[_squashHeld]），
///   状态机 advance 前 held 已复位，Pend 门闩一帧都攒不到。见
///   [_DouziPetPanelState._dragGatePassed]。
/// - **空闲睡眠链**：静止 12s 写 VM `drowse`（犯困 zzz），再 30s 写
///   `asleep`（躺下睡死）；任何交互（按下/拖动/回前台）先唤醒再重置计时。
///   12-22 旧 riv 无 `drowse` 属性，取到 null 时整条链停用（旧行为不变）。
///   `Tap` 仍由 riv 内部点击行为自触发（0.1.11 实测照常工作），Flutter
///   侧不重复发——重复发会把单击变成 DblTap 惊跳。
///
/// VM 清单（douzi.riv 12-24 实测 dump，rive_native 0.1.11，19 属性）：
/// trigger Tap/poke/sneeze/wake/tourStart，boolean held/headPress/headMove/
/// moved6/angry/asleep/drowse/tour/wardrobeUI，number affection/outfit/
/// clothes/hat/accessory。`onViewModel` 把自动绑定的 VM 实例交给页面层
/// （好感度持久化接线见 [DouziAffectionBinder]，衣柜三槽 + wardrobeUI
/// 见 [DouziWardrobe]）。
///
/// 已知边界：pan 无重入守卫——弹簧未收敛时再次抓起，会以当前飞行偏移为
/// 新基准续拖（视觉上偏移可叠加）；实测未复现异常，未做防御。
class _DouziPetPanel extends StatefulWidget {
  const _DouziPetPanel({
    required this.fileLoader,
    this.onViewModel,
    this.onInteraction,
  });

  final rive.FileLoader fileLoader;

  /// 文件加载完成（VM 实例就绪）时回调；好感度接线用，可空。
  final void Function(rive.ViewModelInstance? vm)? onViewModel;

  /// #140 r6：互动好感加分回调（点击 dragged:false / 拖拽 dragged:true），
  /// 返回加分后 VM 值（未接线为 null）。可空。
  final int? Function({required bool dragged})? onInteraction;

  @override
  State<_DouziPetPanel> createState() => _DouziPetPanelState();
}

class _DouziPetPanelState extends State<_DouziPetPanel>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  /// 松手回锚弹簧：欠阻尼，回锚时过冲一段再弹回
  static final SpringDescription _returnSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 190,
    ratio: 0.52,
  );

  /// #113：人物占位缩放（1.0 = 原全屏占位）。宽高同比例，居中显示。
  /// 拖动夹紧仍以整块面板 [_panelSize] 为界（人物中心不越出画布），
  /// 不随缩放收窄——保证仍可满画布拖动、且中心始终可见不穿帮。
  ///
  /// #140 r6 回调全屏占位（0.5 → 1.0）：12-25 起 runtime 画板即全屏
  /// 9:16（540×960，rive 侧自带好感度条与衣柜托盘的整页布局），`Fit.contain`
  /// 下 0.5 档把整块画板压进 16% 宽的居中盒——人物仅 62×80dp（画布宽
  /// 16%），好感度条与托盘同步缩小，即主人本轮「画布太小」的主诉。
  /// 1.0 档实测（390×844 画布）：人物 123×161dp（宽 31%），左缘 133.5dp
  /// 不遮左栏（右缘 60dp）与返回钮；好感度条落画布 88.5% 高处、托盘
  /// 滑入区在右半屏——均为 rive 画板原生布局位。
  static const double kDouziPetScale = 1.0;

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

  /// 本次指针序列是否已被 pan 认领（越过 kPanSlop 的真实拖拽）
  bool _panActive = false;

  /// r23（#119）：拖拽生效的净位移门槛（逻辑像素，自手指落点起算）。
  ///
  /// onPanStart 有两条触发路径（见类文档 r23 节）：累计路径 > panSlop
  /// （真机≈16dp / 测试 36px），或净位移 > touchSlop 逼 Tap 自退后
  /// pan 默认判胜（真机≈8dp / 测试 18px）。这里统一改用「落点 → 当前位置」
  /// 的净位移判定：单击滚回原点净位移≈0，真实拖拽必然持续远离落点。
  /// 24 高于两条路径的线（真机 8/16dp、测试 18/36px），24dp ≈ 3.8mm。
  static const double _kDragNetSlop = 24.0;

  /// r24（#123）：点按保护窗——净位移过 [_kDragNetSlop] 还不够，按压时长
  /// 也必须越过本窗才进拖动态。
  ///
  /// 模拟器实测（emulator-5554 / Android 14 / bd140282 + 探针）：真机上
  /// 「普通点击」的手指在玻璃上滑动 24-36 逻辑 px（≈4-6mm）极常见——r23 的
  /// 纯位移门槛把这类点按全部判成拖拽（ENTER-DRAG + 嘿咻气泡 + 柔光 +
  /// 抓起脸），正是主人本轮主诉。位移门槛区分不了「点按时手指滑了一小段」
  /// 和「真的开拖」，但**时长**可以：点按类交互（含慢点按）指头落下后
  /// 100-200ms 内就抬走，真实拖拽必然按住持续走。落点后 [press ≥ 220ms]
  /// 且净位移仍 ≥ 24 才进拖拽；更快的真实拖拽走 [_kDragHardSlop] 即时线。
  static const Duration _kDragTapGuard = Duration(milliseconds: 220);

  /// r24（#123）：即时拖拽线（逻辑像素）——净位移一步甩过它（≈7.6mm，
  /// 任何点按都到不了）就无视点按保护窗立即进拖拽，保住快速甩拽的跟手感。
  static const double _kDragHardSlop = 48.0;

  /// r24（#123）：本次指针序列的落点时刻（[_pressClock] 计时）。
  /// 拖拽双 lane 门槛用：净位移 ≥ [_kDragNetSlop] 且按压 ≥ [_kDragTapGuard]，
  /// 或净位移一步 ≥ [_kDragHardSlop]。落点指针结束（up/cancel）即停表清空。
  final Stopwatch _pressClock = Stopwatch();

  /// r24（#123）：点按保护窗到期检查（[_armTapGuard] 装填）。
  ///
  /// 门槛靠指针事件驱动评估，「滑出一小段后按住不动」没有后续 move 事件、
  /// 时窗满了也没人重判——装一个一次性 Timer 在窗满瞬间补一刀：指针还按着、
  /// 未拖拽、净位移过线就进拖拽（对齐 r18 语义「按住不动 >250ms 出抓取脸」）。
  /// up/cancel 在 [_clearTrackedPointer] 里取消。
  Timer? _tapGuardTimer;

  /// r24（#123）：装填点按保护窗到期检查（每次落点都重装）。
  void _armTapGuard() {
    _tapGuardTimer?.cancel();
    _tapGuardTimer = Timer(_kDragTapGuard, () {
      if (!mounted || _dragging || _trackedPointer == null) return;
      final net = _netFromDown(_lastPointerGlobal);
      _probe(
        'tapGuard fire net=${net?.toStringAsFixed(1)} '
        'press=${_pressClock.elapsedMilliseconds}ms',
      );
      // Timer 到期本身就是「时窗已满」的判据（真机真时钟 / 测试 FakeAsync
      // 各自成立；Stopwatch 在 FakeAsync 里不走，这里不能重查时长），
      // 只补判净位移是否仍过 [_kDragNetSlop]。
      if (net != null && net >= _kDragNetSlop) _enterDrag();
    });
  }

  /// r24（#123）：当前净位移是否已够格进拖拽（双 lane 门槛）。
  ///
  /// [net] 为落点 → 当前位置净位移；无落点记录（null）一律不放行。
  bool _dragGatePassed(double? net) {
    if (net == null) return false;
    if (net >= _kDragHardSlop) return true;
    return net >= _kDragNetSlop &&
        _pressClock.elapsedMilliseconds >= _kDragTapGuard.inMilliseconds;
  }

  /// 本次指针序列的落点（全局坐标），raw Listener 的 onPointerDown 记录。
  Offset? _pointerDownGlobal;

  /// 记落点的那根指针 id；其余手指（多指同时按下）不覆盖落点，
  /// 该指针 up/cancel 时清空，避免脏落点把下一次拖拽的净位移算错。
  int? _trackedPointer;

  /// 最近一次指针事件的全局坐标（raw Listener 记录）。
  ///
  /// onPanStart 的 [DragStartDetails.globalPosition] 不保证是越界那一刻的
  /// 位置（框架可能报落点），用它算净位移会漏掉「一帧就甩过门槛」的快拖。
  /// 注意 r24 实测：同一指针事件里本父 Listener 晚于子树内的识别器收到
  /// 回调（命中测试子先父后），所以 pan 认领瞬间 [_lastPointerGlobal] 还
  /// 是上一个事件的位置——真正的门槛主判在 raw 层 [onPointerMove] 里
  /// （事件自带位置，最鲜），pan 回调只是次级路径。
  Offset? _lastPointerGlobal;

  /// 当前位置相对落点的净位移；没有落点记录时返回 null（不判定）。
  double? _netFromDown(Offset? at) {
    final down = _pointerDownGlobal;
    if (down == null || at == null) return null;
    return (at - down).distance;
  }

  /// 落点指针结束（up/cancel）：清落点，之后的 pan 回调拿不到脏落点
  /// 时 [_netFromDown] 返回 null，拖拽不启动（安全侧）。
  void _clearTrackedPointer() {
    _trackedPointer = null;
    _pointerDownGlobal = null;
    _lastPointerGlobal = null;
    _pressClock.stop();
    _pressClock.reset();
    _tapGuardTimer?.cancel();
    _tapGuardTimer = null;
  }

  /// 非 pan 认领的指针序列里，把 held 压回 false（两道）。
  ///
  /// 0.1.11 下 riv 的 Grab listener（dragStart）在小位移上就会触发，把
  /// held 写 true。**同步一道**：本面板 Listener 是 riv 内部 listener 的
  /// 父级，同一指针事件里晚于它收到回调——此处立刻写 false，状态机下次
  /// advance 时 held 已复位，Pend 门闩（≥15 帧才出抓取脸）一帧都攒不到，
  /// 单击绝不闪抓取脸。**post-frame 一道**（[_queueHeldVeto]）：万一 up
  /// listener 缺席或语义有差异，帧末把 held 压回 false。
  /// 拖拽中（[_panActive]）两道都让位，真实拖拽的 held 不被误压。
  void _squashHeld() {
    if (!_panActive) _setBool(_moodProp, false);
    _queueHeldVeto();
  }

  /// post-frame held 兜底是否已排队（去重，一帧至多一枪）
  bool _heldVetoQueued = false;

  /// runtime VM 睡眠链属性：`drowse`（犯困）/`asleep`（睡死）。
  /// 12-22 旧 riv 无 `drowse`，取到 null 时整条睡眠链停用（旧行为不变）。
  rive.ViewModelInstanceBoolean? _drowseProp;
  rive.ViewModelInstanceBoolean? _asleepProp;

  /// 空闲计时器：静止 [_drowseAfter] 犯困，再 [_sleepGap] 睡死
  Timer? _idleTimer;
  bool _sleepWritten = false;

  /// 静止多久犯困 / 犯困后多久睡死（对齐 drag.luau 编辑器路径 12s/42s）
  static const Duration _drowseAfter = Duration(seconds: 12);
  static const Duration _sleepGap = Duration(seconds: 30);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 后台期间 Dart 计时照走：不清会「一回前台就睡着」，回前台重置空闲钟
    if (state == AppLifecycleState.resumed) {
      _resetIdle();
    } else {
      _idleTimer?.cancel();
    }
  }

  Offset _offset = Offset.zero;
  Offset _releaseOffset = Offset.zero;
  double _tilt = 0;
  double _tiltAtRelease = 0;
  double _dragVx = 0;
  double _releaseVx = 0;
  bool _dragging = false;

  /// 探针：松手回弹「settle」一枪去重（见 [_onSpringTick]）
  bool _settleProbed = false;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idleTimer?.cancel();
    // 断开 VM 引用：若真时区（runAsync/测试）里还有未触发的空闲 timer
    // 晚到，_setBool 写空引用为 no-op，不会触碰已释放的原生 VM
    _moodProp = null;
    _drowseProp = null;
    _asleepProp = null;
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
    // 探针：松手回弹首次回到锚点（|ofs| < 0.5）时记一笔，自动化回归
    // 拿它当「松手回弹到位」的判据（一枪，之后不再重复）。
    if (!_settleProbed && !_dragging && _offset.distance < 0.5) {
      _settleProbed = true;
      _probe('settle ofs=$_offset');
    }
  }

  void _onVisualTick() {
    setState(() {});
  }

  /// 探针日志（仅 debug 构建）：模拟器自动化回归靠它判定「是否进拖拽态」。
  /// 真机/自动化用 `adb logcat -s flutter` 采集，release 构建零开销。
  void _probe(String message) {
    if (kDebugMode) debugPrint('[douzi] $message');
  }

  void _onPanStart(DragStartDetails details) {
    // r23（#119）：pan 被竞技场判给本面板只说明累计路径越过了 panSlop，
    // 或 Tap 因净位移过 touchSlop 自退后 pan 默认判胜——单击的手指滚动
    // 两条都能走到，所以这里**不**默认进拖动态（不写 held、不亮柔光、
    // 不停弹簧），只有净位移（落点 → 当前位置）已过 [_kDragNetSlop] 才
    // 立即进（快拖一帧甩过门槛的情形）；否则等 [_onPanUpdate] 里净位移
    // 过门槛再由 [_enterDrag] 统一进入。见类文档 r23 节。
    _resetIdle();
    final net = _netFromDown(_lastPointerGlobal ?? details.globalPosition);
    _probe(
      'panStart net=${net?.toStringAsFixed(1)} press=${_pressClock.elapsedMilliseconds}ms '
      'down=$_pointerDownGlobal last=$_lastPointerGlobal dragging=$_dragging',
    );
    if (_dragGatePassed(net)) _enterDrag();
  }

  /// 净位移过门槛后正式进入拖动态（原 onPanStart 的全部副作用）。
  /// 幂等：raw 层与 pan 回调都会调，重复触发不重建状态。
  void _enterDrag() {
    if (_dragging) return;
    _probe(
      'ENTER-DRAG press=${_pressClock.elapsedMilliseconds}ms ofs=$_offset',
    );
    _spring.stop();
    _dragging = true;
    _panActive = true;
    _dragVx = 0;
    _releaseVx = 0;
    setState(() {
      _releaseOffset = _offset;
      _tiltAtRelease = _tilt;
    });
    _grab.forward();
    _setMood(true);
    // #140 r6：一次真实拖拽记一次好感加分（+2）。_enterDrag 幂等，
    // 每次指针序列至多触发一次。
    widget.onInteraction?.call(dragged: true);
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_panelSize == Size.zero) return;
    _resetIdle(); // 长拖不断交互，空闲钟持续顺延
    if (!_dragging) {
      // 净位移未过门槛：当作「还没开始拖」，人物不动、held 不写。
      // 门槛前的位移按 slop 语义吞掉，不补进 _offset（避免单击抖出一段位移）。
      final net = _netFromDown(details.globalPosition);
      _probe(
        'panUpdate pre-gate net=${net?.toStringAsFixed(1)} '
        'press=${_pressClock.elapsedMilliseconds}ms '
        'at=${details.globalPosition} down=$_pointerDownGlobal',
      );
      if (!_dragGatePassed(net)) return;
      _enterDrag();
    }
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

  void _onPanEnd(DragEndDetails details) {
    _probe('panEnd dragging=$_dragging');
    _release();
  }

  void _onPanCancel() {
    _probe('panCancel dragging=$_dragging');
    _release();
  }

  /// r22（#116）：竞技场占位用空 tap——不为点击做事（点击反馈由 riv 内部
  /// click listener 自触发 Tap trigger），只为让 pan 识别器不再「按下即胜」，
  /// 单击不再进拖动态。见类文档 r22 节。
  ///
  /// #140 r6：单击在此记一次好感加分（+1）——点按=「互动一下」，rive 侧
  /// drag.luau 计数在 0.1.11 下失效，fr 侧是好感度唯一增长入口。托盘点按
  /// （衣柜托盘展开时）不加：托盘区域是选衣交互，不触发本回调（riv 内部
  /// listener 命中色块时本 tap 识别器仍会触发，但色块写入走 VM 镜像，
  /// 重复 +1 无副作用边界——语义上点托盘也算互动，保留不排除）。
  void _onPanelTap() {
    widget.onInteraction?.call(dragged: false);
  }

  void _release() {
    if (!_dragging) return;
    _dragging = false;
    _panActive = false;
    _releaseVx = _dragVx;
    _dragVx = 0;
    _setMood(false);
    _resetIdle();
    _grab.reverse();
    setState(() {
      _releaseOffset = _offset;
      _tiltAtRelease = _tilt;
    });
    _spring
      ..reset()
      ..animateWith(SpringSimulation(_returnSpring, 1, 0, 0));
    _settleProbed = false;
  }

  void _setMood(bool grabbed) => _setBool(_moodProp, grabbed);

  /// 非 pan 认领的指针序列里，post-frame 把 held 拨回 false。
  ///
  /// 0.1.11 的按下 listener 电平触发（按住期间每帧 advance 重写 true），
  /// 本兜底赢不了按住期间——它的价值在 up 之后：万一 up listener 缺席
  /// 或语义有差异（旧机型的拖拽脸卡死报告），帧末把 held 压回 false。
  /// 正常防误触靠状态机 Held 层的 Pend 门闩（≥15 帧才出脸），见类文档。
  void _queueHeldVeto() {
    if (_heldVetoQueued) return;
    _heldVetoQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _heldVetoQueued = false;
      if (!mounted || _panActive) return;
      if (_moodProp?.value ?? false) {
        _probe('held-TRUE-without-flutter-drag (riv-side latch)');
      }
      _setBool(_moodProp, false);
    });
    // 指针事件若没命中人物（rive 不重绘），仍保证有一帧来跑回调
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// 任何真实交互（按下/拖动/回前台）重置空闲钟；睡眠中先唤醒
  /// （清 drowse/asleep，L1 Lying 的 asleep=false→Wake 出边接管起身）。
  void _resetIdle() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_sleepWritten) {
      _sleepWritten = false;
      _setBool(_drowseProp, false);
      _setBool(_asleepProp, false);
    }
    // 旧 riv 无睡眠链属性：链停用，保持旧行为
    if (_drowseProp == null || _asleepProp == null) return;
    _idleTimer = Timer(_drowseAfter, _enterDrowse);
  }

  void _enterDrowse() {
    _setBool(_drowseProp, true);
    _sleepWritten = true;
    _idleTimer = Timer(_sleepGap, _enterSleep);
  }

  void _enterSleep() {
    _setBool(_drowseProp, false);
    _setBool(_asleepProp, true);
  }

  void _setBool(rive.ViewModelInstanceBoolean? prop, bool value) {
    if (prop != null && prop.value != value) {
      prop.value = value;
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
        return Listener(
          onPointerDown: (event) {
            // down 即交互：唤醒 + 空闲钟重置；帧末兜底 held（_queueHeldVeto）
            // r23：记落点，拖拽是否生效按「落点 → 当前位置」净位移判定
            if (_trackedPointer == null) {
              _trackedPointer = event.pointer;
              _pointerDownGlobal = event.position;
              _lastPointerGlobal = event.position;
              _pressClock
                ..reset()
                ..start();
              _armTapGuard();
            } else {
              _probe('STALE-DOWN tracked=$_trackedPointer new=${event.pointer}');
            }
            _probe('down p=${event.pointer} at=${event.position}');
            _resetIdle();
            _squashHeld();
          },
          onPointerMove: (event) {
            if (event.pointer == _trackedPointer) {
              _lastPointerGlobal = event.position;
              // r24 主门槛：raw 层拿到的位置最鲜（panStart 认领事件里
              // recognizer 先于本 Listener 收到回调，DragStartDetails 可能
              // 还报着落点；一帧甩过门槛的快拖在这里不能漏）。pan 未认领、
              // 竞技场未开标时门槛过线也照样进拖拽——up 时由本 Listener
              // 兜底 _release（见上）。净位移不足时静默（不写 held）。
              if (!_dragging && _dragGatePassed(_netFromDown(event.position))) {
                _enterDrag();
              }
            }
            _squashHeld();
          },
          onPointerUp: (event) {
            _probe(
              'up p=${event.pointer} tracked=$_trackedPointer '
              'dragging=$_dragging grab=${_grab.value.toStringAsFixed(2)} '
              'held=${_moodProp?.value}',
            );
            // raw 层进拖拽的序列（pan 未认领就过门槛）也要在 up 时松手
            if (event.pointer == _trackedPointer) {
              if (_dragging) _release();
              _clearTrackedPointer();
            }
            _squashHeld();
          },
          onPointerCancel: (event) {
            _probe(
              'cancel p=${event.pointer} tracked=$_trackedPointer '
              'dragging=$_dragging',
            );
            if (event.pointer == _trackedPointer) {
              if (_dragging) _release();
              _clearTrackedPointer();
            }
            _squashHeld();
          },
          child: GestureDetector(
            key: kDouziPetPanelKey,
            behavior: HitTestBehavior.opaque,
            // r22（#116）：空 tap 进竞技场竞争，pan 不再按下即胜——
            // 单击不再触发 onPanStart（held/柔光/嘿咻），拖拽仍按 slop 判定。
            onTap: _onPanelTap,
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
                  // #113 起人物占位减半：全屏 → 居中 0.5×0.5（宽高同比例），
                  // 拖拽/回弹/表情的 transform 与手势命中区仍在整块面板上，不受影响。
                  child: Center(
                    child: FractionallySizedBox(
                      widthFactor: kDouziPetScale,
                      heightFactor: kDouziPetScale,
                      child: rive.RiveWidgetBuilder(
                        fileLoader: widget.fileLoader,
                        dataBind: rive.DataBind.auto(),
                        onLoaded: (state) {
                          _moodProp = state.viewModelInstance?.boolean('held');
                          _drowseProp = state.viewModelInstance?.boolean(
                            'drowse',
                          );
                          _asleepProp = state.viewModelInstance?.boolean(
                            'asleep',
                          );
                          _resetIdle();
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
                            color: colorScheme.primaryContainer.withValues(
                              alpha: 0.92,
                            ),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: colorScheme.primary.withValues(
                                alpha: 0.25,
                              ),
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
                                style: Theme.of(context).textTheme.labelSmall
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
          ),
        );
      },
    );
  }
}
