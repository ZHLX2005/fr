import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../domain/calendar_date_utils.dart';
import '../domain/calendar_lunar.dart';
import '../domain/calendar_task.dart';
import 'calendar_motion.dart';
import 'calendar_palette.dart';
import 'calendar_task_list.dart';

/// 月视图：双态（收起 = 单周行 + 任务面板 / 展开 = 整月网格）+
/// 纵向跟手收展（k205/c29 弹簧吸附 + 指数阻力）+ 横向翻月轮盘。
class CalendarMonthPane extends StatefulWidget {
  const CalendarMonthPane({
    super.key,
    required this.month,
    required this.selectedDate,
    required this.today,
    required this.markedDates,
    required this.mondayFirst,
    required this.palette,
    required this.collapse,
    required this.tasks,
    required this.loading,
    required this.storageAvailable,
    this.storageMessage,
    required this.onCollapseDrive,
    required this.onCollapseSettle,
    required this.onFlipCommit,
    required this.onSelect,
    required this.onToggleTask,
    required this.onEditTask,
    required this.onDeleteTask,
    required this.onAddTask,
    required this.onQuickAdd,
    this.onRetryStorage,
    this.gridAreaKey,
    this.cardKey,
    this.rowHeight = kCalendarRowHeight,
  });

  final DateTime month;
  final DateTime selectedDate;
  final DateTime today;
  final Set<String> markedDates;
  final bool mondayFirst;
  final CalendarPalette palette;

  /// 0..1 之外的值保留（拖拽越界时映射为阻力位移）。
  final ValueListenable<double> collapse;
  final List<CalendarTask> tasks;
  final bool loading;
  final bool storageAvailable;
  final String? storageMessage;
  final ValueChanged<double> onCollapseDrive;
  final void Function(double target, double velocity, bool fromDrag)
  onCollapseSettle;
  final ValueChanged<DateTime> onFlipCommit;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<CalendarTask> onToggleTask;
  final ValueChanged<CalendarTask> onEditTask;
  final ValueChanged<CalendarTask> onDeleteTask;

  /// 打开完整新建表单（标题 / 日期 / 时间 / 全天 / 备注）。
  final VoidCallback onAddTask;

  /// 日面板底部「快速添加到 X月X日」：只提交标题，时间由页面侧排布。
  final ValueChanged<String> onQuickAdd;

  final VoidCallback? onRetryStorage;

  /// 月历网格区（weekday 表头之下、抓手之上）的 key，供容器变换
  /// 测量终态矩形——对应原型的 #mArea，不含周条/任务面板。
  final GlobalKey? gridAreaKey;

  /// 月历**整卡**（周条+网格+抓手，原型 `.mleft`）外框的 key。
  ///
  /// 月→年 morph 的 ghost 从整卡矩形起飞（原型量的是 `.mleft` 而非
  /// `#mArea`）——只从网格区起飞会让缩小的只有网格，周条/抓手原地
  /// 硬切，整页看起来不同步。
  final GlobalKey? cardKey;

  /// 单行行高（原型 `--row-h`：窄屏 52，宽屏按视口高 58/62/68/76）。
  final double rowHeight;

  @override
  State<CalendarMonthPane> createState() => _CalendarMonthPaneState();
}

class _CalendarMonthPaneState extends State<CalendarMonthPane>
    with TickerProviderStateMixin {
  late CalendarSpring _flipSpring;
  final ValueNotifier<double> _flipT = ValueNotifier<double>(0);
  final CalendarVelocitySampler _velocity = CalendarVelocitySampler();

  double? _dragStart;
  double _collapseBase = 1;
  double? _flipStart;
  int _flipDir = 1;
  DateTime? _shadowMonth;
  DateTime? _pendingMonth;
  bool _flipDragging = false;
  bool _collapseDragging = false;

  /// 纵向拖拽是否已越过死区（越过后才开始驱动收展）。
  bool _collapseArmed = false;

  /// 月历网格区宽度：布局期由 LayoutBuilder 写入，供翻月位移与拖拽换算。
  double _gridWidth = 0;

  /// 行数的连续值。月份行数在 4/5/6 之间变化，直接用整数会让月历区
  /// 高度在翻月提交那一帧跳 56px；走弹簧后高度连续变化。
  final ValueNotifier<double> _rowsT = ValueNotifier<double>(0);
  late final CalendarSpring _rowsSpring;

  int get _rows => _rowsFor(widget.month);

  /// 拖拽换算基准：手势开始时锁定，拖拽期间不随行数弹簧漂移——
  /// 否则翻月后行数还在过渡时拖收展，手指位移对应的收展量会跟着变，
  /// 跟手关系被破坏。
  double get _range =>
      math.max(1.0, _rows * widget.rowHeight - widget.rowHeight);

  int _rowsFor(DateTime month) {
    final first = DateTime(month.year, month.month, 1);
    final start = calendarWeekStart(first, mondayFirst: widget.mondayFirst);
    final offset = first.difference(start).inDays;
    return ((offset + calendarDaysInMonth(month.year, month.month)) / 7).ceil();
  }

  @override
  void initState() {
    super.initState();
    _flipSpring = CalendarSpring(
      vsync: this,
      description: kCalendarFlipSpring,
      onUpdate: _onFlipTick,
    );
    _rowsSpring = CalendarSpring(
      vsync: this,
      description: kCalendarCollapseSpring,
      onUpdate: () => _rowsT.value = _rowsSpring.value,
    );
    _rowsSpring.jump(_rows.toDouble());
    _rowsT.value = _rows.toDouble();
  }

  @override
  void dispose() {
    _flipSpring.dispose();
    _rowsSpring.dispose();
    _rowsT.dispose();
    _flipT.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CalendarMonthPane old) {
    super.didUpdateWidget(old);
    if (widget.month != old.month) {
      // 行数变了：弹簧过渡到新月行数（不是瞬跳）。
      if (_rowsFor(old.month) != _rows) {
        _rowsSpring.to(_rows.toDouble());
      }
      // 翻月提交后的外部状态变更：轮盘复位。
      if (_pendingMonth != null && !_flipDragging) {
        _flipSpring.stop();
        _flipSpring.jump(0);
        _shadowMonth = null;
        _pendingMonth = null;
        _flipT.value = 0;
      }
    }
    if (widget.rowHeight != old.rowHeight) {
      // 行高随视口变化：直接落位（不是用户手势触发，不该有动效）。
      _rowsSpring.jump(_rows.toDouble());
      _rowsT.value = _rows.toDouble();
    }
  }

  void _onFlipTick() {
    _flipT.value = _flipSpring.value;
    if (_flipDragging) return;
    if (_flipSpring.value >= 0.999 && _pendingMonth != null) {
      final pending = _pendingMonth!;
      _flipSpring.stop();
      _flipSpring.jump(0);
      _shadowMonth = null;
      _pendingMonth = null;
      _flipT.value = 0;
      widget.onFlipCommit(pending);
    } else if (_flipSpring.value <= 0.001 &&
        _shadowMonth != null &&
        _flipSpring.lastToTarget < 0.5) {
      _flipSpring.stop();
      _flipSpring.jump(0);
      setState(() {
        _shadowMonth = null;
        _pendingMonth = null; // 未过阈值回弹：清掉残留目标，防后续误 commit。
      });
    }
  }

  /* ───────────── 纵向：收起 / 展开 ───────────── */

  void _onVerticalStart(DragStartDetails d) {
    _collapseDragging = true;
    _collapseArmed = false;
    _dragStart = d.localPosition.dy;
    _collapseBase = widget.collapse.value;
    _velocity.reset(0);
    if (!_flipDragging && _flipSpring.isAnimating) {
      _flipSpring.stop();
      _flipSpring.jump(_pendingMonth != null ? 1 : 0);
    }
  }

  void _onVerticalUpdate(DragUpdateDetails d) {
    final startY = _dragStart;
    if (startY == null) return;
    final dy = d.localPosition.dy - startY;
    // 死区内不驱动：旧实现直接算 drive = dy ∓ deadZone，手指刚动 1px
    // 就得到 -3 —— 内容先反向走 3px 再跟上，起手必抖一下。
    // 越死区后一次性扣掉死区宽度（不做逐帧补偿），位移与手指 1:1。
    if (!_collapseArmed) {
      if (dy.abs() <= kCalendarDragDeadZone) return;
      _collapseArmed = true;
      _dragStart = startY + dy.sign * kCalendarDragDeadZone;
    }
    final drive = d.localPosition.dy - _dragStart!;
    _velocity.add(dy);
    widget.onCollapseDrive(_collapseBase + drive / _range);
  }

  void _onVerticalEnd(DragEndDetails d) {
    if (!_collapseDragging) return;
    _collapseDragging = false;
    _dragStart = null;
    final velocity = (d.primaryVelocity ?? 0) / 1000; // px/ms，向下为正
    // 投射必须基于「当前」收展值：用拖拽起点值会让慢速拖拽（速度≈0）
    // 永远吸附回起点，表现为「怎么拖都不收起」。
    final current = calendarClamp01(widget.collapse.value);
    final proj = calendarProject(current, velocity, _range);
    widget.onCollapseSettle(proj > 0.5 ? 1 : 0, velocity * 1000 / _range, true);
  }

  void _toggleCollapse() {
    final raw = calendarClamp01(widget.collapse.value);
    widget.onCollapseSettle(raw > 0.5 ? 0 : 1, 0, false);
  }

  /* ───────────── 横向：翻月轮盘 ───────────── */

  void _onHorizontalStart(DragStartDetails d) {
    _flipStart = d.localPosition.dx;
    _velocity.reset(0);
    if (_flipSpring.isAnimating) {
      _flipSpring.stop();
      _flipSpring.jump(_pendingMonth != null ? 1 : 0);
    }
  }

  void _onHorizontalUpdate(DragUpdateDetails d) {
    final startX = _flipStart;
    if (startX == null) return;
    final dx = d.localPosition.dx - startX;
    _velocity.add(dx);
    final width = _areaWidth();
    if (!_flipDragging) {
      if (dx.abs() <= 6) return;
      setState(() {
        _flipDragging = true;
        _flipDir = dx < 0 ? 1 : -1;
        // shadow = 待进入的目标月（从对侧滑入）；当前月由主层滑出。
        _shadowMonth = DateTime(
          widget.month.year,
          widget.month.month + _flipDir,
          1,
        );
        _pendingMonth = _shadowMonth;
      });
    }
    _flipSpring.jump(calendarClamp01(dx.abs() / width));
  }

  void _onHorizontalEnd(DragEndDetails d) {
    final width = _areaWidth();
    final velocity = (d.primaryVelocity ?? 0) / 1000;
    final proj = calendarProject(_flipT.value, velocity.abs(), width);
    _flipDragging = false;
    _flipStart = null;
    if (_pendingMonth != null && (proj > 0.5 || velocity.abs() > 0.35)) {
      _flipSpring.to(1, velocity: calendarNormalizedVelocity(velocity, width));
    } else {
      _flipSpring.to(0);
    }
  }

  double _areaWidth() {
    if (_gridWidth > 0) return _gridWidth;
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      return math.max(1.0, box.size.width);
    }
    return 358;
  }

  /* ───────────── 渲染 ───────────── */

  @override
  Widget build(BuildContext context) {
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    final header = widget.mondayFirst
        ? weekdays
        : ['日', ...weekdays.sublist(0, 6)];
    // 原型 `.mbody`：≥861px 两栏（月历卡片 + 日面板），窄屏单栏上下排。
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 861;
        // 月历卡片自带 RepaintBoundary（含 44px 模糊投影）：收展/翻月逐帧
        // 只重绘这一块，不会连带整页重录。
        final card = RepaintBoundary(child: _buildGridCard(header));
        // 日面板自带 RepaintBoundary：月历收展/翻月逐帧重绘不会带着
        // 任务列表与快速添加输入框一起重录。
        final panel = RepaintBoundary(child: _buildDayPanel(context));
        if (!wide) {
          // 键盘弹起时把整块高度让给日面板。月历卡片是固定高度，硬留在
          // 上面会把日面板挤到几十像素（实测溢出 59px），快速添加输入框
          // 被裁到可视区外——用户看到的就是「点一下，输入框不见了」。
          // 面板本身用 Key 钉住，进出键盘模式不重建、不丢焦点。
          //
          // 键盘高度取 View.viewInsets（原始平台值）：Scaffold 在
          // resizeToAvoidBottomInset=true 时会把 body 的 MediaQuery
          // .viewInsets 清零，按 MediaQuery 判断永远读不到键盘。
          MediaQuery.viewInsetsOf(context); // 订阅开合
          final view = View.of(context);
          final keyboard = view.viewInsets.bottom / view.devicePixelRatio;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (keyboard == 0)
                KeyedSubtree(
                  key: const ValueKey('calendar.monthCard'),
                  child: card,
                ),
              if (keyboard == 0) const SizedBox(height: 14),
              Expanded(key: const ValueKey('calendar.panel'), child: panel),
            ],
          );
        }
        final panelWidth = (constraints.maxWidth * 0.27).clamp(264.0, 330.0);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: card),
            const SizedBox(width: 14),
            SizedBox(
              width: panelWidth,
              height: constraints.maxHeight,
              child: panel,
            ),
          ],
        );
      },
    );
  }

  /// 卡片外观（原型 `.card`）：surface 底 + 1px line 边 + 22 圆角 + 大投影。
  BoxDecoration _cardDecoration() => BoxDecoration(
    color: widget.palette.surface,
    borderRadius: BorderRadius.circular(22),
    border: Border.all(color: widget.palette.divider),
    boxShadow: [
      BoxShadow(
        color: widget.palette.shadow,
        blurRadius: 44,
        offset: const Offset(0, 18),
      ),
    ],
  );

  /// 月历卡片（原型 `.mleft`）：周条 + 网格 + 抓手。
  ///
  /// 性能约定：两层网格内容与翻月层都在 build 期建好并以 Widget 实例缓存，
  /// 收展/翻月逐帧只重建外层 SizedBox 与 Transform——格子一次都不动。
  Widget _buildGridCard(List<String> header) {
    final mainGrid = CalendarMonthGridContent(
      month: widget.month,
      selectedDate: widget.selectedDate,
      today: widget.today,
      markedDates: widget.markedDates,
      mondayFirst: widget.mondayFirst,
      palette: widget.palette,
      rowHeight: widget.rowHeight,
      collapse: widget.collapse.value,
      collapseListenable: widget.collapse,
      onDayTap: widget.onSelect,
    );
    final shadowMonth = _shadowMonth;
    final shadowGrid = shadowMonth == null
        ? null
        : CalendarMonthGridContent(
            month: shadowMonth,
            selectedDate: widget.selectedDate,
            today: widget.today,
            markedDates: widget.markedDates,
            mondayFirst: widget.mondayFirst,
            palette: widget.palette,
            rowHeight: widget.rowHeight,
            collapse: widget.collapse.value,
            collapseListenable: widget.collapse,
            ignoreDayTap: true,
          );
    final flipStack = ValueListenableBuilder<double>(
      valueListenable: _flipT,
      builder: (context, flip, _) {
        final width = math.max(1.0, _gridWidth);
        return Stack(
          children: [
            // shadow：待进入的月份，从翻页方向对侧滑入
            // （flip 0→1 时 offset dir*w*(1-flip)：+w → 0）。
            // RepaintBoundary 必须在 Transform **内部**：外层包 boundary
            // 时翻月位移落在 boundary 内部，每帧都在新的小数偏移上重新
            // 光栅化，文字 glyph 逐帧重新对齐到像素网格 = 文字「游动」。
            // 放进内部后内容只光栅化一次，位移只改合成矩阵。
            if (shadowGrid != null)
              Positioned.fill(
                child: Transform.translate(
                  offset: Offset(_flipDir * width * (1 - flip), 0),
                  child: RepaintBoundary(child: shadowGrid),
                ),
              ),
            // 主层：当前月份，翻页时向方向侧滑出
            // （flip 0→1 时 offset -dir*w*flip：0 → -w）；
            // 静止态 flip=0 → offset 0，网格原位可见。
            Positioned.fill(
              child: Transform.translate(
                offset: Offset(-_flipDir * width * flip, 0),
                child: RepaintBoundary(child: mainGrid),
              ),
            ),
          ],
        );
      },
    );
    return Container(
      key: widget.cardKey,
      decoration: _cardDecoration(),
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
                          color: widget.palette.textSecondary.withValues(
                            alpha: 0.72,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          // 月历区：高度随收展弹簧联动，内部支持纵向收展 / 横向翻月。
          // 同时监听行数弹簧：翻月后行数 4/5/6 变化时高度连续过渡。
          //
          // 高度必须走 layout：下方抓手与日面板要跟着上下移动（试过固定
          // 高度 + ClipRect 裁剪，抓手会停在整月下方，布局错）。因此这里
          // 做两件事来压住取整抖动：
          // 1. 高度对齐到物理像素——Flutter 本来就会取整，显式对齐避免
          //    「逻辑高度连续、实际尺寸阶梯」造成的文字基线跳动；
          // 2. 末段微颤由 CalendarSpring 的像素级容差 + snapToEnd 砍掉
          //    （实测每条弹簧有 13~18 帧在 <1px 幅度上空转）。
          ValueListenableBuilder<double>(
            valueListenable: widget.collapse,
            builder: (context, raw, _) {
              final p = calendarClamp01(raw);
              return ValueListenableBuilder<double>(
                valueListenable: _rowsT,
                builder: (context, rows, _) {
                  final full = rows * widget.rowHeight;
                  final height = calendarSnapToPixel(
                    widget.rowHeight + (full - widget.rowHeight) * p,
                  );
                  return GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onVerticalDragStart: _onVerticalStart,
                    onVerticalDragUpdate: _onVerticalUpdate,
                    onVerticalDragEnd: _onVerticalEnd,
                    onHorizontalDragStart: _onHorizontalStart,
                    onHorizontalDragUpdate: _onHorizontalUpdate,
                    onHorizontalDragEnd: _onHorizontalEnd,
                    child: ClipRect(
                      child: SizedBox(
                        key: widget.gridAreaKey,
                        height: height,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            // 布局期记下网格区宽度供翻月位移用，免去逐帧
                            // context.findRenderObject()。
                            _gridWidth = constraints.maxWidth;
                            // 不在这里包 RepaintBoundary：翻月位移的
                            // Transform 在它内部，boundary 包在外面会让
                            // 位移落进 boundary 内部（文字逐帧重光栅化）。
                            // 各层的 boundary 已下沉到各自 Transform 内部。
                            return flipStack;
                          },
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
          // 抓手：点按切换收展，拖拽跟手。
          GestureDetector(
            key: kCalendarMonthHandleKey,
            behavior: HitTestBehavior.opaque,
            onTap: _toggleCollapse,
            onVerticalDragStart: _onVerticalStart,
            onVerticalDragUpdate: _onVerticalUpdate,
            onVerticalDragEnd: _onVerticalEnd,
            child: SizedBox(
              height: 30,
              child: ValueListenableBuilder<double>(
                valueListenable: widget.collapse,
                builder: (context, raw, _) {
                  final p = calendarClamp01(raw);
                  return Center(
                    child: Transform.rotate(
                      angle: math.pi * (1 - p),
                      child: Icon(
                        Icons.keyboard_arrow_down,
                        size: 22,
                        color: widget.palette.textSecondary,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 日面板（原型 `.dpanel`）：日期头 + 农历 + 任务列表 + 快速添加。
  Widget _buildDayPanel(BuildContext context) {
    final selected = widget.selectedDate;
    final lunar = solar2lunar(selected.year, selected.month, selected.day);
    final lunarLabel = lunar == null
        ? ''
        : '${_chineseYear(lunar.lunarYear)}年 ${lunar.monthCn}${lunar.dayCn}';
    return Container(
      decoration: _cardDecoration(),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 日期头：点按/拖拽同样可切换收展（与卡片区域手势一致）。
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleCollapse,
            onVerticalDragStart: _onVerticalStart,
            onVerticalDragUpdate: _onVerticalUpdate,
            onVerticalDragEnd: _onVerticalEnd,
            child: _TaskPanelHeader(
              selectedDate: selected,
              tasks: widget.tasks,
              palette: widget.palette,
              onAdd: widget.onAddTask,
            ),
          ),
          if (lunarLabel.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: Text(
                lunarLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: widget.palette.accent),
              ),
            ),
          Expanded(
            // 底部为悬浮 FAB / 悬浮底栏预留的空白放在滚动视口之外：只缩小
            // 可视区，不计入内容高度——装饰性留白不得制造可滚动量，否则
            // 空面板也能被拖出回弹。
            child: Padding(
              padding: EdgeInsets.only(
                bottom: 108 + MediaQuery.paddingOf(context).bottom,
              ),
              child: _PanelScroll(
                collapse: widget.collapse,
                collapseRange: _range,
                onCollapseDrive: widget.onCollapseDrive,
                onCollapseSettle: widget.onCollapseSettle,
                child: CalendarTaskList(
                  tasks: widget.tasks,
                  loading: widget.loading,
                  palette: widget.palette,
                  storageAvailable: widget.storageAvailable,
                  storageMessage: widget.storageMessage,
                  onRetry: widget.onRetryStorage,
                  onToggle: widget.onToggleTask,
                  onEdit: widget.onEditTask,
                  onDelete: widget.onDeleteTask,
                ),
              ),
            ),
          ),
          _CalendarQuickAdd(
            palette: widget.palette,
            date: selected,
            enabled: widget.storageAvailable,
            onSubmit: widget.onQuickAdd,
          ),
        ],
      ),
    );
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

  /// 农历年份用汉字数字（原型 `yearCn`：二零二六）。
  static String _chineseYear(int year) =>
      year.toString().split('').map((d) => _kCnDigits[int.parse(d)]).join();
}

/// 月页任务面板的滚动层（原型 makeKinetic 的 Flutter 落地）。
///
/// 与原生 ListView 的差别正是本次要修的冲突点：
/// · 内容不溢出（含完全无内容）时不可滚动，纵向拖拽整段驱动月历收展；
/// · 内容溢出时先滚动内容，到达上/下端点后的剩余位移才交接给收展；
/// · 松手按指数摩擦滑行（τ≈320ms，与原型同参），滑行越界即停在端点，
///   越界用 k170/c26 弹簧回弹。
class _PanelScroll extends StatefulWidget {
  const _PanelScroll({
    required this.child,
    required this.collapse,
    required this.collapseRange,
    required this.onCollapseDrive,
    required this.onCollapseSettle,
  });

  final Widget child;
  final ValueListenable<double> collapse;
  final double collapseRange;
  final ValueChanged<double> onCollapseDrive;
  final void Function(double target, double velocity, bool fromDrag)
  onCollapseSettle;

  @override
  State<_PanelScroll> createState() => _PanelScrollState();
}

class _PanelScrollState extends State<_PanelScroll>
    with TickerProviderStateMixin {
  final GlobalKey _contentKey = GlobalKey();
  late final CalendarSpring _spring;
  late final AnimationController _glide;

  /// 内容滚动偏移。逐帧只更新通知器：内容子树以缓存 Widget 实例挂在
  /// `child` 上，滑行/拖拽期间既不 rebuild 也不 relayout（任务行里有
  /// IntrinsicHeight，每帧重排一次就是几十毫秒）。
  final ValueNotifier<double> _offN = ValueNotifier<double>(0);

  double _off = 0;
  double _max = 0;
  double _viewport = 300;

  double? _startY;
  double _rawBase = 0;
  double _collapseBase = 1;
  bool _dragging = false;
  bool _moved = false;
  bool _handoff = false;
  bool _measuring = false;

  @override
  void initState() {
    super.initState();
    _spring = CalendarSpring(
      vsync: this,
      description: kCalendarPanelSpring,
      onUpdate: _onSpringTick,
    );
    _glide = AnimationController.unbounded(vsync: this)
      ..addListener(_onGlideTick);
  }

  @override
  void dispose() {
    _glide.dispose();
    _spring.dispose();
    _offN.dispose();
    super.dispose();
  }

  void _onSpringTick() {
    _setOff(_spring.value.clamp(0.0, _max));
  }

  /// 滑行 tick：越界即停（内容滚到端点就算滚完了，不再驱动收展——
  /// 收展交接只发生在手指还按着的时候，与原型一致）。
  void _onGlideTick() {
    final v = _glide.value;
    if (v < 0 || v > _max) {
      _glide.stop();
      final clamped = v.clamp(0.0, _max);
      _setOff(clamped);
      _spring.to(clamped);
      return;
    }
    _setOff(v);
  }

  void _setOff(double value) {
    if (value == _off) return;
    _off = value;
    _offN.value = value;
  }

  /// 内容高度只能在布局后量：post-frame 读 RenderBox，量到变化才 setState。
  void _scheduleMeasure(double viewport) {
    _viewport = viewport;
    if (_measuring) return;
    _measuring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measuring = false;
      if (!mounted) return;
      final box = _contentKey.currentContext?.findRenderObject();
      if (box is! RenderBox) return;
      final max = math.max(0.0, box.size.height - _viewport);
      if (max == _max) return;
      setState(() {
        _max = max;
      });
      if (_off > _max) _setOff(_max);
    });
  }

  void _onDragStart(DragStartDetails d) {
    _spring.stop();
    _glide.stop();
    _dragging = true;
    _moved = false;
    _handoff = false;
    _startY = d.localPosition.dy;
    _rawBase = _off;
    _collapseBase = calendarClamp01(widget.collapse.value);
  }

  void _onDragUpdate(DragUpdateDetails d) {
    final startY = _startY;
    if (startY == null) return;
    // 手指上移为正 = 内容上移（与 off 同向）；月历收展方向与之相反。
    var dy = startY - d.localPosition.dy;
    if (!_moved) {
      if (dy.abs() <= kCalendarDragDeadZone) return;
      _moved = true;
      // 死区补偿：跨过阈值前内容没动，过阈值那一刻把已消耗的前几像素
      // 从位移里扣掉，否则内容瞬间跳过死区宽度（与月历手势同口径）。
      dy -= dy.sign * kCalendarDragDeadZone;
    }
    final raw = _rawBase + dy;
    final range = math.max(1.0, widget.collapseRange);
    if (raw < 0) {
      // 列表顶端的下拉：整个面板展开。
      _handoff = true;
      _setOff(0);
      widget.onCollapseDrive(_collapseBase - raw / range);
    } else if (raw > _max) {
      // 列表底端的继续上推：整个面板收成单周行。
      _handoff = true;
      _setOff(_max);
      widget.onCollapseDrive(_collapseBase - (raw - _max) / range);
    } else {
      if (_handoff) {
        _handoff = false;
        widget.onCollapseDrive(_collapseBase);
      }
      _setOff(raw);
    }
  }

  void _onDragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    _startY = null;
    final fingerV = (d.primaryVelocity ?? 0) / 1000; // px/ms，向下为正
    if (_handoff) {
      // 端点的剩余位移已经驱动收展：松手交给收展弹簧吸附。
      _handoff = false;
      final current = calendarClamp01(widget.collapse.value);
      final proj = calendarProject(current, fingerV, widget.collapseRange);
      widget.onCollapseSettle(
        proj > 0.5 ? 1 : 0,
        fingerV * 1000 / math.max(1.0, widget.collapseRange),
        true,
      );
      return;
    }
    if (!_moved) return;
    final contentV = -fingerV; // 内容位移速度（px/ms）
    // 指数摩擦滑行（原型 makeKinetic 同参）：距离 ≈ v0·τ，快扫滑行
    // 明显长于旧 130ms 投射；滑行 tick 内钳位越界，端点接管交给弹簧。
    if (contentV.abs() <= 0.02) {
      _spring.to(_off.clamp(0.0, _max));
      return;
    }
    _spring.stop();
    _glide.animateWith(CalendarFrictionGlide(_off, contentV * 1000));
  }

  void _onDragCancel() {
    _dragging = false;
    _startY = null;
    if (_handoff) {
      _handoff = false;
      widget.onCollapseSettle(
        calendarClamp01(widget.collapse.value) > 0.5 ? 1 : 0,
        0,
        true,
      );
    }
    _glide.stop();
    _spring.to(_off.clamp(0.0, _max));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.maxHeight;
        _scheduleMeasure(viewport);
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragStart: _onDragStart,
          onVerticalDragUpdate: _onDragUpdate,
          onVerticalDragEnd: _onDragEnd,
          onVerticalDragCancel: _onDragCancel,
          child: ClipRect(
            child: SizedBox.expand(
              child: Stack(
                children: [
                  // 用 Positioned(top:) 而不是 Transform：内容高度是自然
                  // 高度（任务列表按内容撑开），Transform 不改变子节点布局
                  // 约束，改用后子节点拿不到确定高度、Column 直接溢出
                  // （实测 RenderFlex overflowed by 79px）。top 被取整到
                  // 物理像素的阶梯由 CalendarSpring 的像素级容差 +
                  // snapToEnd 压住（末段微颤 17f → 4f）。
                  ValueListenableBuilder<double>(
                    valueListenable: _offN,
                    builder: (context, off, child) =>
                        Positioned(left: 0, right: 0, top: -off, child: child!),
                    child: KeyedSubtree(
                      key: _contentKey,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: viewport),
                        child: widget.child,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 月网格内容：行 + 格子（农历/节气/节日次级文案）。
///
/// 收起态：整层上移让选中周贴顶，非选中行按 smootherstep 渐隐；
/// 无手势（ghost 转场复用同一外观）。
///
/// 性能约定（收展拖拽 / 翻月是逐帧动画）：行子树只在数据变化时重建，
/// 逐帧只更新「整层位移」与「每行不透明度」两个通知器；行内容以缓存的
/// Widget 实例挂进 `ValueListenableBuilder` 的 `child`，因此动画期间
/// 42 个格子既不 rebuild 也不重新算农历。
class CalendarMonthGridContent extends StatefulWidget {
  const CalendarMonthGridContent({
    super.key,
    required this.month,
    required this.selectedDate,
    required this.today,
    required this.markedDates,
    required this.mondayFirst,
    required this.palette,
    required this.collapse,
    this.rowHeight = kCalendarRowHeight,
    this.onDayTap,
    this.ignoreDayTap = false,
    this.collapseListenable,
  });

  final DateTime month;
  final DateTime selectedDate;
  final DateTime today;
  final Set<String> markedDates;
  final bool mondayFirst;
  final CalendarPalette palette;

  /// 0..1 之外的值保留（拖拽越界映射为阻力位移）。
  final double collapse;

  /// 逐帧收展源：给了就不再依赖父级重建本组件（拖拽期间零 rebuild）。
  final ValueListenable<double>? collapseListenable;

  final double rowHeight;
  final ValueChanged<DateTime>? onDayTap;
  final bool ignoreDayTap;

  @override
  State<CalendarMonthGridContent> createState() =>
      _CalendarMonthGridContentState();
}

class _CalendarMonthGridContentState extends State<CalendarMonthGridContent>
    with TickerProviderStateMixin {
  /// 固定 6 行上限：通知器一次建好，行数变化只影响用哪几个。
  static const int _maxRows = 6;

  late final ValueNotifier<double> _dy = ValueNotifier<double>(0);
  late final List<ValueNotifier<double>> _rowAlpha = <ValueNotifier<double>>[
    for (var i = 0; i < _maxRows; i++) ValueNotifier<double>(1),
  ];

  /// 选中周的连续位置。跨周时不是瞬跳，而是弹簧滑过去——否则收起态
  /// 点另一个周，整层会瞬间位移 2~3 行（112~168px）。
  late final CalendarSpring _selWeekSpring;
  late final ValueNotifier<double> _selWeekT = ValueNotifier<double>(0);
  int? _selWeekTarget;

  /// 行子树缓存：数据签名不变就复用同一批 Widget 实例。
  List<Widget>? _rowWidgets;

  double get _collapse => widget.collapseListenable?.value ?? widget.collapse;

  int get _rows {
    final first = DateTime(widget.month.year, widget.month.month, 1);
    final start = calendarWeekStart(first, mondayFirst: widget.mondayFirst);
    final offset = first.difference(start).inDays;
    return ((offset +
                calendarDaysInMonth(widget.month.year, widget.month.month)) /
            7)
        .ceil();
  }

  int get _selWeek {
    final start = calendarWeekStart(
      widget.month,
      mondayFirst: widget.mondayFirst,
    );
    final offset = widget.selectedDate.difference(start).inDays;
    return (offset ~/ 7).clamp(0, _rows - 1);
  }

  @override
  void initState() {
    super.initState();
    _selWeekSpring = CalendarSpring(
      vsync: this,
      description: kCalendarCollapseSpring,
      onUpdate: () {
        _selWeekT.value = _selWeekSpring.value;
        _sync();
      },
    );
    final sel = _selWeek;
    _selWeekTarget = sel;
    _selWeekSpring.jump(sel.toDouble());
    _selWeekT.value = sel.toDouble();
    widget.collapseListenable?.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(covariant CalendarMonthGridContent old) {
    super.didUpdateWidget(old);
    if (old.collapseListenable != widget.collapseListenable) {
      old.collapseListenable?.removeListener(_sync);
      widget.collapseListenable?.addListener(_sync);
    }
    if (!_sameData(old)) _rowWidgets = null;
    // 换月时周序基准整体变了（网格起点不同），直接落位不走弹簧——
    // 此时通常正处在翻月轮盘里，再叠一层位移只会更乱。
    if (old.month != widget.month) {
      final sel = _selWeek;
      _selWeekTarget = sel;
      _selWeekSpring.jump(sel.toDouble());
      _selWeekT.value = sel.toDouble();
    } else if (_selWeekTarget != _selWeek) {
      _selWeekTarget = _selWeek;
      _selWeekSpring.to(_selWeekTarget!.toDouble());
    }
    _sync();
  }

  @override
  void dispose() {
    widget.collapseListenable?.removeListener(_sync);
    _selWeekSpring.dispose();
    _selWeekT.dispose();
    _dy.dispose();
    for (final notifier in _rowAlpha) {
      notifier.dispose();
    }
    super.dispose();
  }

  bool _sameData(CalendarMonthGridContent old) {
    return old.month == widget.month &&
        old.selectedDate == widget.selectedDate &&
        old.today == widget.today &&
        identical(old.markedDates, widget.markedDates) &&
        old.mondayFirst == widget.mondayFirst &&
        identical(old.palette, widget.palette) &&
        old.rowHeight == widget.rowHeight &&
        old.ignoreDayTap == widget.ignoreDayTap &&
        old.onDayTap == widget.onDayTap;
  }

  /// 收展值 → 位移 + 每行不透明度（唯一逐帧执行的计算，O(行数)）。
  void _sync() {
    final collapse = _collapse;
    final p = calendarClamp01(collapse);
    final range = math.max(1.0, _rows * widget.rowHeight - widget.rowHeight);
    final extraY = collapse < 0
        ? calendarRubber(-collapse * range)
        : (collapse > 1 ? -calendarRubber((collapse - 1) * range) : 0.0);
    // 用连续周位置而非整数周：跨周过渡期间位移是连续的。
    final selT = _selWeekT.value.clamp(0.0, (_rows - 1).toDouble());
    _dy.value = -selT * widget.rowHeight * (1 - p) + extraY;
    final others = calendarSmootherstep((p - 0.12) / 0.5);
    // 行不透明度按「与当前连续周位置的距离」连续衰减，跨周时新旧两行
    // 交叉淡变而不是同时硬切。
    for (var i = 0; i < _maxRows; i++) {
      final dist = (i - selT).abs();
      final near = (1 - dist).clamp(0.0, 1.0);
      _rowAlpha[i].value = others + (1 - others) * near;
    }
  }

  List<Widget> _buildRows() {
    final start = calendarMonthGridStart(
      widget.month,
      mondayFirst: widget.mondayFirst,
    );
    return <Widget>[
      for (var row = 0; row < _rows; row++)
        SizedBox(
          height: widget.rowHeight,
          child: Row(
            children: [
              for (var col = 0; col < 7; col++)
                Expanded(
                  child: _MonthCell(
                    date: start.add(Duration(days: row * 7 + col)),
                    month: widget.month,
                    selectedDate: widget.selectedDate,
                    today: widget.today,
                    hasTask: widget.markedDates.contains(
                      calendarDateKey(start.add(Duration(days: row * 7 + col))),
                    ),
                    palette: widget.palette,
                    onTap: widget.ignoreDayTap
                        ? null
                        : () => widget.onDayTap?.call(
                            start.add(Duration(days: row * 7 + col)),
                          ),
                  ),
                ),
            ],
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rowWidgets ??= _buildRows();
    final fullHeight = _rows * widget.rowHeight;
    return ValueListenableBuilder<double>(
      valueListenable: _dy,
      builder: (context, dy, child) =>
          Transform.translate(offset: Offset(0, dy), child: child),
      child: OverflowBox(
        // 让内容保持整月高度自然布局（收起态父高仅一行时不触发
        // RenderFlex overflow），超出部分由上层 ClipRect 裁剪。
        // 固定高度 = 子树约束逐帧不变 → 收展期间整层跳过 relayout。
        minHeight: fullHeight,
        maxHeight: fullHeight,
        alignment: Alignment.topCenter,
        child: Column(
          children: [
            for (var row = 0; row < rows.length; row++)
              ValueListenableBuilder<double>(
                valueListenable: _rowAlpha[row],
                builder: (context, alpha, child) =>
                    Opacity(opacity: alpha, child: child),
                child: RepaintBoundary(child: rows[row]),
              ),
          ],
        ),
      ),
    );
  }
}

/// 月格子：日号圆环 + 农历次级文案。
class _MonthCell extends StatefulWidget {
  const _MonthCell({
    required this.date,
    required this.month,
    required this.selectedDate,
    required this.today,
    required this.hasTask,
    required this.palette,
    this.onTap,
  });

  final DateTime date;
  final DateTime month;
  final DateTime selectedDate;
  final DateTime today;
  final bool hasTask;
  final CalendarPalette palette;
  final VoidCallback? onTap;

  @override
  State<_MonthCell> createState() => _MonthCellState();
}

class _MonthCellState extends State<_MonthCell> {
  bool _pressed = false;

  bool get _out => widget.date.month != widget.month.month;

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final date = widget.date;
    final today = widget.today;
    final palette = widget.palette;
    final isToday = _sameDay(date, today);
    final isSelected = _sameDay(date, widget.selectedDate);
    final sub = _out ? null : calendarLunarSubLabel(date);
    final subColor = (sub != null && sub.$2)
        ? palette.accent
        : palette.textSecondary;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null
          ? null
          : (_) => setState(() => _pressed = true),
      onTapUp: widget.onTap == null
          ? null
          : (_) => setState(() => _pressed = false),
      onTapCancel: widget.onTap == null
          ? null
          : () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected ? palette.accentSoft.withValues(alpha: 0.45) : null,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedScale(
              scale: _pressed ? 0.86 : 1,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutBack,
              child: Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: isToday
                      ? Border.all(color: palette.danger, width: 1.5)
                      : null,
                ),
                child: Text(
                  '${date.day}',
                  style: TextStyle(
                    fontSize: 16,
                    height: 1,
                    fontWeight: isToday || isSelected
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: isToday
                        ? palette.danger
                        : (isSelected
                              ? palette.accent
                              : (_out
                                    ? palette.textSecondary
                                    : palette.textPrimary)),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 1),
            SizedBox(
              height: 11,
              child: sub == null
                  ? null
                  : Text(
                      sub.$1,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1,
                        color: isToday ? palette.danger : subColor,
                        fontWeight: sub.$2 ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 面板头部：日期 + 计数，点按/拖拽均可切换收展。
class _TaskPanelHeader extends StatelessWidget {
  const _TaskPanelHeader({
    required this.selectedDate,
    required this.tasks,
    required this.palette,
    required this.onAdd,
  });

  final DateTime selectedDate;
  final List<CalendarTask> tasks;
  final CalendarPalette palette;

  /// 打开完整新建表单：比底部快速添加更显眼的「＋」入口。
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    const weekdays = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
    final done = tasks.where((t) => t.completed).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            '${selectedDate.month}月${selectedDate.day}日',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(width: 6),
          Padding(
            padding: const EdgeInsets.only(bottom: 1),
            child: Text(
              weekdays[selectedDate.weekday - DateTime.monday],
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
          ),
          const Spacer(),
          if (tasks.isNotEmpty)
            Text(
              '${tasks.length} 项 · 已完成 $done',
              style: TextStyle(fontSize: 11, color: palette.textSecondary),
            ),
          const SizedBox(width: 8),
          _AddTaskButton(palette: palette, onTap: onAdd),
        ],
      ),
    );
  }
}

/// 日面板头部的「＋」：实心强调色圆钮，是新增任务最显眼的入口。
class _AddTaskButton extends StatefulWidget {
  const _AddTaskButton({required this.palette, required this.onTap});

  final CalendarPalette palette;
  final VoidCallback onTap;

  @override
  State<_AddTaskButton> createState() => _AddTaskButtonState();
}

class _AddTaskButtonState extends State<_AddTaskButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '新建任务',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.9 : 1,
          duration: const Duration(milliseconds: 130),
          curve: Curves.easeOutBack,
          child: Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: widget.palette.accent,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: widget.palette.shadow,
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Icon(Icons.add, size: 19, color: widget.palette.onAccent),
          ),
        ),
      ),
    );
  }
}

/// 月卡片底部抓手（点按/拖拽收展）的稳定 Key：页头也有同款箭头，
/// 测试要用它区分「卡片抓手」与「页头收展按钮」。
const Key kCalendarMonthHandleKey = Key('calendar.month.handle');

/// 快速添加（原型 `.quickadd`）：虚线框输入框，回车即建任务。
///
/// 只收标题；起止时间由页面侧按「当天最后一个任务结束后 30 分钟」推算，
/// 与原型 `#qaForm` 的提交逻辑一致。
class _CalendarQuickAdd extends StatefulWidget {
  const _CalendarQuickAdd({
    required this.palette,
    required this.date,
    required this.enabled,
    required this.onSubmit,
  });

  final CalendarPalette palette;
  final DateTime date;
  final bool enabled;
  final ValueChanged<String> onSubmit;

  @override
  State<_CalendarQuickAdd> createState() => _CalendarQuickAddState();
}

class _CalendarQuickAddState extends State<_CalendarQuickAdd> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() => _focused = _focus.hasFocus));
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty || !widget.enabled) return;
    _controller.clear();
    // 不清焦点：连续录入时输入框不消失、键盘不收起；新任务会立即出现在
    // 上方列表里，配合 toast 让「已添加」这件事看得见。
    widget.onSubmit(value);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final hint = '添加任务到 ${widget.date.month}月${widget.date.day}日…';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: p.divider)),
        ),
        padding: const EdgeInsets.only(top: 8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            // 淡强调底色 + 强调描边：比原先的透明虚线框显眼得多，
            // 但仍是「快速录入」而不是抢走整块面板的主按钮。
            color: _focused
                ? p.surfaceAlt
                : p.accentSoft.withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: _focused ? p.accent : p.accent.withValues(alpha: 0.30),
              width: _focused ? 1.2 : 1,
            ),
          ),
          padding: const EdgeInsets.only(left: 11, right: 5),
          child: Row(
            children: [
              Icon(
                Icons.edit_calendar_outlined,
                size: 16,
                color: p.accent.withValues(alpha: widget.enabled ? 1 : 0.4),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  enabled: widget.enabled,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  style: TextStyle(fontSize: 13, color: p.textPrimary),
                  cursorColor: p.accent,
                  cursorHeight: 16,
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    hintText: hint,
                    hintStyle: TextStyle(
                      fontSize: 13,
                      color: p.textSecondary.withValues(alpha: 0.9),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _controller,
                builder: (context, value, _) {
                  final canSubmit =
                      widget.enabled && value.text.trim().isNotEmpty;
                  return _QuickAddButton(
                    palette: p,
                    enabled: canSubmit,
                    onTap: _submit,
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 快速添加右侧的圆形提交键：有内容才点亮，避免「点了没反应」。
class _QuickAddButton extends StatefulWidget {
  const _QuickAddButton({
    required this.palette,
    required this.enabled,
    required this.onTap,
  });

  final CalendarPalette palette;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_QuickAddButton> createState() => _QuickAddButtonState();
}

class _QuickAddButtonState extends State<_QuickAddButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.enabled ? (_) => setState(() => _pressed = true) : null,
      onTapUp: widget.enabled ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: widget.enabled
          ? () => setState(() => _pressed = false)
          : null,
      onTap: widget.enabled ? widget.onTap : null,
      child: AnimatedScale(
        scale: _pressed ? 0.9 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: widget.enabled
                ? p.accent
                : p.divider.withValues(alpha: 0.55),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.add,
            size: 19,
            color: widget.enabled
                ? p.onAccent
                : p.textSecondary.withValues(alpha: 0.6),
          ),
        ),
      ),
    );
  }
}
