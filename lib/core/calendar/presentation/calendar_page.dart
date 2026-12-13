import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../storage/calendar_store.dart';
import '../../storage/hive/hive_calendar_store.dart';
import '../../storage/sqlite/sqlite.dart';
import '../../ui/global/ios/main.dart';
import '../../ui/global/nav/quick_nav_bottom_bar.dart';
import '../../ui/global/notification/main.dart';
import '../../../native/home_widget/calendar_widget_service.dart';
import '../domain/calendar_date_utils.dart';
import '../domain/calendar_lunar.dart';
import '../domain/calendar_task.dart';
import '../reminder/calendar_reminder_scheduler.dart';
import 'calendar_capsule_nav.dart';
import 'calendar_dialogs.dart';
import 'calendar_motion.dart';
import 'calendar_month_pane.dart';
import 'calendar_palette.dart';
import 'calendar_pane_header.dart';
import 'calendar_schedule_panes.dart';
import 'calendar_task_sheet.dart';
import 'calendar_year_pane.dart';

/// 胶囊日历页（原型 docs/prototypes/calendar-capsule-nav.html 的 Flutter 落地）。
///
/// 版式对齐原型：整宽顶栏（品牌 + 胶囊导航 + 动作）→ 内容区收在 1280 内居中
/// → 每个页签「页头（标题/副标题/控件）+ 内容」。月页 ≥861px 为两栏
/// （月历卡片 + 日面板），窄屏上下排；日面板自带日期头、农历、任务列表与
/// 「快速添加到 X月X日」。
///
/// 五页签：年 / 月 / 周 / 日 / 日程。页签间为深度层叠转场（滑动 × 视差 ×
/// 缩放 × 淡入淡出，纯 transform/opacity 合成器路径）；年 ⇄ 月为容器变换
/// （卡片放大成月历 / 月历缩回卡片 + 全年卡片汇聚）。
class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({
    super.key,
    this.initialTab = 1,
    this.initialCollapsed = false,
    this.bottomBarReserve = 0,
  });

  /// 初始页签（0 年 / 1 月 / 2 周 / 3 日 / 4 日程）。
  final int initialTab;

  /// 初始月面板是否收成单周（深链/调试直达 `?collapsed=1`）。
  final bool initialCollapsed;

  /// 宿主浮层底栏（QuickNavBottomBar）的占位高度。
  ///
  /// 钉在快捷底栏时页面是壳根页，底栏以 Stack 浮层盖在页面上；内容若铺到
  /// 屏幕底，日面板的「快速添加」会藏在底栏下面（看起来点了没反应、甚至
  /// 点到的是底栏按钮）。由宿主传入后整页内容收在底栏之上。独立路由
  /// （Debug harness / Lab push）没有底栏，传 0。
  final double bottomBarReserve;

  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage>
    with TickerProviderStateMixin {
  static const _showCompletedKey = 'calendar.showCompleted';
  static const _mondayFirstKey = 'calendar.mondayFirst';

  final DateTime _today = calendarDateOnly(DateTime.now());

  int _tab = 1; // 0 年 1 月 2 周 3 日 4 日程
  final ValueNotifier<double> _tabT = ValueNotifier<double>(1);
  final ValueNotifier<double> _tabV = ValueNotifier<double>(0);
  late final CalendarSpring _tabSpring;

  final ValueNotifier<double> _collapse = ValueNotifier<double>(1);
  late final CalendarSpring _collapseSpring;

  /// 收展是否已越过 0.5（页头标题只在跨阈值时重建）。
  final ValueNotifier<bool> _collapsedFlag = ValueNotifier<bool>(false);

  DateTime _selectedDate = calendarDateOnly(DateTime.now());
  DateTime _visibleMonth = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    1,
  );
  int _year = DateTime.now().year;

  bool _showCompleted = true;
  bool _mondayFirst = true;

  bool _loading = true;

  /// 首轮数据是否已到（之后 reload 不再显示转圈）。
  bool _loadedOnce = false;
  List<CalendarTask> _selectedDayTasks = const [];

  /// 当前可视月 42 格范围内的任务日期（月视图圆点）。
  Set<String> _markedDates = const {};

  /// 当前年份全年有任务的日期（年视图 12 张迷你月卡的圆点与「全年 N 天」）。
  ///
  /// 与 [_markedDates] 分开：后者只覆盖可视月的 6 周网格，直接拿它喂年视图
  /// 会让除当前月以外的 11 张卡片全是空点、计数也错。接口用现成的
  /// [CalendarTaskRepository.taskDateKeysBetween]（整年区间）。
  Set<String> _yearMarkedDates = const {};
  List<List<CalendarTask>> _weekTasks = const [];
  List<MapEntry<DateTime, List<CalendarTask>>> _agendaGroups = const [];

  CalendarTaskRepository? _repo;
  KeyValueRepository? _settings;
  String? _storageError;
  int _loadToken = 0;

  /// 容器变换进行中：页签瞬跳落位，目标面板由淡入进度驱动，ghost 覆盖转场。
  bool _morphing = false;
  OverlayEntry? _morphEntry;
  AnimationController? _morphController;

  /// morph 期间目标面板的淡入进度（原型 paneM/paneY 的 opacity 动画）。
  int _morphFadePane = -1;
  final ValueNotifier<double> _paneFade = ValueNotifier<double>(1.0);

  /// morph 期间需要钉在活动位的**源**面板。tab 瞬跳会把源面板平移出屏，
  /// 而 ghost 要等目标面板布局完才插得进来——两者不同帧就会出现一帧
  /// 「源已移出、目标 opacity=0、ghost 未插入」的全屏空白（实测 1 帧）。
  /// 钉住源面板直到 ghost 插入的同一帧再放开，转场才连续。
  int _morphKeepPane = -1;

  /// 源面板的淡出。ghost 插入那一帧置 0——用 notifier 而非 setState：
  /// 后者会触发整页 rebuild（年页 12 卡 × 42 格），实测让 morph 从
  /// 9.6 ms/帧涨到 16 ms/帧。
  final ValueNotifier<double> _morphKeepFade = ValueNotifier<double>(1.0);

  /// 月→年：年网格汇聚 FLIP（原型 .year-grid 的 transform）与卡片错峰浮现。
  final ValueNotifier<Matrix4?> _yearGridXform = ValueNotifier<Matrix4?>(null);
  final ValueNotifier<double> _yearStagger = ValueNotifier<double>(1.0);

  /// 错峰的目标卡片索引。派生自 _visibleMonth 而非独立字段：独立字段要在
  /// morph 第二段赋值，那次 rebuild 会让被钉住的源面板（年页 12 卡 × 42 格）
  /// 在转场第一帧整页重绘——实测 morph 从 9.6 涨到 13.3 ms/帧。
  /// 静止态 _yearStagger==1 时 _cardOpacity 直接返回 1，取值无影响。
  int get _staggerTarget => _visibleMonth.month - 1;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, 4);
    _tabSpring = CalendarSpring(
      vsync: this,
      description: kCalendarTabSpring,
      onUpdate: () {
        _tabT.value = _tabSpring.value;
        _tabV.value = _tabSpring.velocity;
      },
    );
    _tabSpring.jump(_tab.toDouble());
    // jump 对同值短路（防 _onTick 重入），而 unbounded 控制器初值是 0，
    // initialTab=0 时不会触发 onUpdate —— 通知器必须显式对齐。
    _tabT.value = _tab.toDouble();
    _collapseSpring = CalendarSpring(
      vsync: this,
      description: kCalendarCollapseSpring,
      onUpdate: _onCollapseTick,
    );
    // 收展控制器初值 0 ≠ 展开态 1：对齐，否则首次收展弹簧从 0 起算跳变。
    final double collapse0 = widget.initialCollapsed ? 0 : 1;
    _collapseSpring.jump(collapse0);
    _collapse.value = collapse0;
    _collapsedFlag.value = collapse0 < 0.5;
    _collapse.addListener(_syncCollapsedFlag);
    WidgetsBinding.instance.addPostFrameCallback((_) => _bindStorage());
    // 单任务桌面小组件的绑定补齐：钉选后没等到 reconcile 就退出应用时，
    // 实例还挂在 pending 数据上，这里进页面即补绑定（见 CalendarWidgetService）。
    unawaited(CalendarWidgetService.reconcileTaskWidgets());
  }

  void _syncCollapsedFlag() {
    final collapsed = calendarClamp01(_collapse.value) < 0.5;
    if (_collapsedFlag.value != collapsed) _collapsedFlag.value = collapsed;
  }

  @override
  void dispose() {
    _morphController?.dispose();
    _morphEntry?.remove();
    _collapse.removeListener(_syncCollapsedFlag);
    _tabSpring.dispose();
    _collapseSpring.dispose();
    _tabT.dispose();
    _tabV.dispose();
    _collapse.dispose();
    _collapsedFlag.dispose();
    _paneFade.dispose();
    _morphKeepFade.dispose();
    _yearGridXform.dispose();
    _yearStagger.dispose();
    super.dispose();
  }

  bool get _reduceMotion => MediaQuery.of(context).disableAnimations;

  /* ═══════════ 存储绑定（与旧版一致的分层策略） ═══════════ */

  Future<void> _bindStorage() async {
    final overrideRepo = ref.read(sqliteCalendarRepositoryProvider);
    if (overrideRepo != null) {
      _repo = overrideRepo;
      _settings = ref.read(sqliteSettingsRepositoryProvider);
    } else {
      await _openOwnedStorage();
    }
    await _loadPreferences();
    await _reload();
  }

  Future<void> _openOwnedStorage() async {
    try {
      // 桌面端（Windows/Linux）sqflite 无平台实现，先切 FFI 工厂；幂等，
      // 组合根已初始化过则直接返回。移动端沿用平台自带 SQLite。
      initSqliteDesktopFactory();
      final storage = await SqliteStorage.open();
      _repo = storage.calendar;
      _settings = storage.settings;
      _storageError = null;
    } catch (error, stack) {
      debugPrint('[calendar] SQLite 打开失败，切到 Hive 本地缓存: $error');
      debugPrint('$stack');
      try {
        final storage = await HiveCalendarStore.open();
        _repo = storage.calendar;
        _settings = storage.settings;
        _storageError = null;
        debugPrint('[calendar] 已切换到 Hive 本地缓存');
      } catch (fallbackError, fallbackStack) {
        _repo = null;
        _settings = null;
        _storageError = '$error';
        debugPrint('[calendar] Hive 兜底也失败: $fallbackError');
        debugPrint('$fallbackStack');
      }
    }
  }

  Future<void> _retryStorage() async {
    setState(() => _loading = true);
    await _openOwnedStorage();
    await _loadPreferences();
    await _reload();
  }

  Future<void> _loadPreferences() async {
    final settings = _settings;
    if (settings == null) return;
    final showCompleted = await settings.read(_showCompletedKey);
    final mondayFirst = await settings.read(_mondayFirstKey);
    if (!mounted) return;
    setState(() {
      _showCompleted = showCompleted == null || showCompleted == 'true';
      _mondayFirst = mondayFirst == null || mondayFirst == 'true';
    });
  }

  Future<void> _persist(String key, String value) async {
    final settings = _settings;
    if (settings == null) return;
    await settings.write(key, value);
  }

  /* ═══════════ 数据加载 ═══════════ */

  Future<void> _reload() async {
    final repo = _repo;
    if (!mounted) return;
    if (repo == null) {
      setState(() {
        _selectedDayTasks = const [];
        _markedDates = const {};
        _yearMarkedDates = const {};
        _weekTasks = const [];
        _agendaGroups = const [];
        _loading = false;
      });
      return;
    }
    final token = ++_loadToken;
    // 只有首轮才显示 loading：后续切日期/勾选任务时保留旧数据继续显示，
    // 否则每次点选都闪一下转圈（比数据晚到更伤手感）。
    if (!_loadedOnce) setState(() => _loading = true);
    try {
      final monthStart = calendarMonthGridStart(
        _visibleMonth,
        mondayFirst: _mondayFirst,
      );
      final weekStart = calendarWeekStart(
        _selectedDate,
        mondayFirst: _mondayFirst,
      );

      // 四组查询并行发出（原来 1+1+7+16 次串行 await，SQLite 往返被
      // 拉成一条长链，点一下日期要等二十多次微任务）。
      final selectedFuture = repo.tasksOnDay(
        _selectedDate,
        includeCompleted: _showCompleted,
      );
      final markedFuture = repo.taskDateKeysBetween(
        monthStart,
        monthStart.add(const Duration(days: 42)),
        includeCompleted: _showCompleted,
      );
      // 年视图要的是全年标记：月网格那 42 天只覆盖当前月，直接复用会让
      // 其余 11 张迷你月卡全空。taskDateKeysBetween 的 end 是「含当天」，
      // 所以传 12-31 而不是次年 1-1。
      final yearMarkedFuture = repo.taskDateKeysBetween(
        DateTime(_year, 1, 1),
        DateTime(_year, 12, 31),
        includeCompleted: _showCompleted,
      );
      final weekFuture = Future.wait(<Future<List<CalendarTask>>>[
        for (var i = 0; i < 7; i++)
          repo.tasksOnDay(
            weekStart.add(Duration(days: i)),
            includeCompleted: _showCompleted,
          ),
      ]);
      final agendaFuture = Future.wait(<Future<List<CalendarTask>>>[
        for (var i = -1; i <= 14; i++)
          repo.tasksOnDay(
            _today.add(Duration(days: i)),
            includeCompleted: _showCompleted,
          ),
      ]);
      // 「今日日程」桌面小组件的数据源：不带完成过滤（widget 上以 ✓ 弱化
      // 展示），与页面四组查询并行。
      final todayFuture = repo.tasksOnDay(_today);

      final selected = await selectedFuture;
      final marked = await markedFuture;
      final yearMarked = await yearMarkedFuture;
      final week = await weekFuture;
      final agendaDays = await agendaFuture;
      final agenda = <MapEntry<DateTime, List<CalendarTask>>>[];
      for (var i = 0; i < agendaDays.length; i++) {
        final tasks = agendaDays[i];
        if (tasks.isNotEmpty) {
          agenda.add(MapEntry(_today.add(Duration(days: i - 1)), tasks));
        }
      }
      // 今日小组件：成功与否不影响页面（服务内部 try/catch + debugPrint）。
      unawaited(
        todayFuture.then(
          (todayTasks) =>
              CalendarWidgetService.updateToday(_today, todayTasks),
        ),
      );
      if (!mounted || token != _loadToken) return;
      // morph 进行中：只把数据写进字段，不触发整页 rebuild。780ms 的
      // 容器变换里任何一次 setState 都会重铺被钉住的源面板（年页 12 卡
      // × 42 格）与目标面板，落在动画帧上就是一次可感知的卡顿。数据在
      // morph 收尾的那次 setState 里一起生效。
      if (_morphing) {
        _applyLoaded(
          selected: selected,
          marked: marked,
          yearMarked: yearMarked,
          week: week,
          agenda: agenda,
        );
        return;
      }
      setState(() {
        _applyLoaded(
          selected: selected,
          marked: marked,
          yearMarked: yearMarked,
          week: week,
          agenda: agenda,
        );
      });
    } catch (error, stack) {
      debugPrint('[calendar] 加载任务失败: $error');
      debugPrint('$stack');
      if (!mounted || token != _loadToken) return;
      setState(() {
        _selectedDayTasks = const [];
        _markedDates = const {};
        _yearMarkedDates = const {};
        _weekTasks = const [];
        _agendaGroups = const [];
        _loading = false;
        _storageError = '$error';
      });
    }
  }

  void _applyLoaded({
    required List<CalendarTask> selected,
    required Set<String> marked,
    required Set<String> yearMarked,
    required List<List<CalendarTask>> week,
    required List<MapEntry<DateTime, List<CalendarTask>>> agenda,
  }) {
    _selectedDayTasks = selected;
    _markedDates = marked;
    _yearMarkedDates = yearMarked;
    _weekTasks = week;
    _agendaGroups = agenda;
    // morph 期间静默落地时也要收掉 loading：否则首轮加载恰好落在容器变换
    // 里，转场结束后会永远停在转圈。
    _loading = false;
    _loadedOnce = true;
  }

  /* ═══════════ 页签切换 + 深度转场 ═══════════ */

  void _setTab(int index) {
    if (index == _tab) return;
    setState(() {
      // 页签真值必须随弹簧一起更新：标题文案、胶囊高亮与后续 morph
      // 的方向判定（月⇄年）都读 _tab，只动弹簧会让状态机停在旧页签。
      _tab = index;
      _tabSpring.to(index.toDouble());
    });
    // 切页签不改变选中日/可视月，五页签要的数据（选中日任务、月标记、
    // 周任务、日程）都已在内存里——原来的 _reload() 只会白跑 25 次
    // 查询并让转场期间多一次整页重建。
  }

  void _handleTabTap(int index) {
    if (_morphing) return;
    if (index == _tab) return;
    HapticFeedback.selectionClick();
    // 容器变换：月 ⇄ 年（减少动态效果时退化为普通深度转场）。
    if (!_reduceMotion && _tab == 1 && index == 0) {
      _morphToYear();
      return;
    }
    if (!_reduceMotion && _tab == 0 && index == 1) {
      _morphToMonthFromCapsule();
      return;
    }
    _setTab(index);
  }

  /* ═══════════ 容器变换（ghost FLIP） ═══════════ */

  /// 年卡片 → 月：ghost 从卡片矩形放大成月历矩形。
  void _morphToMonth(BuildContext cardContext, DateTime monthFirst) {
    if (_morphing) return;
    final cardBox = cardContext.findRenderObject();
    if (cardBox is! RenderBox || !cardBox.hasSize) {
      _setTab(1);
      return;
    }
    final cardRect = cardBox.localToGlobal(Offset.zero) & cardBox.size;

    final days = calendarDaysInMonth(monthFirst.year, monthFirst.month);
    // 一段做完：锁住源面板（年页）+ tab 瞬跳 + 目标面板隐形。源面板被
    // _morphKeepPane 钉在活动位，本帧外观与点击前完全一致；月页同帧完成
    // 布局（opacity=0 不绘制），post-frame 就能量到终态矩形。
    setState(() {
      _selectedDate = DateTime(
        monthFirst.year,
        monthFirst.month,
        math.min(_selectedDate.day, days),
      );
      _visibleMonth = monthFirst;
      _tab = 1;
      _tabSpring.jump(1);
      _morphing = true;
      _morphKeepPane = 0;
      _morphKeepFade.value = 1.0;
      _morphFadePane = 1;
      _paneFade.value = 0;
    });
    unawaited(_reload());

    // 量终态矩形并插入 ghost；源面板淡出与 ghost 插入必须同帧。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_morphing) return;
      // ghost 盒子 = 整张月历卡（原型量的是 .mleft）：容器从年卡「长成」
      // 整张月卡，落点与真卡重合后由真卡接管——只长成网格区会让周条/
      // 抓手区在换手帧凭空出现。
      final box = _monthCardKey.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) {
        setState(() {
          _morphing = false;
          _morphKeepPane = -1;
          _morphKeepFade.value = 1.0;
          _morphFadePane = -1;
          _paneFade.value = 1.0;
        });
        return;
      }
      final monthRect = box.localToGlobal(Offset.zero) & box.size;
      final palette = CalendarPalette.of(context);
      // 源面板不在这里硬切：它由 curve 驱动按原型 backK 同步淡出（见
      // _startMorphGhost 的 listener）。此处置 0 会让卡片外观/周条/抓手/
      // 日面板在同一帧全部消失，只剩 ghost 的裸网格。
      _startMorphGhost(
        finalRect: monthRect,
        startRect: cardRect,
        expand: true,
        startContent: CalendarMiniMonthCard(
          month: monthFirst,
          today: _today,
          markedDates: _yearMarkedDates,
          mondayFirst: _mondayFirst,
          palette: palette,
          isCurrentMonth:
              monthFirst.year == _today.year &&
              monthFirst.month == _today.month,
        ),
      );
    });
  }

  /// 胶囊点「月」时的年→月 morph：以当前可视月的卡片为起点。
  void _morphToMonthFromCapsule() {
    final key = _yearCardKeys[_visibleMonth.month - 1];
    final box = key?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      _setTab(1);
      return;
    }
    _morphToMonth(key!.currentContext!, _visibleMonth);
  }

  /// 月 → 年：ghost 月历卡缩回目标卡片位，年页网格 FLIP 汇聚 + 卡片错峰浮现。
  void _morphToYear() {
    if (_morphing) return;
    // 原型顺序：先量月历卡与网格区矩形（月页尚在视口内），后 tabInstant。
    // 瞬跳后月页即被平移出屏，届时再量就拿到错误矩形了。
    final monthBox = _monthGridAreaKey.currentContext?.findRenderObject();
    if (monthBox is! RenderBox || !monthBox.hasSize) {
      _setTab(0);
      return;
    }
    final monthRect = monthBox.localToGlobal(Offset.zero) & monthBox.size;
    // ghost 盒子升级成整卡（原型 .mleft）：只拿网格区当盒子，周条/抓手会
    // 在 ghost 起飞帧原地凭空消失——整卡起飞，整卡一起缩。
    final monthCardBox = _monthCardKey.currentContext?.findRenderObject();
    if (monthCardBox is! RenderBox || !monthCardBox.hasSize) {
      _setTab(0);
      return;
    }
    final monthCardRect =
        monthCardBox.localToGlobal(Offset.zero) & monthCardBox.size;
    // 一段做完：锁住源面板（月页）+ tab 瞬跳 + 目标面板隐形。源面板被
    // _morphKeepPane 钉在活动位，本帧外观与点击前完全一致；年页同帧完成
    // 布局（opacity=0 不绘制），post-frame 就能量到卡片矩形。
    // _reload 也必须在这里发：延后到转场期间会让它的整页重建落在动画帧里。
    setState(() {
      _tab = 0;
      _tabSpring.jump(0);
      _morphing = true;
      _morphKeepPane = 1;
      _morphKeepFade.value = 1.0;
      _morphFadePane = 0;
      _paneFade.value = 0;
      if (_year != _visibleMonth.year) {
        _year = _visibleMonth.year;
      }
    });
    unawaited(_reload());

    // 量卡片矩形并插入 ghost；源面板淡出与 ghost 插入必须同帧。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_morphing) return;
      final cardKey = _yearCardKeys[_visibleMonth.month - 1];
      final cardBox = cardKey?.currentContext?.findRenderObject();
      if (cardBox is! RenderBox || !cardBox.hasSize) {
        setState(() {
          _morphing = false;
          _morphKeepPane = -1;
          _morphKeepFade.value = 1.0;
          _morphFadePane = -1;
          _paneFade.value = 1.0;
        });
        return;
      }
      final cardRect = cardBox.localToGlobal(Offset.zero) & cardBox.size;
      final palette = CalendarPalette.of(context);
      // 同 _morphToMonth：源面板交给 curve 淡出，不在此处硬切。
      _startMorphGhost(
        finalRect: monthCardRect,
        startRect: cardRect,
        // 年网格 FLIP 汇聚仍按「网格区 → 目标卡」算：ghost 盒子升级成
        // 整卡后，汇聚比例不能跟着整卡走，否则年网格起步就比月网格大。
        flipFromRect: monthRect,
        expand: false,
        startContent: _ghostMonthCardContent(palette),
      );
    });
  }

  /// 月历卡内容克隆（原型 flyPlate 的 `src.cloneNode`）：
  /// 周条 + 网格 + 抓手，装进 ghost 的纯色面板里随形变溶解。
  ///
  /// 必须与真实月卡同参，否则 ghost 起飞帧就会跳：
  ///  - rowHeight：真实月页传 calendarRowHeightFor(视口)，这里漏传会落到
  ///    默认的 kCalendarRowHeight(56)，窄屏真实是 52——网格行高差 4px，
  ///    OverflowBox 按 5×56=280 撑开，比 ghost 盒子（真实卡高）高出一截。
  ///  - 周条文案/间距、抓手图标：与 _buildGridCard 逐项对齐，只差装饰层
  ///    （底色/边框/圆角由 ghost 的 plate 出，克隆保持透明）。
  Widget _ghostMonthCardContent(CalendarPalette palette) {
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    final header = _mondayFirst ? weekdays : ['日', ...weekdays.sublist(0, 6)];
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 2, 0, 6),
            child: Row(
              children: [
                for (final w in header)
                  Expanded(
                    child: Center(
                      child: Text(
                        w,
                        style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 0.5,
                          color: palette.textSecondary.withValues(alpha: 0.72),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: CalendarMonthGridContent(
              month: _visibleMonth,
              selectedDate: _selectedDate,
              today: _today,
              // ghost 可能被拉去放大任意月份（年卡点击），年集合是覆盖全年的
              // 超集，任何月份都能拿到正确圆点。
              markedDates: _yearMarkedDates,
              mondayFirst: _mondayFirst,
              palette: palette,
              rowHeight: calendarRowHeightFor(MediaQuery.sizeOf(context)),
              collapse: _collapse.value,
            ),
          ),
          SizedBox(
            height: 30,
            child: Center(
              child: Icon(
                Icons.keyboard_arrow_down,
                size: 22,
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// ghost：一块纯色面板铺在 [finalRect]（源卡矩形，t=0 原位覆盖真卡）上，
  /// transform 在「映射到 [startRect]（目标卡矩形）」与恒等之间插值；
  /// expand=true 年卡放大成月卡，false 月卡缩回年卡。
  ///
  /// 三个透明度通道（对齐原型 flyPlate，透明度必须随形变变化——恒 1 的
  /// 硬块飞完再瞬间消失就是「突兀」的来源）：
  ///  - plate：源卡底色保持不透明到最后 16% 才让位给真卡（node opacity）；
  ///  - startContent：源内容克隆随形变溶解（ghostK）；
  ///  - 源/目标面板：整页残影按 backK 同步淡出、目标页延迟淡入（paneD/L）。
  ///
  /// [flipFromRect]：月→年时年网格 FLIP 汇聚的源矩形（网格区，非整卡）。
  void _startMorphGhost({
    required Rect finalRect,
    required Rect startRect,
    required bool expand,
    required Widget startContent,
    Rect? flipFromRect,
  }) {
    final overlay = Overlay.of(context);
    final overlayBox = overlay.context.findRenderObject() as RenderBox;
    final finalOrigin = overlayBox.globalToLocal(finalRect.topLeft);
    final targetOrigin = overlayBox.globalToLocal(startRect.topLeft);
    final dx = targetOrigin.dx - finalOrigin.dx;
    final dy = targetOrigin.dy - finalOrigin.dy;
    final scaleX = startRect.width / math.max(1.0, finalRect.width);
    final scaleY = startRect.height / math.max(1.0, finalRect.height);
    // 年网格汇聚按「网格区 → 目标卡」单独算：ghost 盒子升级成整卡后，
    // 汇聚比例不能跟着整卡走，否则年网格起步就比月网格大。
    double flipDx = dx;
    double flipDy = dy;
    double flipSx = scaleX;
    double flipSy = scaleY;
    final flipFrom = flipFromRect;
    if (flipFrom != null) {
      final flipOrigin = overlayBox.globalToLocal(flipFrom.topLeft);
      flipDx = targetOrigin.dx - flipOrigin.dx;
      flipDy = targetOrigin.dy - flipOrigin.dy;
      flipSx = startRect.width / math.max(1.0, flipFrom.width);
      flipSy = startRect.height / math.max(1.0, flipFrom.height);
    }
    final palette = CalendarPalette.of(context);

    final controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 780),
    );
    final curve = CurvedAnimation(
      parent: controller,
      curve: const Cubic(0.34, 0.02, 0.16, 1),
    );
    _morphController = controller;

    // 目标面板淡入 + 源面板淡出 + 年网格汇聚：与 ghost 共用同一控制器
    // （原型里 paneM/paneY opacity、back 残影与 ghost 同周期播放）。
    curve.addListener(() {
      final t = curve.value;
      // 目标页延迟淡入（原型 paneD/paneL）：放大 .56 起 .32 长；
      // 缩小 .44 起 .34 长——先让源页/残影退干净，新页再进场。
      final targetIn = expand
          ? ((t - 0.56) / 0.32).clamp(0.0, 1.0)
          : ((t - 0.44) / 0.34).clamp(0.0, 1.0);
      _paneFade.value = targetIn;
      // 源面板整页残影随形变同步淡出（原型 backK），不再「保持 1 到
      // 目标盖满再硬切」——周条/日面板/页头原地消失就是「不同步」。
      _morphKeepFade.value = _backFadeOpacity(t, expand: expand);
      if (!expand) {
        // 第 3 轮反馈「月转年回弹两下」：年网格汇聚原先与 expand 同形
        // （起点变换 → 80% 过冲 → 恒等），过冲后还要再弹回来一次。这里
        // 改成单调收敛：起点变换 → 恒等，全程不过冲。
        _yearGridXform.value = _morphMatrix(
          t,
          flipDx,
          flipDy,
          flipSx,
          flipSy,
          expand: true,
          overshoot: false,
        );
        _yearStagger.value = t;
      }
    });

    final entry = OverlayEntry(
      builder: (context) {
        return AnimatedBuilder(
          animation: curve,
          builder: (context, _) {
            final t = curve.value;
            // plate 透明度：保持到最后 16% 才让位（原型 node 1@.84 → 0@1）。
            // 落点即真卡（同底色+圆角收敛），淡出等于「真卡浮现」，无接缝。
            final plateOpacity = t < 0.84 ? 1.0 : (1 - t) / 0.16;
            // 源内容克隆随形变溶解（原型 ghostK）。
            final startOpacity = _ghostContentOpacity(t, expand: expand);
            // 圆角收敛：月卡 22 ↔ 年迷你卡 16（原型 borderRadius 过渡），
            // 抵消换手帧的圆角跳变；底色两端都是 surface，无需颜色过渡。
            final radius =
                _kMorphRadiusMonth +
                (_kMorphRadiusMini - _kMorphRadiusMonth) * (expand ? t : 1 - t);
            // 第 3 轮反馈「删除月面板所有的边框线」：月卡与年迷你卡两端
            // 都不描边，ghost 飞行体也不再带 1px 边（否则起飞/落位帧会
            // 出现「边框凭空消失」的跳变）。
            return Positioned(
              left: finalOrigin.dx,
              top: finalOrigin.dy,
              width: finalRect.width,
              height: finalRect.height,
              child: IgnorePointer(
                // OverlayEntry 不经过路由的 Material，子树拿不到
                // DefaultTextStyle/IconTheme（真机丢全局字体），补一层。
                child: Material(
                  type: MaterialType.transparency,
                  child: Opacity(
                    opacity: plateOpacity.clamp(0.0, 1.0),
                    child: Transform(
                      alignment: Alignment.topLeft,
                      transform: _morphMatrix(
                        t,
                        dx,
                        dy,
                        scaleX,
                        scaleY,
                        expand: expand,
                      ),
                      child: Container(
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: palette.surface,
                          borderRadius: BorderRadius.circular(radius),
                          // 反馈：月面板不要阴影。月卡已平贴（无投影），
                          // ghost 作为月卡的飞行体不再带同款投影，否则
                          // 溶解落位瞬间会凭空出现阴影消失的跳变。
                          // 层次靠不透明 surface 底与页面背景的差拉开。
                        ),
                        child: Stack(
                          children: [
                            // RepaintBoundary 必须在 Transform 内部：ghost 内容
                            // 只光栅化一次，逐帧缩放只改合成矩阵。缺了它，42 个
                            // 格子的文字会在每个新缩放下重新光栅化并重新对齐
                            // 像素网格——就是转场里的「文字游动 / 闪烁」。
                            Positioned.fill(
                              child: Opacity(
                                opacity: startOpacity,
                                child: RepaintBoundary(child: startContent),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    _morphEntry = entry;
    overlay.insert(entry);
    controller.forward(from: 0).whenComplete(() {
      entry.remove();
      _morphEntry = null;
      _morphController?.dispose();
      _morphController = null;
      _yearGridXform.value = null;
      _yearStagger.value = 1.0;
      if (!mounted) return;
      setState(() {
        _morphing = false;
        _morphKeepPane = -1;
        _morphKeepFade.value = 1.0;
        _morphFadePane = -1;
        _paneFade.value = 1.0;
      });
    });
  }

  /// 原型 morph 关键帧（分段缓动）：
  /// - expand（卡片→月历）：起点(dx,dy,sx,sy) → 80% 轻微过冲 → 恒等；
  /// - collapse（月历→卡片）：恒等 → 80% 落到卡片矩形 → 保持并淡出。
  /// 年网格汇聚（月→年）原先与 expand 同形；第 3 轮反馈「月转年回弹两下」
  /// 后改为 [overshoot] = false 的单调收敛（起点变换 → 恒等，无过冲）。
  Matrix4 _morphMatrix(
    double t,
    double dx,
    double dy,
    double sx,
    double sy, {
    required bool expand,
    bool overshoot = true,
  }) {
    const ease = Cubic(0.33, 0.0, 0.18, 1);
    final over = [
      -dx * 0.05,
      -dy * 0.05,
      1 + 0.05 * (1 - sx),
      1 + 0.05 * (1 - sy),
    ];
    final List<double> r;
    if (expand && overshoot) {
      r = t <= 0.8
          ? _mix4([dx, dy, sx, sy], over, ease.transform(t / 0.8))
          : _mix4(over, [
              0,
              0,
              1,
              1,
            ], Curves.easeOut.transform((t - 0.8) / 0.2));
    } else if (expand) {
      r = _mix4([dx, dy, sx, sy], [0, 0, 1, 1], ease.transform(t));
    } else {
      r = t <= 0.8
          ? _mix4([0, 0, 1, 1], [dx, dy, sx, sy], ease.transform(t / 0.8))
          : [dx, dy, sx, sy];
    }
    return Matrix4.identity()
      ..translateByDouble(r[0], r[1], 0, 1)
      ..scaleByDouble(r[2], r[3], 1, 1);
  }

  List<double> _mix4(List<double> a, List<double> b, double p) => [
    for (var i = 0; i < 4; i++) a[i] + (b[i] - a[i]) * p,
  ];

  // morph plate 的两端圆角：月卡 22（_cardDecoration）、年迷你卡 16。
  static const double _kMorphRadiusMonth = 22;
  static const double _kMorphRadiusMini = 16;

  /// 源面板整页残影淡出（原型 flyPlate 的 backK 关键帧，逐段线性）：
  ///  - 放大（年→月）默认帧：1 → .94@.16 → .46@.38 → 0@.58；
  ///  - 缩小（月→年）：1 → .78@.14 → .28@.28 → 0@.40（旧页先退干净，
  ///    避免「整页残影 + 缩小卡片」两影相叠）。
  double _backFadeOpacity(double t, {required bool expand}) {
    if (expand) {
      if (t <= 0.16) return 1.0 - 0.06 * (t / 0.16);
      if (t <= 0.38) return 0.94 - 0.48 * ((t - 0.16) / 0.22);
      if (t <= 0.58) return 0.46 * (1.0 - (t - 0.38) / 0.20);
      return 0.0;
    }
    if (t <= 0.14) return 1.0 - 0.22 * (t / 0.14);
    if (t <= 0.28) return 0.78 - 0.50 * ((t - 0.14) / 0.14);
    if (t <= 0.40) return 0.28 * (1.0 - (t - 0.28) / 0.12);
    return 0.0;
  }

  /// ghost 内源内容克隆的溶解曲线（原型 ghostK 关键帧）：
  ///  - 放大：13% 内溶掉——别让卡片内容被拉到 3 倍发虚；
  ///  - 缩小：26% 前保持、66% 溶完——内容还清晰时是主角，收拢后段只剩
  ///    纯色面板滑进卡片位。
  double _ghostContentOpacity(double t, {required bool expand}) {
    if (expand) {
      if (t <= 0.03) return 1.0;
      if (t >= 0.13) return 0.0;
      return 1.0 - (t - 0.03) / 0.10;
    }
    if (t <= 0.26) return 1.0;
    if (t >= 0.66) return 0.0;
    return 1.0 - (t - 0.26) / 0.40;
  }

  final GlobalKey _monthGridAreaKey = GlobalKey();
  // 月历**整卡**（周条+网格+抓手，原型 .mleft）外框 key：月→年 ghost 从
  // 整卡矩形起飞（只从网格区起飞 = 只有网格在缩，周条/抓手原地硬切）。
  final GlobalKey _monthCardKey = GlobalKey();
  // 整个月面板（含周条/任务面板），仅用于树位置保持；morph 矩形测量
  // 用 _monthGridAreaKey（对应原型的 #mArea——仅月历网格区）。
  final GlobalKey _monthPaneKey = GlobalKey();
  // 12 张年卡片的 GlobalKey（ morph 终态矩形测量用），须预先建好——
  // 空 Map 会让卡片拿不到 key，月→年 morph 静默 bail 退化成瞬跳。
  final Map<int, GlobalKey> _yearCardKeys = {
    for (var i = 0; i < 12; i++) i: GlobalKey(),
  };

  /* ═══════════ 收展 ═══════════ */

  void _onCollapseDrive(double raw) {
    // 必须把值同步进 controller：to() 用 _controller.value 作弹簧起点，
    // 只 stop 不 jump 会让松手后的弹簧从「拖拽开始前的旧值」出发——
    // 松手瞬间先跳回旧值再完整播一遍，视觉上就是两次收展。
    _collapseSpring.jump(raw);
    _collapse.value = raw;
  }

  /// 收展弹簧每帧只同步可视值：月页收成单周行是它自己的固有形态，
  /// 不交接页签（之前收尾自动落「周」是错误实现）。
  void _onCollapseTick() {
    _collapse.value = _collapseSpring.value;
  }

  void _onCollapseSettle(double target, double velocity, bool fromDrag) {
    // 初速度限幅：归一化换算已由调用方完成（v*1000/range），这里只防
    // 极快轻扫把弹簧推过头——收展是全屏高度变化，过冲比翻页更刺眼。
    final v = velocity.clamp(
      -kCalendarMaxSpringVelocity,
      kCalendarMaxSpringVelocity,
    );
    _collapseSpring.to(target, velocity: v);
  }

  /* ═══════════ 选择 / 翻页 ═══════════ */

  void _selectDate(DateTime date) {
    final day = calendarDateOnly(date);
    setState(() {
      _selectedDate = day;
      _visibleMonth = DateTime(day.year, day.month, 1);
      _year = day.year;
    });
    unawaited(_reload());
  }

  void _flipMonth(DateTime newMonth) {
    setState(() {
      _visibleMonth = DateTime(newMonth.year, newMonth.month, 1);
      // 跨年翻月时年视图必须跟着走，否则年页标题/全年标记会停在上一年。
      _year = newMonth.year;
    });
    unawaited(_reload());
  }

  void _shiftWeek(DateTime newWeekBase) {
    setState(() {
      _selectedDate = calendarDateOnly(newWeekBase);
      _visibleMonth = DateTime(newWeekBase.year, newWeekBase.month, 1);
      _year = newWeekBase.year;
    });
    unawaited(_reload());
  }

  void _goToday() {
    HapticFeedback.selectionClick();
    _selectDate(_today);
    _collapseSpring.to(1);
    AppNotification.show(context, '已回到今天');
  }

  /* ═══════════ 任务操作 ═══════════ */

  Future<void> _addTask() {
    HapticFeedback.selectionClick();
    return _createTask(_selectedDate);
  }

  /// 日面板「快速添加」：只收标题，起止时间按原型推算——
  /// 默认 09:00–10:00；当天已有任务时接在最后一个之后 30 分钟（上限 23:00）。
  Future<void> _quickAddTask(String title) async {
    final repo = _repo;
    if (repo == null) {
      AppNotification.show(
        context,
        _storageError ?? '本地数据库未就绪，请先重试',
        type: AppNotificationType.error,
      );
      return;
    }
    final day = _selectedDate;
    final timed = _selectedDayTasks.where((t) => !t.allDay).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    var startMinutes = 9 * 60;
    if (timed.isNotEmpty) {
      final lastEnd =
          timed.last.end ?? timed.last.start.add(const Duration(hours: 1));
      final endMinutes = lastEnd.hour * 60 + lastEnd.minute;
      startMinutes = math.min(23 * 60, math.max(9 * 60, endMinutes + 30));
    }
    final start = DateTime(
      day.year,
      day.month,
      day.day,
      startMinutes ~/ 60,
      startMinutes % 60,
    );
    try {
      await repo.create(
        CalendarTaskDraft(
          title: title,
          start: start,
          end: start.add(const Duration(hours: 1)),
        ),
      );
      await _reload();
      if (!mounted) return;
      final hh = start.hour.toString().padLeft(2, '0');
      final mm = start.minute.toString().padLeft(2, '0');
      AppNotification.show(
        context,
        '已添加 · ${start.month}月${start.day}日 $hh:$mm',
        type: AppNotificationType.success,
      );
    } catch (error) {
      if (!mounted) return;
      AppNotification.show(
        context,
        '添加任务失败: $error',
        type: AppNotificationType.error,
      );
    }
  }

  /// ISO 周序号（周一副标题用）。
  int _isoWeekOfYear(DateTime date) {
    final day = calendarDateOnly(date);
    final dayOfYear = day.difference(DateTime(day.year, 1, 1)).inDays + 1;
    return ((dayOfYear - day.weekday + 10) / 7).floor();
  }

  /// 周/日时间轴草稿条上的「+ 新建日程」：以草稿条当前的起止时刻预填表单。
  /// 点空白本身只落草稿条（见 CalendarTimeline），不再直接进这里。
  Future<void> _addTaskAt(DateTime start, DateTime end) => _createTask(
    start,
    initialTime: TimeOfDay.fromDateTime(start),
    initialEnd: end,
  );

  /// 日模块时间轴空白处长按：直接在那个时刻落一条 1 小时的日程块
  /// （不弹表单），建完点块即可改名/改时间。
  ///
  /// 与点按（[_addTaskAt] 预填表单）分工：长按 = 立刻有块，点按 = 细调。
  /// 时长沿用「快速添加」的 1 小时口径；标题给默认值，仓储层拒绝空标题。
  Future<void> _quickCreateAt(DateTime start) async {
    final repo = _repo;
    if (repo == null) {
      AppNotification.show(
        context,
        _storageError ?? '本地数据库未就绪，请先重试',
        type: AppNotificationType.error,
      );
      return;
    }
    try {
      await repo.create(
        CalendarTaskDraft(
          title: '新建日程',
          start: start,
          end: start.add(const Duration(hours: 1)),
        ),
      );
      // 触感放在落库成功之后：仓储抛错时只报失败，不震。
      HapticFeedback.mediumImpact();
      await _reload();
      if (!mounted) return;
      final hh = start.hour.toString().padLeft(2, '0');
      final mm = start.minute.toString().padLeft(2, '0');
      AppNotification.show(
        context,
        '已添加 · ${start.month}月${start.day}日 $hh:$mm',
        type: AppNotificationType.success,
      );
    } catch (error) {
      if (!mounted) return;
      AppNotification.show(
        context,
        '添加任务失败: $error',
        type: AppNotificationType.error,
      );
    }
  }

  Future<void> _createTask(
    DateTime date, {
    TimeOfDay? initialTime,
    DateTime? initialEnd,
  }) async {
    if (_repo == null) {
      AppNotification.show(
        context,
        _storageError ?? '本地数据库未就绪，请先重试',
        type: AppNotificationType.error,
      );
      return;
    }
    final draft = await showCalendarTaskSheet(
      context,
      initialDate: date,
      initialTime: initialTime,
      initialEnd: initialEnd,
    );
    if (draft == null || !mounted) return;
    try {
      final created = await _repo!.create(draft);
      if (!mounted) return;
      // 提醒落系统通知栏（不阻塞数据刷新，失败只打日志）。
      await CalendarReminderScheduler.instance.syncTask(created);
      if (!mounted) return;
      // 表单里改了日期时把视图跟过去：否则任务建在另一天，用户在当前
      // 选中日看不到任何变化，观感就是「点了添加，任务消失了」。
      final day = calendarDateOnly(draft.start);
      setState(() {
        _selectedDate = day;
        _visibleMonth = DateTime(day.year, day.month, 1);
        _year = day.year;
      });
      await _reload();
      if (!mounted) return;
      final hh = draft.start.hour.toString().padLeft(2, '0');
      final mm = draft.start.minute.toString().padLeft(2, '0');
      AppNotification.show(
        context,
        draft.allDay
            ? '已添加 · ${day.month}月${day.day}日 全天'
            : '已添加 · ${day.month}月${day.day}日 $hh:$mm',
        type: AppNotificationType.success,
      );
    } catch (error) {
      if (!mounted) return;
      AppNotification.show(
        context,
        '添加任务失败: $error',
        type: AppNotificationType.error,
      );
    }
  }

  /// 点击任务卡打开编辑表单（对齐原型 openSheet({task})：点行编辑，
  /// 勾完成只由勾选圆点承担——旧行为「点行即勾完成」配合「隐藏已完成」
  /// 会表现为任务一点就消失）。
  Future<void> _editTask(CalendarTask task) async {
    final repo = _repo;
    if (repo == null || !mounted) return;
    final draft = await showCalendarTaskSheet(
      context,
      initialDate: task.start,
      initialTask: task,
    );
    if (draft == null || !mounted) return;
    try {
      final updated = task.copyWith(
        title: draft.title,
        notes: draft.notes,
        start: draft.start,
        end: draft.end,
        allDay: draft.allDay,
        priority: draft.priority,
        colorValue: draft.colorValue,
        reminderLeadMinutes: draft.reminderLeadMinutes,
        clearReminderLeadMinutes: draft.reminderLeadMinutes == null,
        reminderCount: draft.reminderCount,
        reminderIntervalMinutes: draft.reminderIntervalMinutes,
        repeatsAnnually: draft.repeatsAnnually,
      );
      await repo.update(updated);
      if (!mounted) return;
      await CalendarReminderScheduler.instance.syncTask(updated);
      // 单任务桌面小组件同步最新标题 / 时刻 / 完成态。
      unawaited(CalendarWidgetService.syncTask(updated));
      await _reload();
    } catch (error) {
      if (!mounted) return;
      AppNotification.show(
        context,
        '保存修改失败: $error',
        type: AppNotificationType.error,
      );
    }
  }

  /// 时间轴任务块上下拖拽改时长后回写。
  Future<void> _resizeTask(
    CalendarTask task,
    DateTime start,
    DateTime end,
  ) async {
    final repo = _repo;
    if (repo == null) return;
    if (start == task.start && end == task.end) return;
    try {
      final updated = task.copyWith(start: start, end: end);
      await repo.update(updated);
      if (!mounted) return;
      // 开始时刻变了，提醒时刻跟着重排。
      await CalendarReminderScheduler.instance.syncTask(updated);
      await _reload();
    } catch (error) {
      if (!mounted) return;
      AppNotification.show(
        context,
        '调整时间失败: $error',
        type: AppNotificationType.error,
      );
    }
  }

  Future<void> _toggleTask(CalendarTask task) async {
    final repo = _repo;
    if (repo == null) return;
    try {
      await repo.toggleCompleted(task);
      if (!mounted) return;
      final toggled = task.copyWith(
        completedAt: task.completed ? null : DateTime.now(),
        clearCompletedAt: task.completed,
      );
      // 完成即撤提醒；撤销完成按原配置重排。
      await CalendarReminderScheduler.instance.syncTask(toggled);
      // 单任务桌面小组件同步完成态。
      unawaited(CalendarWidgetService.syncTask(toggled));
      await _reload();
    } catch (error) {
      if (!mounted) return;
      AppNotification.show(
        context,
        '更新任务失败: $error',
        type: AppNotificationType.error,
      );
    }
  }

  Future<void> _deleteTask(CalendarTask task) async {
    final repo = _repo;
    if (repo == null) return;
    final confirmed = await showCalendarConfirm(
      context,
      title: '删除日程',
      message: '确定删除「${task.title}」吗？',
    );
    if (!confirmed || !mounted) return;
    try {
      await repo.delete(task.id);
      // 删除即撤掉已注册的系统提醒（撤销删除时会经编辑重新落提醒）。
      await CalendarReminderScheduler.instance.cancelTask(task.id);
      // 单任务桌面小组件转空态（绑定保留，撤销删除后重排时恢复）。
      unawaited(CalendarWidgetService.syncTask(null, taskId: task.id));
      await _reload();
      if (!mounted) return;
      // 删完给一条带「撤销」的通知：误删能救回来，不需要再做一次确认。
      // 撤销是破坏性动作的补救窗口，比默认的 2.6s 多留一倍时间。
      AppNotification.show(
        context,
        '已删除「${task.title}」',
        duration: const Duration(seconds: 5),
        action: '撤销',
        onAction: () => _restoreTask(task),
      );
    } catch (error) {
      if (!mounted) return;
      AppNotification.show(
        context,
        '删除日程失败: $error',
        type: AppNotificationType.error,
      );
    }
  }

  /// 撤销删除：按原任务内容重新建一条（仓储自增主键，原 id 不可复用）。
  ///
  /// `CalendarTaskDraft` 没有完成态字段、仓储 `create` 固定写未完成，
  /// 所以原任务是已完成的话，建完再补一次 update 把完成态写回去。
  Future<void> _restoreTask(CalendarTask task) async {
    final repo = _repo;
    if (repo == null) {
      if (!mounted) return;
      AppNotification.show(
        context,
        _storageError ?? '本地数据库未就绪，无法撤销',
        type: AppNotificationType.error,
      );
      return;
    }
    try {
      final created = await repo.create(
        CalendarTaskDraft(
          title: task.title,
          notes: task.notes,
          start: task.start,
          end: task.end,
          allDay: task.allDay,
          priority: task.priority,
          colorValue: task.colorValue,
          reminderLeadMinutes: task.reminderLeadMinutes,
          reminderCount: task.reminderCount,
          reminderIntervalMinutes: task.reminderIntervalMinutes,
        ),
      );
      if (task.completed) {
        await repo.update(created.copyWith(completedAt: task.completedAt));
      }
      if (!mounted) return;
      await CalendarReminderScheduler.instance.syncTask(
        task.completed
            ? created.copyWith(completedAt: task.completedAt)
            : created,
      );
      await _reload();
    } catch (error) {
      if (!mounted) return;
      AppNotification.show(
        context,
        '撤销失败: $error',
        type: AppNotificationType.error,
      );
    }
  }

  /// 任务块 / 任务行「⋯」弹出的悬浮卡片菜单：编辑 / 完成 / 删除。
  Future<void> _showTaskMenu(
    BuildContext anchorContext,
    CalendarTask task,
  ) async {
    final repo = _repo;
    if (repo == null) return;
    await showIosPopover(
      context: context,
      anchorContext: anchorContext,
      items: [
        IosPopoverItem(
          icon: Icons.edit_outlined,
          label: '编辑',
          onTap: () => _editTask(task),
        ),
        IosPopoverItem(
          icon: task.completed
              ? Icons.check_circle_outline
              : Icons.radio_button_unchecked,
          label: task.completed ? '取消完成' : '标记为已完成',
          onTap: () => _toggleTask(task),
        ),
        IosPopoverItem(
          icon: Icons.delete_outline,
          label: '删除',
          destructive: true,
          onTap: () => _deleteTask(task),
        ),
        IosPopoverItem(
          icon: Icons.add_to_home_screen_outlined,
          label: '添加到桌面',
          onTap: () =>
              unawaited(CalendarWidgetService.pinTask(task)),
        ),
      ],
    );
  }

  /// 顶栏「⋯」的日历设置：上滑弹窗，整张面板由全局件装配
  /// （IosSheet 抽屉 + IosSettingsCard 分组卡 + IosSettingsRow 行 + IosSwitch
  /// 开关），头部 ✕ / ✓ 圆钮不带投影（[IosSheet.buttonShadow] = false）。
  ///
  /// 旧版这里是贴锚点的悬浮卡片菜单（showIosPopover）；第 3 轮反馈
  /// 「设置上滑弹窗面板没有使用全局的组件，而且按钮不要阴影」。
  Future<void> _showSettings() async {
    await showIosSheet<void>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          // 开关行整行可点（与旧悬浮菜单一致）：点行 = 拨开关，写库 + 刷新。
          void setShowCompleted(bool value) {
            setSheetState(() => _showCompleted = value);
            setState(() => _showCompleted = value);
            unawaited(_persist(_showCompletedKey, value.toString()));
            unawaited(_reload());
          }

          void setMondayFirst(bool value) {
            setSheetState(() => _mondayFirst = value);
            setState(() => _mondayFirst = value);
            unawaited(_persist(_mondayFirstKey, value.toString()));
            unawaited(_reload());
          }

          return IosSheet(
            title: '日历设置',
            fillHeight: false,
            buttonShadow: false,
            confirmTooltip: '完成',
            onConfirm: () => Navigator.of(sheetContext).pop(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: IosSettingsCard(
                children: [
                  IosSettingsRow(
                    icon: Icons.check_circle_outline,
                    label: '显示已完成',
                    onTap: () => setShowCompleted(!_showCompleted),
                    trailing: IosSwitch(
                      value: _showCompleted,
                      onChanged: setShowCompleted,
                    ),
                  ),
                  IosSettingsRow(
                    icon: Icons.today_outlined,
                    label: '周一作为一周开始',
                    onTap: () => setMondayFirst(!_mondayFirst),
                    trailing: IosSwitch(
                      value: _mondayFirst,
                      onChanged: setMondayFirst,
                    ),
                  ),
                  IosSettingsRow(
                    icon: Icons.my_location_outlined,
                    label: '回到今天',
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      _goToday();
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /* ═══════════ 构建 ═══════════ */

  @override
  Widget build(BuildContext context) {
    final palette = CalendarPalette.of(context);
    // 面板按数据签名缓存：切页签只是 tab 状态变化，不算数据变化——若不
    // 缓存，每点一次页签都会把可达面板（年页 12 卡 × 42 格、周/日时间轴）
    // 整棵重建一遍，点击那一帧直接掉帧。签名变化（选中日/月份/任务/主题/
    // 视口…）时才重建。
    final panes = _buildPanes();
    // 键盘弹起时由 Scaffold 自身压缩 body，这里不再叠加 inset；键盘收起
    // 时把内容收在「浮层底栏 / 系统手势区」之上（独立路由没有底栏）。
    //
    // 用 View.viewInsets（原始平台值）而不是 MediaQuery：Scaffold 在
    // resizeToAvoidBottomInset=true 时会把 body 的 MediaQuery.viewInsets
    // 清成 0，子页面因此读不到键盘高度。MediaQuery.viewInsetsOf 只为
    // 订阅 inset 变化（键盘开合时重建本页）。
    MediaQuery.viewInsetsOf(context);
    final view = View.of(context);
    final keyboard = view.viewInsets.bottom / view.devicePixelRatio;
    final bottomPad = keyboard > 0
        ? 0.0
        : math.max(
            widget.bottomBarReserve,
            MediaQuery.paddingOf(context).bottom,
          );
    return Scaffold(
      backgroundColor: palette.background,
      body: SafeArea(
        bottom: false,
        // 顶栏整宽（原型 `.topbar` 贴窗口左右各 30），内容区单独收在
        // 1280 内居中（原型 `.viewport`）——两者缩进不同，不能共用一个框。
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomPad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTopbar(palette),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1280),
                    child: SizedBox(
                      width: double.infinity,
                      height: double.infinity,
                      child: ClipRect(
                        child: ValueListenableBuilder<double>(
                          valueListenable: _tabT,
                          builder: (context, t, _) {
                            return LayoutBuilder(
                              builder: (context, constraints) {
                                final w = math.max(1.0, constraints.maxWidth);
                                final tc = t.clamp(0.0, 4.0);
                                // 深度层叠：各面板独立 translate((i-tc)*w)。
                                // 命中区随偏移平移（active 面板 offset=0 恰好占满
                                // 可视区，相邻面板被自身边界拒绝），不会出现整排
                                // Row 的溢出或「只有第 0 页可点」的命中黑洞。
                                //
                                // morph 期间重排绘制顺序：目标面板放到最上层，
                                // 源面板压到最底层且保持不透明——目标面板以
                                // 不透明背景盖着源面板淡入，中途不会透出背景
                                // （两页各 50% 叠在背景上会整屏暗一下）。子节点
                                // 带稳定 Key，换序只改绘制顺序，不重建元素树。
                                return Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    for (final i in _paneOrder())
                                      Transform.translate(
                                        key: ValueKey<int>(i),
                                        // morph 期间源面板钉在活动位（offset 0），
                                        // 不被 tab 瞬跳平移出屏；否则 ghost 插入前
                                        // 会有一帧全屏空白。
                                        offset: Offset(
                                          i == _morphKeepPane
                                              ? 0
                                              : (i - tc) * w,
                                          0,
                                        ),
                                        child: SizedBox(
                                          width: w,
                                          height: constraints.maxHeight,
                                          child: _paneLayer(i, t, w, panes[i]),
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
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      floatingActionButton: _buildFabs(palette),
    );
  }

  /// 面板绘制顺序：morph 时源面板沉底、目标面板置顶。
  List<int> _paneOrder() {
    if (_morphKeepPane < 0 && _morphFadePane < 0) {
      return const <int>[0, 1, 2, 3, 4];
    }
    final order = <int>[0, 1, 2, 3, 4];
    if (_morphKeepPane >= 0) {
      order.remove(_morphKeepPane);
      order.insert(0, _morphKeepPane);
    }
    if (_morphFadePane >= 0) {
      order.remove(_morphFadePane);
      order.add(_morphFadePane);
    }
    return order;
  }

  List<Widget>? _panesCache;
  int? _panesCacheSig;

  List<Widget> _buildPanes() {
    final size = MediaQuery.sizeOf(context);
    final sig = Object.hash(
      _year,
      _visibleMonth,
      _selectedDate,
      _mondayFirst,
      _showCompleted,
      identityHashCode(_markedDates),
      identityHashCode(_yearMarkedDates),
      identityHashCode(_selectedDayTasks),
      identityHashCode(_weekTasks),
      identityHashCode(_agendaGroups),
      _loading,
      _storageError,
      _repo != null,
      // CalendarPalette.of 每次都是新对象，不能拿它做签名；取主题的
      // ColorScheme（ThemeData 不变时实例稳定）代表配色。
      identityHashCode(Theme.of(context).colorScheme),
      size.width,
      size.height,
      widget.bottomBarReserve,
    );
    final cached = _panesCache;
    if (cached != null && _panesCacheSig == sig) return cached;
    if (cached != null && _morphing && _morphFadePane >= 0) {
      // 容器变换启动帧：只重建目标面板。源面板被钉在活动位、数据其实没变，
      // 若跟着签名一起重建，年页 12 卡 × 42 格会整棵重铺——正好落在动画
      // 第一帧。其余面板此时在屏外，收尾统一刷新即可。
      final next = List<Widget>.of(cached);
      next[_morphFadePane] = RepaintBoundary(child: _buildPane(_morphFadePane));
      _panesCache = next;
      return next;
    }
    _panesCacheSig = sig;
    return _panesCache = <Widget>[
      for (var i = 0; i < 5; i++) RepaintBoundary(child: _buildPane(i)),
    ];
  }

  /// 页签层：远端（|i-t|>1.1）不绘制；近端按距离缩放/淡出/视差滞后。
  /// morph 期间目标面板（已瞬跳至活动位）由 [_paneFade] 驱动淡入，
  /// 与 ghost 转场同步（原型 paneM/paneY 的 opacity 动画）。
  ///
  /// [pane] 是 build 期缓存的 Widget 实例：逐帧只重建本方法里的
  /// Transform/Opacity（3~4 个 widget），面板内容一次都不 rebuild。
  ///
  /// 结构必须恒定：每页永远是同一条 `Transform → Opacity →
  /// Transform.scale → pane` 链，逐帧只改数值。任何「按状态返回不同
  /// 结构」的分支（曾用 `return pane` 省掉透明层）都会让面板子树在转场
  /// 起止帧被卸载重建——既丢状态，又必然掉一帧。
  Widget _paneLayer(int i, double t, double w, Widget pane) {
    final dRaw = (i - t).abs();
    final keeping = i == _morphKeepPane;
    final fading = i == _morphFadePane;

    final double dx;
    final double scale;
    final double baseOpacity;
    if (keeping || fading) {
      // morph：源/目标都钉在活动位，透明度交给通知器逐帧驱动。
      dx = 0;
      scale = 1;
      baseOpacity = 1;
    } else if (dRaw > 1.1) {
      // 远端面板保持挂载但完全透明：首次挂载留在启动/数据刷新时完成，
      // 不会在转场途中突然挂一棵 42 格子树造成掉帧。基位移已由外层
      // Transform 给出，这里不再叠加视差偏移。
      dx = 0;
      scale = 1;
      baseOpacity = 0;
    } else {
      final d = math.min(dRaw, 1.0);
      dx = (t.clamp(0.0, 4.0) - i) * w * 0.16 * (1 - d);
      scale = 1 - 0.06 * d * d;
      // 只在离场尾段淡出：两页都全屏且重叠时，若中途各留 50% 透明度，
      // 背景会从两页之间透出来——整屏先暗一下再亮回来，看起来就是
      // 「切页闪一下」。d<0.55 保持完全遮住屏幕，之后随离场自然淡出。
      baseOpacity = ((1 - d) / 0.45).clamp(0.0, 1.0);
    }

    return ValueListenableBuilder<double>(
      valueListenable: keeping
          ? _morphKeepFade
          : (fading ? _paneFade : _kPaneFull),
      builder: (context, k, child) => Transform.translate(
        offset: Offset(dx, 0),
        child: Opacity(
          opacity: (baseOpacity * k).clamp(0.0, 1.0),
          child: Transform.scale(
            scale: scale,
            alignment: const Alignment(0, -0.16), // origin 50% 42%
            child: child,
          ),
        ),
      ),
      child: pane,
    );
  }

  /// 普通面板的恒定「无附加透明度」源（ValueListenableBuilder 需要
  /// 一个永远不通知的对象；直接传 null 不行）。
  static final ValueNotifier<double> _kPaneFull = ValueNotifier<double>(1);

  Widget _buildPane(int index) {
    final palette = CalendarPalette.of(context);
    final weekStart = calendarWeekStart(
      _selectedDate,
      mondayFirst: _mondayFirst,
    );
    switch (index) {
      case 0:
        return _paneShell(
          palette: palette,
          title: '$_year年',
          subtitle: '全年 ${_yearMarkedDates.length} 天有安排',
          // 年网格汇聚与卡片错峰由 CalendarYearPane 内部监听通知器，
          // 这里不再逐帧重建整个年页（12 卡 × 42 格）。
          child: CalendarYearPane(
            year: _year,
            today: _today,
            markedDates: _yearMarkedDates,
            mondayFirst: _mondayFirst,
            palette: palette,
            cardKeys: _yearCardKeys,
            gridTransformListenable: _yearGridXform,
            staggerListenable: _yearStagger,
            staggerTarget: _staggerTarget,
            onYearChanged: (year) {
              if (_morphing) return;
              final days = calendarDaysInMonth(year, _visibleMonth.month);
              final day = math.min(_selectedDate.day, days);
              setState(() {
                _year = year;
                _selectedDate = DateTime(year, _visibleMonth.month, day);
                _visibleMonth = DateTime(year, _visibleMonth.month, 1);
              });
              unawaited(_reload());
            },
            onMonthTap: _morphToMonth,
          ),
        );
      case 1:
        return _paneShell(
          palette: palette,
          header: _buildMonthHeader(palette),
          child: KeyedSubtree(
            key: _monthPaneKey,
            child: CalendarMonthPane(
              month: _visibleMonth,
              selectedDate: _selectedDate,
              today: _today,
              markedDates: _markedDates,
              mondayFirst: _mondayFirst,
              palette: palette,
              collapse: _collapse,
              tasks: _selectedDayTasks,
              loading: _loading,
              storageAvailable: _repo != null,
              storageMessage: _storageError,
              onRetryStorage: _retryStorage,
              gridAreaKey: _monthGridAreaKey,
              cardKey: _monthCardKey,
              onCollapseDrive: _onCollapseDrive,
              onCollapseSettle: _onCollapseSettle,
              onFlipCommit: _flipMonth,
              onSelect: _selectDate,
              onToggleTask: _toggleTask,
              onEditTask: _editTask,
              onTaskMenu: _showTaskMenu,
              onAddTask: _addTask,
              onQuickAdd: _quickAddTask,
              rowHeight: calendarRowHeightFor(MediaQuery.sizeOf(context)),
            ),
          ),
        );
      case 2:
        final weekStart = calendarWeekStart(
          _selectedDate,
          mondayFirst: _mondayFirst,
        );
        final weekEnd = weekStart.add(const Duration(days: 6));
        return _paneShell(
          palette: palette,
          title:
              '${weekStart.month}月${weekStart.day}日 – '
              '${weekEnd.month}月${weekEnd.day}日',
          subtitle: '第 ${_isoWeekOfYear(weekStart)} 周 · 拖动空白处新建',
          actions: [
            CalendarPaneAction(
              icon: Icons.chevron_left,
              palette: palette,
              tooltip: '上一周',
              onTap: () =>
                  _shiftWeek(weekStart.subtract(const Duration(days: 7))),
            ),
            CalendarPaneAction(
              icon: Icons.chevron_right,
              palette: palette,
              tooltip: '下一周',
              onTap: () => _shiftWeek(weekStart.add(const Duration(days: 7))),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CalendarWeekStrip(
                weekBase: weekStart,
                selectedDate: _selectedDate,
                today: _today,
                mondayFirst: _mondayFirst,
                palette: palette,
                onShift: _shiftWeek,
                onSelect: _selectDate,
              ),
              CalendarAllDayChips(days: _weekTasks, palette: palette),
              Expanded(
                child: CalendarTimeline(
                  days: _weekTasks,
                  dayDates: [
                    for (var i = 0; i < 7; i++)
                      weekStart.add(Duration(days: i)),
                  ],
                  showNowLine: false,
                  palette: palette,
                  onToggle: _toggleTask,
                  onEdit: _editTask,
                  onCreateAt: _addTaskAt,
                  onTaskMenu: _showTaskMenu,
                  onResize: _resizeTask,
                ),
              ),
            ],
          ),
        );
      case 3:
        return _paneShell(
          palette: palette,
          title:
              '${_selectedDate.month}月${_selectedDate.day}日 '
              '${_kWeekdayCn[_selectedDate.weekday - 1]}',
          subtitle: '${_selectedDayTasks.length} 项安排 · 长按空白处直接新建',
          actions: [
            CalendarPaneAction(
              icon: Icons.chevron_left,
              palette: palette,
              tooltip: '前一天',
              onTap: () =>
                  _selectDate(_selectedDate.subtract(const Duration(days: 1))),
            ),
            CalendarPaneAction(
              icon: Icons.chevron_right,
              palette: palette,
              tooltip: '后一天',
              onTap: () =>
                  _selectDate(_selectedDate.add(const Duration(days: 1))),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CalendarWeekStrip(
                weekBase: weekStart,
                selectedDate: _selectedDate,
                today: _today,
                mondayFirst: _mondayFirst,
                palette: palette,
                onShift: _shiftWeek,
                onSelect: _selectDate,
              ),
              const SizedBox(height: 4),
              Expanded(
                child: CalendarTimeline(
                  days: [_selectedDayTasks],
                  dayDates: [_selectedDate],
                  showNowLine: _selectedDate == _today,
                  palette: palette,
                  onToggle: _toggleTask,
                  onEdit: _editTask,
                  onCreateAt: _addTaskAt,
                  onLongPressCreateAt: _quickCreateAt,
                  onTaskMenu: _showTaskMenu,
                  onResize: _resizeTask,
                ),
              ),
            ],
          ),
        );
      default:
        return _paneShell(
          palette: palette,
          title: '日程',
          subtitle: '${_agendaGroups.length} 天有安排',
          child: CalendarAgendaPane(
            groups: _agendaGroups,
            today: _today,
            palette: palette,
            loading: _loading,
            storageAvailable: _repo != null,
            storageMessage: _storageError,
            onRetry: _retryStorage,
            onToggle: _toggleTask,
            onEdit: _editTask,
            onMenu: _showTaskMenu,
          ),
        );
    }
  }

  /// 顶栏（原型 `.topbar`）：品牌 + 日期/农历副行、胶囊导航、动作按钮。
  ///
  /// ≥860px 三者同一行（胶囊收在 400 内），窄屏换行成「品牌行 / 胶囊行」。
  /// 顶栏副行的农历文案：今天不变，initState 算一次即可（原来每次
  /// build 都跑一遍 solar2lunar）。
  late final String _todayLunarText = _computeTodayLunarText();

  String _computeTodayLunarText() {
    final lunar = solar2lunar(_today.year, _today.month, _today.day);
    if (lunar == null) return '';
    return '${_chineseYear(lunar.lunarYear)}年 ${lunar.monthCn}${lunar.dayCn}';
  }

  /// 本月有安排的天数（按 月份 + 标记集合 缓存）：收展拖拽逐帧都要问一次，
  /// 不缓存就是每帧几十次 startsWith。
  int _markedInMonthCount() {
    final prefix =
        '${_visibleMonth.year}-'
        '${_visibleMonth.month.toString().padLeft(2, '0')}-';
    if (identical(_markedCountSet, _markedDates) &&
        _markedCountPrefix == prefix) {
      return _markedCountValue;
    }
    _markedCountSet = _markedDates;
    _markedCountPrefix = prefix;
    _markedCountValue = _markedDates
        .where((key) => key.startsWith(prefix))
        .length;
    return _markedCountValue;
  }

  Set<String>? _markedCountSet;
  String? _markedCountPrefix;
  int _markedCountValue = 0;

  Widget _buildTopbar(CalendarPalette palette) {
    final lunarText = _todayLunarText;
    final dateText =
        '${_today.year}年${_today.month}月${_today.day}日 '
        '${_kWeekdayCn[_today.weekday - 1]}';
    final brand = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '茶禅日历',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 21,
            height: 1.25,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
            color: palette.textPrimary,
          ),
        ),
        const SizedBox(height: 1),
        Text(
          lunarText.isEmpty
              ? '$dateText · 拖动、滑动、直接编辑'
              : '$dateText · $lunarText · 拖动、滑动、直接编辑',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            height: 1.4,
            color: palette.textSecondary.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
    final nav = CalendarCapsuleNav(
      tabs: const ['年', '月', '周', '日', '日程'],
      activeIndex: _tab,
      progress: _tabT,
      velocity: _tabV,
      onTap: _handleTabTap,
      palette: palette,
      padding: EdgeInsets.zero,
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CalendarPaneAction(
          icon: Icons.today_outlined,
          palette: palette,
          tooltip: '回到今天',
          onTap: _goToday,
        ),
        // Builder 取到按钮自己的 context：弹出菜单要贴这个按钮定位。
        CalendarPaneAction(
          key: const ValueKey('calendar.topbar.more'),
          icon: Icons.more_horiz,
          palette: palette,
          tooltip: '日历菜单',
          onTap: _showSettings,
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(30, 14, 30, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 860) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: brand),
                    actions,
                  ],
                ),
                const SizedBox(height: 10),
                nav,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: brand),
              SizedBox(
                width: math.min(400, constraints.maxWidth * 0.44),
                child: nav,
              ),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }

  /// 页签外壳：页头（标题 + 副标题 + 控件）+ 内容区（原型 `.pane`）。
  Widget _paneShell({
    required CalendarPalette palette,
    required Widget child,
    Widget? header,
    String title = '',
    String? subtitle,
    List<Widget> actions = const <Widget>[],
  }) {
    final wide = MediaQuery.sizeOf(context).width >= 861;
    return Container(
      color: palette.background,
      padding: EdgeInsets.symmetric(horizontal: wide ? 1 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header ??
              CalendarPaneHeader(
                title: title,
                subtitle: subtitle,
                palette: palette,
                actions: actions,
              ),
          Expanded(child: child),
        ],
      ),
    );
  }

  /// 月页页头：标题随收展在「2026年 11月 / 11月 · 第 1 周」间切换，
  /// 控件为「上一月 / 下一月 / 收展」（原型 `.pctl`）。
  ///
  /// 性能约定：标题/副标题只在收展跨过 0.5 阈值时重建（[_collapsedFlag]），
  /// 逐帧变化的只有收展箭头的角度（[_CollapseAction] 自己监听）——
  /// 否则整条页头连同三个按钮每帧都要重建一遍。
  ///
  /// 两串文案用 [_MonthHeaderText] 交叉淡变而不是硬切：跨阈值那一刻
  /// 整串字突然换掉是「抖一下」的主要来源之一。
  Widget _buildMonthHeader(CalendarPalette palette) {
    return ValueListenableBuilder<bool>(
      valueListenable: _collapsedFlag,
      builder: (context, collapsed, _) {
        final markedInMonth = _markedInMonthCount();
        final expandedTitle = '${_visibleMonth.year}年 ${_visibleMonth.month}月';
        final expandedSubtitle =
            '${_lunarMonthText()} · 本月 $markedInMonth 天有安排';
        final collapsedTitle =
            '${_visibleMonth.month}月 · 第${_selectedWeekOfMonth()}周';
        const collapsedSubtitle = '收起态 · 上滑展开整月';
        return CalendarPaneHeader(
          title: collapsed ? collapsedTitle : expandedTitle,
          subtitle: collapsed ? collapsedSubtitle : expandedSubtitle,
          crossfade: _MonthHeaderText(
            collapse: _collapse,
            expandedTitle: expandedTitle,
            expandedSubtitle: expandedSubtitle,
            collapsedTitle: collapsedTitle,
            collapsedSubtitle: collapsedSubtitle,
            palette: palette,
          ),
          palette: palette,
          actions: [
            CalendarPaneAction(
              icon: Icons.chevron_left,
              palette: palette,
              tooltip: '上一月',
              onTap: () => _stepMonth(-1),
            ),
            CalendarPaneAction(
              icon: Icons.chevron_right,
              palette: palette,
              tooltip: '下一月',
              onTap: () => _stepMonth(1),
            ),
            _CollapseAction(
              collapse: _collapse,
              collapsed: collapsed,
              palette: palette,
              onTap: () => _collapseSpring.to(collapsed ? 1 : 0),
            ),
          ],
        );
      },
    );
  }

  int _selectedWeekOfMonth() {
    final first = DateTime(_visibleMonth.year, _visibleMonth.month, 1);
    final start = calendarWeekStart(first, mondayFirst: _mondayFirst);
    final offset = _selectedDate.difference(start).inDays;
    final rows =
        ((first.difference(start).inDays +
                    calendarDaysInMonth(
                      _visibleMonth.year,
                      _visibleMonth.month,
                    )) /
                7)
            .ceil();
    final week = (offset ~/ 7).clamp(0, math.max(0, rows - 1));
    return week.toInt() + 1;
  }

  String _lunarMonthText() {
    final lunar = solar2lunar(_visibleMonth.year, _visibleMonth.month, 1);
    if (lunar == null) return '';
    return '${_chineseYear(lunar.lunarYear)}年';
  }

  static const List<String> _kCnDigits = [
    '〇',
    '一',
    '二',
    '三',
    '四',
    '五',
    '六',
    '七',
    '八',
    '九',
  ];

  /// 汉字年份（原型 `yearCn`：二零二六年）。
  static String _chineseYear(int year) =>
      year.toString().split('').map((d) => _kCnDigits[int.parse(d)]).join();

  void _stepMonth(int delta) {
    final next = DateTime(_visibleMonth.year, _visibleMonth.month + delta, 1);
    _flipMonth(next);
  }

  /// 页头「收展」按钮的稳定 Key（与卡片抓手区分）。
  static const Key kCalendarPaneCollapseKey = Key('calendar.pane.collapse');

  static const List<String> _kWeekdayCn = [
    '星期一',
    '星期二',
    '星期三',
    '星期四',
    '星期五',
    '星期六',
    '星期日',
  ];

  Widget _buildFabs(CalendarPalette palette) {
    // 主壳的悬浮底栏以 Stack 叠在页面之上。钉在底栏时页面内容已整体收在
    // 底栏之上（widget.bottomBarReserve），FAB 再抬高到日面板「快速添加」
    // 之上（否则会盖住输入框右侧的提交按钮）；独立路由没有底栏，FAB 仍
    // 抬高到快速添加之上。
    final bottom = widget.bottomBarReserve > 0
        ? widget.bottomBarReserve + 68
        : QuickNavBottomBar.barHeight + QuickNavBottomBar.barBottomGap + 24;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _CalendarFab(
            size: 44,
            color: palette.surfaceAlt,
            border: Border.all(color: palette.divider),
            shadowBlur: 12,
            shadowOffsetY: 5,
            onTap: _goToday,
            child: Text(
              '今',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: palette.danger,
              ),
            ),
          ),
          const SizedBox(height: 12),
          _CalendarFab(
            key: const ValueKey('calendar.fab.add'),
            size: 52,
            color: palette.accent,
            shadowBlur: 14,
            shadowOffsetY: 6,
            onTap: _addTask,
            child: Icon(Icons.add, size: 26, color: palette.onAccent),
          ),
        ],
      ),
    );
  }
}

/// 月页页头的交叉淡变文字：收展跨阈值时两串文案按连续进度互相消长，
/// 而不是整串硬切。两串都常驻（各自 RepaintBoundary），逐帧只改透明度。
class _MonthHeaderText extends StatelessWidget {
  const _MonthHeaderText({
    required this.collapse,
    required this.expandedTitle,
    required this.expandedSubtitle,
    required this.collapsedTitle,
    required this.collapsedSubtitle,
    required this.palette,
  });

  final ValueListenable<double> collapse;
  final String expandedTitle;
  final String expandedSubtitle;
  final String collapsedTitle;
  final String collapsedSubtitle;
  final CalendarPalette palette;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: collapse,
      builder: (context, raw, _) {
        // 0.35..0.65 之间完成切换：阈值两侧各留一段纯显示区，避免弹簧
        // 在 0.5 附近来回时文字反复闪。
        final p = calendarClamp01(raw);
        final t = ((p - 0.35) / 0.3).clamp(0.0, 1.0);
        // t 随展开进度增大：展开态（p=1）显示展开文案，收起态显示收起文案。
        // 入树条件 = 谁可见谁在树里（展开串 t>0、收起串 t<1）：两端各只挂
        // 当前态那一串，opacity=0 的那串不进树——测试与无障碍按「树里有没有
        // 这串字」判断状态；中间段两串同在交叉淡变。两串结构相同（title +
        // subtitle），Stack 高度全程不变。
        return Stack(
          alignment: Alignment.centerLeft,
          children: [
            if (t > 0)
              Opacity(
                opacity: t,
                child: _pair(expandedTitle, expandedSubtitle),
              ),
            if (t < 1)
              Opacity(
                opacity: 1 - t,
                child: _pair(collapsedTitle, collapsedSubtitle),
              ),
          ],
        );
      },
    );
  }

  Widget _pair(String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 25,
            height: 1.2,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
            color: palette.textPrimary,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.3,
              color: palette.textSecondary.withValues(alpha: 0.72),
            ),
          ),
        ),
      ],
    );
  }
}

/// 页头收展按钮：箭头角度逐帧随收展变化，但只重建它自己。
class _CollapseAction extends StatelessWidget {
  const _CollapseAction({
    required this.collapse,
    required this.collapsed,
    required this.palette,
    required this.onTap,
  });

  final ValueListenable<double> collapse;
  final bool collapsed;
  final CalendarPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: collapse,
      builder: (context, raw, _) => CalendarPaneAction(
        key: _CalendarPageState.kCalendarPaneCollapseKey,
        icon: Icons.keyboard_arrow_down,
        palette: palette,
        tooltip: collapsed ? '展开整月' : '收起为单周',
        angle: math.pi * (1 - calendarClamp01(raw)),
        onTap: onTap,
      ),
    );
  }
}

/// FAB 通用壳：按压缩放 .92（原型）+ 阴影随按压收缩，抬手回弹。
class _CalendarFab extends StatefulWidget {
  const _CalendarFab({
    super.key,
    required this.size,
    required this.color,
    required this.onTap,
    required this.child,
    this.border,
    this.shadowBlur = 14,
    this.shadowOffsetY = 6,
  });

  final double size;
  final Color color;
  final Border? border;
  final double shadowBlur;
  final double shadowOffsetY;
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_CalendarFab> createState() => _CalendarFabState();
}

class _CalendarFabState extends State<_CalendarFab> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final palette = CalendarPalette.of(context);
    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.92 : 1,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutBack,
        child: Container(
          width: widget.size,
          height: widget.size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
            border: widget.border,
            boxShadow: [
              BoxShadow(
                color: palette.shadow,
                blurRadius: _pressed
                    ? widget.shadowBlur * 0.5
                    : widget.shadowBlur,
                offset: Offset(
                  0,
                  _pressed ? widget.shadowOffsetY * 0.5 : widget.shadowOffsetY,
                ),
              ),
            ],
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
