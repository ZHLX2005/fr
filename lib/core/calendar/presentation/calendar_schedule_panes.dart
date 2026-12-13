import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart' show kLongPressTimeout, kTouchSlop;
import 'package:flutter/material.dart';

import '../domain/calendar_date_utils.dart';
import '../domain/calendar_lunar.dart';
import '../domain/calendar_task.dart';
import 'calendar_motion.dart';
import 'calendar_palette.dart';

/// 时间轴左侧刻度栏宽度。
///
/// 周条 / 全天行 / 时间轴三处共用同一个左留白：日期格与事件列必须落在
/// 同一组竖线上（此前周条铺满整宽、时间轴从 38px 之后起排，事件块整体
/// 右偏、对不到日期正下方）。
const double kCalendarTimelineGutter = 38;

/// 周条：周 / 日页共用的七日条，横向跟手翻周（k300/c28 弹簧）。
class CalendarWeekStrip extends StatefulWidget {
  const CalendarWeekStrip({
    super.key,
    required this.weekBase,
    required this.selectedDate,
    required this.today,
    required this.mondayFirst,
    required this.palette,
    required this.onShift,
    required this.onSelect,
  });

  final DateTime weekBase;
  final DateTime selectedDate;
  final DateTime today;
  final bool mondayFirst;
  final CalendarPalette palette;
  final ValueChanged<DateTime> onShift;
  final ValueChanged<DateTime> onSelect;

  @override
  State<CalendarWeekStrip> createState() => _CalendarWeekStripState();
}

class _CalendarWeekStripState extends State<CalendarWeekStrip>
    with TickerProviderStateMixin {
  late final CalendarSpring _spring;
  final ValueNotifier<double> _t = ValueNotifier<double>(0);
  final CalendarVelocitySampler _velocity = CalendarVelocitySampler();

  double? _startX;
  int _dir = 1;
  DateTime? _shadowBase;
  DateTime? _pendingBase;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _spring = CalendarSpring(
      vsync: this,
      description: kCalendarFlipSpring,
      onUpdate: _onTick,
    );
  }

  @override
  void dispose() {
    _spring.dispose();
    _t.dispose();
    super.dispose();
  }

  void _onTick() {
    _t.value = _spring.value;
    if (_dragging) return;
    if (_spring.value >= 0.999 && _pendingBase != null) {
      final pending = _pendingBase!;
      _spring.stop();
      _spring.jump(0);
      setState(() {
        _shadowBase = null;
        _pendingBase = null;
        _t.value = 0;
      });
      widget.onShift(pending);
    } else if (_spring.value <= 0.001 &&
        _shadowBase != null &&
        _spring.lastToTarget < 0.5) {
      _spring.stop();
      _spring.jump(0);
      setState(() => _shadowBase = null);
    }
  }

  double _width() {
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) return math.max(1.0, box.size.width);
    return 358;
  }

  @override
  Widget build(BuildContext context) {
    // 两层周条在 build 期建好并缓存成 Widget 实例：翻周拖拽逐帧只重建
    // 外层 Transform，7 个格子（含农历换算）一次都不动。
    final mainWeek = _week(widget.weekBase);
    final shadowBase = _shadowBase;
    final shadowWeek = shadowBase == null ? null : _week(shadowBase);
    return ClipRect(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (d) {
          _startX = d.localPosition.dx;
          _velocity.reset(0);
          if (_spring.isAnimating) {
            _spring.stop();
            _spring.jump(_pendingBase != null ? 1 : 0);
          }
        },
        onHorizontalDragUpdate: (d) {
          if (_startX == null) return;
          final dx = d.localPosition.dx - _startX!;
          _velocity.add(dx);
          if (!_dragging) {
            if (dx.abs() <= 6) return;
            setState(() {
              _dragging = true;
              _dir = dx < 0 ? 1 : -1;
              // shadow 层存目标周（滑入），主层始终是当前周（滑出）。
              _pendingBase = widget.weekBase.add(Duration(days: _dir * 7));
              _shadowBase = _pendingBase;
            });
          }
          _spring.jump(calendarClamp01(dx.abs() / _width()));
        },
        onHorizontalDragEnd: (d) {
          final width = _width();
          final velocity = (d.primaryVelocity ?? 0) / 1000;
          final proj = calendarProject(_t.value, velocity.abs(), width);
          _dragging = false;
          _startX = null;
          if (_pendingBase != null && (proj > 0.5 || velocity.abs() > 0.35)) {
            _spring.to(
              1,
              velocity: calendarNormalizedVelocity(velocity, width),
            );
          } else {
            _spring.to(0);
          }
        },
        child: SizedBox(
          height: 66,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = math.max(1.0, constraints.maxWidth);
              return ValueListenableBuilder<double>(
                valueListenable: _t,
                builder: (context, t, _) {
                  return Stack(
                    children: [
                      // shadow：待进入的周，从翻页方向对侧滑入
                      // （t 0→1 时 offset dir*w*(1-t)：+w → 0）。
                      if (shadowWeek != null)
                        Positioned.fill(
                          child: Transform.translate(
                            offset: Offset(_dir * width * (1 - t), 0),
                            child: shadowWeek,
                          ),
                        ),
                      // 主层：当前周，翻页时向方向侧滑出
                      // （offset -dir*w*t：0 → -w）；静止态 t=0 → 0，原位可见。
                      Positioned.fill(
                        child: Transform.translate(
                          offset: Offset(-_dir * width * t, 0),
                          child: mainWeek,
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

  Widget _week(DateTime base) {
    return RepaintBoundary(
      child: Padding(
        // 与时间轴共用左留白：7 个日期格的中心必须落在下方 7 列的中线上。
        padding: const EdgeInsets.only(left: kCalendarTimelineGutter),
        child: Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: _WeekCell(
                  date: base.add(Duration(days: i)),
                  selectedDate: widget.selectedDate,
                  today: widget.today,
                  palette: widget.palette,
                  onTap: () => widget.onSelect(base.add(Duration(days: i))),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WeekCell extends StatefulWidget {
  const _WeekCell({
    required this.date,
    required this.selectedDate,
    required this.today,
    required this.palette,
    required this.onTap,
  });

  final DateTime date;
  final DateTime selectedDate;
  final DateTime today;
  final CalendarPalette palette;
  final VoidCallback onTap;

  @override
  State<_WeekCell> createState() => _WeekCellState();
}

class _WeekCellState extends State<_WeekCell> {
  bool _pressed = false;

  bool get isToday =>
      widget.date.year == widget.today.year &&
      widget.date.month == widget.today.month &&
      widget.date.day == widget.today.day;

  bool get isSelected =>
      widget.date.year == widget.selectedDate.year &&
      widget.date.month == widget.selectedDate.month &&
      widget.date.day == widget.selectedDate.day;

  @override
  Widget build(BuildContext context) {
    final date = widget.date;
    final palette = widget.palette;
    final sub = calendarLunarSubLabel(date);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: SizedBox(
        height: 66,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // 少色块：选中态不再是一整块圆角底，而是 iOS 日历式的实心圆。
            // 按压缩放保留（与月格子同款手感）。
            AnimatedScale(
              scale: _pressed ? 0.86 : 1,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutBack,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected ? palette.accent : Colors.transparent,
                ),
                child: Text(
                  '${date.day}',
                  style: TextStyle(
                    fontSize: 17,
                    height: 1,
                    fontWeight: isToday || isSelected
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: isSelected
                        ? palette.onAccent
                        : (isToday ? palette.danger : palette.textPrimary),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 1),
            if (sub != null)
              Text(
                sub.$1,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  height: 1,
                  color: isToday
                      ? palette.danger
                      : (sub.$2 ? palette.accent : palette.textSecondary),
                  fontWeight: sub.$2 ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 全天任务条（周页顶部）。
class CalendarAllDayChips extends StatelessWidget {
  const CalendarAllDayChips({
    super.key,
    required this.days,
    required this.palette,
  });

  final List<List<CalendarTask>> days;
  final CalendarPalette palette;

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[];
    for (final list in days) {
      for (final task in list) {
        if (!task.allDay) continue;
        chips.add(_chip(task));
      }
    }
    return SizedBox(
      height: 30,
      child: Row(
        children: [
          // 「全天」占据刻度栏位置：标签左缘与时间轴的 `HH:00` 同一条竖线。
          SizedBox(
            width: kCalendarTimelineGutter,
            child: Text(
              '全天',
              style: TextStyle(fontSize: 11, color: palette.textSecondary),
            ),
          ),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: chips.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, index) => chips[index],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(CalendarTask task) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        // 少色块：全天 chip 不垫任务色浅底，只留 1px 任务色描边。
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: calendarTaskColor(
            task.colorValue,
            task.id,
          ).withValues(alpha: 0.55),
          width: 1,
        ),
      ),
      child: Text(
        task.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, color: palette.textPrimary),
      ),
    );
  }
}

/// 时间轴：06:00–24:00 行网格 + 绝对定位事件块（周 = 7 列 / 日 = 1 列）。
///
/// 第 3 轮反馈：点空白**不立刻弹新建面板**，先在点中的时刻落一条实心的
/// 「+ 新建日程」草稿条（上下边缘的实心圆点可拖拽调起止）；点草稿条才回调
/// [onCreateAt] 打开新建面板。
class CalendarTimeline extends StatefulWidget {
  const CalendarTimeline({
    super.key,
    required this.days,
    required this.showNowLine,
    required this.palette,
    required this.onToggle,
    this.onEdit,
    this.dayDates = const [],
    this.onCreateAt,
    this.onLongPressCreateAt,
    this.onTaskMenu,
    this.onResize,
  });

  /// 1 列（日）或 7 列（周）。
  final List<List<CalendarTask>> days;

  /// 每列对应日期（空白处点按换算用），长度与 [days] 一致时才生效。
  final List<DateTime> dayDates;

  /// 日页且选中日为今天时为 true（画「现在」线）。
  final bool showNowLine;
  final CalendarPalette palette;
  final ValueChanged<CalendarTask> onToggle;

  /// 点任务块：打开编辑表单（对齐原型 openSheet({task})——点行编辑，
  /// 勾完成只由日程/日面板的勾选圆点承担）。
  final ValueChanged<CalendarTask>? onEdit;

  /// 点草稿条（「+ 新建日程」）：以草稿条当前的起止时刻预填新建表单。
  /// 点空白本身只落草稿条，不再直接回调这里。
  final void Function(DateTime start, DateTime end)? onCreateAt;

  /// 长按空白：返回同一个换算后的起始时刻，调用方直接落一条日程块
  /// （不弹表单）。null = 不启用长按新建（周页保持只有点按）。
  final ValueChanged<DateTime>? onLongPressCreateAt;

  /// 长按事件块：在块旁弹出悬浮卡片菜单（编辑 / 完成 / 删除）。
  /// null = 长按块不做任何事。块在 Stack 上层先命中，空白区的长按新建
  /// 收不到它的指针——两者互不干扰。
  final void Function(BuildContext anchorContext, CalendarTask task)?
  onTaskMenu;

  /// 拖拽任务块上下边缘改时长后回调。
  final void Function(CalendarTask task, DateTime start, DateTime end)?
  onResize;

  static const double _startHour = 6;
  static const double _rowHeight = 52;
  static const int _hours = 18;
  static const double _labelWidth = kCalendarTimelineGutter;

  /// 并排泳道之间的缝（px）。
  static const double _laneGap = 2;

  /// 一条泳道块的最小宽度（px）。
  ///
  /// 两条底线：
  /// 1. **不越界**：各块宽度之和必须留在本列内。此前每条 12px 的下限会让
  ///    总宽超出列宽——同一天四个事件时，块体直接画到隔壁那一天上
  ///    （用户 #33 报的溢出）。
  /// 2. **看得见**：块内左右各留约 1/5 宽的余白后，标题区只剩一半，
  ///    窄于这个值就只剩一个字的一角。取 20：412px 手机上一天七列时
  ///    每列 53px，放不下三条就退到两条（用户口径「空间不够就前二条」）。
  static const double _minLaneWidth = 20;

  /// 多列（周视图）一列里最多并排画几条。
  ///
  /// 用户口径：优先显示前三，空间不够就退到前二。单列（日视图）不设这条
  /// 上限——那一列有整屏宽，按宽度能放几条放几条。
  static const int _maxDenseLanes = 3;

  /// 「+N」角标尺寸（px）。角标独占列内右侧一条，不压在任何块上。
  static const double _moreBadgeWidth = 24;
  static const double _moreBadgeHeight = 13;

  @override
  State<CalendarTimeline> createState() => _CalendarTimelineState();

  /// 泳道分栏（Google Calendar 同款口径）：
  /// 1. 按开始时间排序，切成互不重叠的「簇」（新事件开始 ≥ 簇内最晚结束 → 开新簇）；
  /// 2. 簇内贪心分配泳道（第一个空闲泳道），同簇事件等宽并排。
  /// 全天任务由调用方过滤，这里只处理时间轴任务。
  @visibleForTesting
  static List<TimelineLane> layoutTimelineLanes(List<CalendarTask> tasks) {
    return [
      for (final cluster in layoutTimelineClusters(tasks)) ...cluster.lanes,
    ];
  }

  /// 按「簇」分泳道（[layoutTimelineLanes] 的分簇版本）。
  ///
  /// [maxLanes] 是每簇的泳道上限（0 = 不限）：所有泳道都被占满时，
  /// 新到的这条事件被**削减**掉（记进 [TimelineCluster.dropped]，界面上以
  /// 「+N」提示），而不是硬撑着把块体画到相邻那一天上——用户 #33 报的就是
  /// 这个溢出。被削减的一定是「与已显示的几条全都重叠」且开始更晚的那条。
  @visibleForTesting
  static List<TimelineCluster> layoutTimelineClusters(
    List<CalendarTask> tasks, {
    int maxLanes = 0,
  }) {
    final timed = [...tasks.where((t) => !t.allDay)]
      ..sort((a, b) {
        final c = a.start.compareTo(b.start);
        if (c != 0) return c;
        return (a.end ?? a.start.add(const Duration(hours: 1))).compareTo(
          b.end ?? b.start.add(const Duration(hours: 1)),
        );
      });

    final clusters = <TimelineCluster>[];
    var cluster = <CalendarTask>[];
    var clusterEnd = DateTime.fromMillisecondsSinceEpoch(0);

    void flush() {
      if (cluster.isEmpty) return;
      final laneEnds = <DateTime>[];
      final laneOf = <CalendarTask, int>{};
      final dropped = <CalendarTask>[];
      for (final t in cluster) {
        final end = t.end ?? t.start.add(const Duration(hours: 1));
        var lane = 0;
        while (lane < laneEnds.length && laneEnds[lane].isAfter(t.start)) {
          lane++;
        }
        // 泳道已满：新开一条会超出上限 → 这条事件被削减（界面上以「+N」提示）。
        if (maxLanes > 0 && lane >= maxLanes) {
          dropped.add(t);
          continue;
        }
        if (lane == laneEnds.length) laneEnds.add(end);
        laneEnds[lane] = end;
        laneOf[t] = lane;
      }
      clusters.add(
        TimelineCluster(
          lanes: [
            for (final t in cluster)
              if (laneOf.containsKey(t))
                TimelineLane(t, laneOf[t]!, laneEnds.length),
          ],
          laneCount: laneEnds.length,
          dropped: dropped,
        ),
      );
      cluster = <CalendarTask>[];
      clusterEnd = DateTime.fromMillisecondsSinceEpoch(0);
    }

    for (final t in timed) {
      final end = t.end ?? t.start.add(const Duration(hours: 1));
      if (cluster.isNotEmpty && !t.start.isBefore(clusterEnd)) flush();
      cluster.add(t);
      if (end.isAfter(clusterEnd)) clusterEnd = end;
    }
    flush();
    return clusters;
  }

  /// 一列最多并排画几条重叠事件。
  ///
  /// 多列（周视图）按用户口径：优先显示**前三条**，空间不够就退到**前二条**——
  /// 上限 [_maxDenseLanes]，且每条至少 [_minLaneWidth] 宽才放得下一行标题，
  /// 窄屏算下来只放得下两条时就只画两条。
  ///
  /// 单列（日视图）整列都是这一天的，按宽度能放几条放几条（不封 [_maxDenseLanes]）。
  static int _maxLanesForColumn(double colWidth, {required bool dense}) {
    final avail = math.max(0.0, colWidth - 6);
    // 每条泳道的宽度 = (avail - (条数-1) * 缝) / 条数 ≥ _minLaneWidth
    //   ⇔ 条数 ≤ (avail + 缝) / (_minLaneWidth + 缝)
    final byWidth = ((avail + _laneGap) / (_minLaneWidth + _laneGap)).floor();
    if (byWidth < 1) return 1;
    return dense ? math.min(_maxDenseLanes, byWidth) : byWidth;
  }
}

class _CalendarTimelineState extends State<CalendarTimeline> {
  /// 草稿条：点空白后落下的「+ 新建日程」条（null = 没有）。
  _TimelineDraft? _draft;

  @override
  void didUpdateWidget(covariant CalendarTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 数据或日期换了（切日 / 刷新）：旧草稿条所在的列与时刻已失效，清掉。
    if (!identical(oldWidget.days, widget.days) ||
        !listEquals(oldWidget.dayDates, widget.dayDates)) {
      _draft = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cols = widget.days.length;
    return SingleChildScrollView(
      // 顶部留 6px：首行 06:00 标签做了 -6px 上移（对齐网格线），没有这段
      // 余量时它会被滚动视口从中间裁断，看起来像乱码「U6:UU」。
      padding: const EdgeInsets.only(top: 6, bottom: 132),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final contentWidth = math.max(
            1.0,
            constraints.maxWidth - CalendarTimeline._labelWidth,
          );
          // 一列最多并排画几条：多列（周视图）优先前三条，窄屏退到前二条；
          // 少画的那几条以「+N」提示，绝不越到邻日那一列上去。
          final dense = cols > 1;
          // days 为空（数据还没加载出来）时 cols = 0，列宽无意义——
          // 不做除法，直接不画任何块。
          final maxLanes = cols == 0
              ? 1
              : CalendarTimeline._maxLanesForColumn(
                  contentWidth / cols,
                  dense: dense,
                );
          final colWidth = cols == 0 ? 0.0 : contentWidth / cols;
          final events = <Widget>[];
          // 「+N」角标单独收一份，最后再叠上去：它要压在任何块之上，
          // 否则会被后画的块盖掉。
          final badges = <Widget>[];
          for (var c = 0; c < cols; c++) {
            // 泳道分栏：同列时间重叠的事件并排铺开，而不是叠画互相盖住。
            // 按「簇」处理：簇 = 时间上互相重叠的一组事件，簇内才有泳道竞争。
            final clusters = CalendarTimeline.layoutTimelineClusters(
              widget.days[c],
              maxLanes: maxLanes,
            );
            // 该列对应的自然日（跨天任务只画落在本列的那一段）。
            final dayStart = c < widget.dayDates.length
                ? widget.dayDates[c]
                : null;
            final colDay = dayStart ?? calendarDateOnly(DateTime.now());

            /// 事件在本列可见的纵向区间（null = 落在 06:00–24:00 之外，不画）。
            ///
            /// 跨天任务会在多列里各出现一次：每列只画与本列日期的交集，
            /// 否则 top 可能是负几百像素（块体整块跑到网格上方）。
            (double, double)? visibleSpan(CalendarTask task) {
              final end = task.end ?? task.start.add(const Duration(hours: 1));
              final visibleStart = task.start.isBefore(colDay)
                  ? colDay
                  : task.start;
              final nextDay = colDay.add(const Duration(days: 1));
              final visibleEnd = end.isAfter(nextDay) ? nextDay : end;
              // 用「距本列 0 点多少分钟」换算：直接取 hour 会把次日 00:00
              // 当成当天 00:00（= 网格顶上方 6 小时），中段整天的事件会被
              // 误判成 bottom <= top 而整条丢弃。
              final topMinutes =
                  visibleStart.difference(colDay).inMinutes -
                  CalendarTimeline._startHour.toInt() * 60;
              final bottomMinutes =
                  visibleEnd.difference(colDay).inMinutes -
                  CalendarTimeline._startHour.toInt() * 60;
              if (bottomMinutes <= 0 ||
                  topMinutes >= CalendarTimeline._hours * 60) {
                return null;
              }
              final top =
                  math.max(0, topMinutes) /
                  60 *
                  CalendarTimeline._rowHeight;
              final bottom =
                  math.min(CalendarTimeline._hours * 60, bottomMinutes) /
                  60 *
                  CalendarTimeline._rowHeight;
              if (bottom <= top) return null;
              return (top, bottom);
            }

            for (final cluster in clusters) {
              final laneCount = cluster.laneCount;
              // 被削减、且落在本列可见时间范围内的事件数——只有这些才值得
              // 用「+N」告诉用户（时间轴上看不见的那条提示了也没意义）。
              var hiddenVisible = 0;
              for (final task in cluster.dropped) {
                if (visibleSpan(task) != null) hiddenVisible++;
              }
              // 列内按「泳道数」均分，再扣泳道间 2px 缝——各块宽度之和
              // 正好 = 列宽 - 两侧留白，块体一定落在本列内。
              final width = math.max(
                0.0,
                (colWidth - 6 - (laneCount - 1) * CalendarTimeline._laneGap) /
                    laneCount,
              );
              var clusterTop = double.infinity;
              var clusterBottom = double.negativeInfinity;
              for (final layout in cluster.lanes) {
                final task = layout.task;
                final span = visibleSpan(task);
                if (span == null) continue;
                final (top, bottom) = span;
                final height = math.max(26.0, bottom - top - 2);
                final left =
                    CalendarTimeline._labelWidth +
                    c * colWidth +
                    3 +
                    layout.lane * (width + CalendarTimeline._laneGap);
                events.add(
                  _TimelineEvent(
                    // 跨天任务在 7 列里各有一块：key 必须带列号，
                    // 只用 task.id 会在 Stack 里撞 key（debug 直接断言失败）。
                    key: ValueKey('${task.id}:$c'),
                    task: task,
                    left: left,
                    width: width,
                    top: top,
                    height: height,
                    dense: dense,
                    palette: widget.palette,
                    color: calendarTaskColor(task.colorValue, task.id),
                    onTap: () {
                      final edit = widget.onEdit;
                      if (edit != null) {
                        edit(task);
                      } else {
                        widget.onToggle(task);
                      }
                    },
                    onResize: widget.onResize,
                    onLongPressMenu: widget.onTaskMenu,
                  ),
                );
                clusterTop = math.min(clusterTop, top);
                clusterBottom = math.max(clusterBottom, top + height);
              }
              // 有事件被削减：在簇的下方挂一个「+N」角标，让用户知道这一格
              // 还压着别的日程。角标落在块体**下方**（不压块体）：压在上方会
              // 盖住标题，压在块内会盖住下边缘的拖拽圆点。
              if (hiddenVisible > 0 && clusterTop.isFinite) {
                badges.add(
                  Positioned(
                    left:
                        CalendarTimeline._labelWidth +
                        (c + 1) * colWidth -
                        3 -
                        CalendarTimeline._moreBadgeWidth,
                    top: clusterBottom,
                    width: CalendarTimeline._moreBadgeWidth,
                    height: CalendarTimeline._moreBadgeHeight,
                    child: IgnorePointer(
                      child: _TimelineMoreBadge(
                        hidden: hiddenVisible,
                        palette: widget.palette,
                      ),
                    ),
                  ),
                );
              }
            }
          }
          final nowLine = _nowLineOrNull();
          if (nowLine != null) events.add(nowLine);
          events.addAll(badges);

          final createAt = widget.onCreateAt;
          final longPressCreateAt = widget.onLongPressCreateAt;
          // 空白处点按 / 长按的换算只有一处：两者都要「列号 → 日期 + 30 分钟
          // 取整的起始时刻」，分两套实现迟早会对不齐。
          DateTime? startAt(Offset localPosition) {
            final dx = localPosition.dx - CalendarTimeline._labelWidth;
            if (dx < 0) return null;
            final col = (dx / colWidth).floor().clamp(0, cols - 1);
            if (widget.dayDates.length != cols) return null;
            final date = widget.dayDates[col];
            final rawMinutes =
                CalendarTimeline._startHour * 60 +
                localPosition.dy / CalendarTimeline._rowHeight * 60;
            final minutes = ((rawMinutes / 30).round() * 30)
                .clamp(
                  CalendarTimeline._startHour.toInt() * 60,
                  (CalendarTimeline._startHour.toInt() +
                          CalendarTimeline._hours) *
                      60 -
                      30,
                )
                .toInt();
            return DateTime(
              date.year,
              date.month,
              date.day,
            ).add(Duration(minutes: minutes));
          }

          // 草稿条：点空白先落条，点条上的「+ 新建日程」才回调 onCreateAt。
          final draft = _draft;
          if (draft != null && createAt != null && cols > 0) {
            final col = widget.dayDates.indexWhere(
              (d) =>
                  d.year == draft.start.year &&
                  d.month == draft.start.month &&
                  d.day == draft.start.day,
            );
            if (col >= 0) {
              final day = widget.dayDates[col];
              final startMinutes =
                  draft.start.difference(day).inMinutes -
                  CalendarTimeline._startHour.toInt() * 60;
              final endMinutes =
                  draft.end.difference(day).inMinutes -
                  CalendarTimeline._startHour.toInt() * 60;
              events.add(
                _TimelineDraftBar(
                  key: const ValueKey('timeline-draft'),
                  day: day,
                  left: CalendarTimeline._labelWidth + col * colWidth + 3,
                  width: math.max(0.0, colWidth - 6),
                  top: startMinutes / 60 * CalendarTimeline._rowHeight,
                  height:
                      (endMinutes - startMinutes) /
                      60 *
                      CalendarTimeline._rowHeight,
                  palette: widget.palette,
                  onCreate: () {
                    final current = _draft;
                    if (current == null) return;
                    setState(() => _draft = null);
                    createAt(current.start, current.end);
                  },
                  onResize: (start, end) => setState(
                    () => _draft = _TimelineDraft(start: start, end: end),
                  ),
                ),
              );
            }
          }

          return SizedBox(
            height: CalendarTimeline._hours * CalendarTimeline._rowHeight,
            child: Stack(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: createAt == null
                      ? null
                      : (d) {
                          final start = startAt(d.localPosition);
                          if (start == null) return;
                          // 点空白只落草稿条（默认 1 小时，贴到网格底为止），
                          // 不立刻弹新建面板。
                          final gridEnd = DateTime(
                            start.year,
                            start.month,
                            start.day,
                          ).add(
                            Duration(
                              minutes:
                                  (CalendarTimeline._startHour.toInt() +
                                      CalendarTimeline._hours) *
                                  60,
                            ),
                          );
                          final end = start.add(const Duration(hours: 1));
                          setState(
                            () => _draft = _TimelineDraft(
                              start: start,
                              end: end.isAfter(gridEnd) ? gridEnd : end,
                            ),
                          );
                        },
                  // 长按空白 = 直接在那个时刻落一条日程块。用 onLongPressStart
                  // 而不是 onLongPress：后者拿不到触点位置，换算不出时刻。
                  onLongPressStart: longPressCreateAt == null
                      ? null
                      : (d) {
                          final start = startAt(d.localPosition);
                          if (start != null) longPressCreateAt(start);
                        },
                  child: RepaintBoundary(
                    // 18 行时刻网格是静态的：单独成层后滚动/拖拽事件块
                    // 不必每帧重录它。
                    child: Column(
                      children: [
                        for (var h = 0; h < CalendarTimeline._hours; h++)
                          Container(
                            height: CalendarTimeline._rowHeight,
                            decoration: BoxDecoration(
                              border: h == 0
                                  ? null
                                  : Border(
                                      top: BorderSide(
                                        color: widget.palette.divider,
                                        width: 0.6,
                                      ),
                                    ),
                            ),
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: SizedBox(
                                width: CalendarTimeline._labelWidth,
                                child: Transform.translate(
                                  offset: const Offset(0, -6),
                                  child: Text(
                                    '${(CalendarTimeline._startHour.toInt() + h).toString().padLeft(2, '0')}:00',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: widget.palette.textSecondary,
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
                ...events,
              ],
            ),
          );
        },
      ),
    );
  }

  Widget? _nowLineOrNull() {
    if (!widget.showNowLine) return null;
    final now = DateTime.now();
    final top =
        (now.hour - CalendarTimeline._startHour) *
            CalendarTimeline._rowHeight +
        now.minute / 60 * CalendarTimeline._rowHeight;
    if (top < 0) return null;
    return Positioned(
      left: 0,
      right: 0,
      top: top,
      child: IgnorePointer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 原型 .tl-now：1.5px 柿朱横线 + 左端 8px 圆点（原 height:0 不画线）。
            Container(height: 1.5, color: widget.palette.danger),
            Transform.translate(
              offset: const Offset(34, -4),
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: widget.palette.danger,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 时间轴事件块：点按切换完成；上下边缘的圆点可拖拽调整起止时间。
///
/// 拖拽全程 1:1 跟手，位移在**拖动中就实时吸附到 15 分钟网格**（块体
/// 以吸附后的几何渲染，松手即所见即所得，无松手瞬间跳变）；拖动时
/// 被拖边缘旁显示时间气泡。回写后父级用新任务重建，didUpdateWidget
/// 以几何变化为准清零本地位移；若回写失败（toast 报错）则由兜底
/// 定时器复位假位置。
class _TimelineEvent extends StatefulWidget {
  const _TimelineEvent({
    super.key,
    required this.task,
    required this.left,
    required this.width,
    required this.top,
    required this.height,
    required this.dense,
    required this.palette,
    required this.color,
    required this.onTap,
    required this.onResize,
    required this.onLongPressMenu,
  });

  final CalendarTask task;
  final double left;
  final double width;
  final double top;
  final double height;
  final bool dense;
  final CalendarPalette palette;
  final Color color;
  final VoidCallback onTap;
  final void Function(CalendarTask task, DateTime start, DateTime end)?
  onResize;
  final void Function(BuildContext anchorContext, CalendarTask task)?
  onLongPressMenu;

  @override
  State<_TimelineEvent> createState() => _TimelineEventState();
}

class _TimelineEventState extends State<_TimelineEvent> {
  static const double _minHeight = 26;
  static const int _snapMinutes = 15;
  static const double _handleZone = 14;

  double _adjustTop = 0;
  double _adjustBottom = 0;
  bool _dragging = false;

  /// 本次拖拽正在动的边缘（null = 未拖拽）。时间气泡按它定位。
  bool? _dragTopEdge;
  Timer? _resetFallback;

  /// 长按块（= 弹出菜单）的判定：按下后 [kLongPressTimeout] 内手指没离开
  /// 也没移动超过 touch slop，就触发。
  ///
  /// 不用 `GestureDetector.onLongPress`：那会往竞技场里加一个
  /// LongPressGestureRecognizer，而块体与手柄上已有 tap / verticalDrag。
  /// 多一个成员后，「不足 touch slop 的小拖拽」（拖下边缘 10px 吸附到
  /// 15 分钟）在松手时会被长按抢先——既有行为就没了。Listener 不进竞技场，
  /// 命中路径上的成员与改动前完全一致。
  ///
  /// 按在**拖拽手柄区**（上下各 14px）时菜单推迟到抬手再弹：按住手柄想
  /// 拖长度、稍一犹豫就满 500ms，此时弹菜单会把这次手势的后半段（move /
  /// up）全抢走——菜单路由一开，后续指针事件按新命中路径走，拖拽就丢了。
  /// 抬手时手指仍没动过才弹，动了就当拖拽。
  Timer? _longPressTimer;

  /// 累计位移（按 event.delta 累加），判定「手指基本没动」。
  double _longPressMoved = 0;

  /// 定时器到点时触点落在手柄区：菜单推迟到抬手再弹。
  bool _longPressPendingOnRelease = false;

  bool get _canResize => widget.onResize != null && !widget.task.completed;

  /// 触点（块内局部 y）是否落在上/下拖拽手柄区。
  bool _inHandleZone(double localDy) {
    if (!_canResize) return false;
    final (top, bottom) = _displayGeometry();
    final height = math.max(_minHeight, bottom - top);
    final zoneH = math.min(_handleZone, height / 2);
    return localDy <= zoneH || localDy >= height - zoneH;
  }

  void _openMenu() {
    final menu = widget.onLongPressMenu;
    if (menu != null) menu(context, widget.task);
  }

  void _armLongPress(PointerDownEvent event) {
    _cancelLongPress();
    if (widget.onLongPressMenu == null) return;
    _longPressMoved = 0;
    final inHandle = _inHandleZone(event.localPosition.dy);
    _longPressTimer = Timer(kLongPressTimeout, () {
      _longPressTimer = null;
      if (!mounted) return;
      if (inHandle) {
        _longPressPendingOnRelease = true;
      } else {
        _openMenu();
      }
    });
  }

  void _cancelLongPress() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _longPressPendingOnRelease = false;
  }

  /// 手指移动超过 touch slop 就取消长按（留给拖拽改时长 / 滚动）。
  void _onBlockMove(PointerMoveEvent event) {
    if (_longPressTimer == null && !_longPressPendingOnRelease) return;
    _longPressMoved += event.delta.distance;
    if (_longPressMoved > kTouchSlop) _cancelLongPress();
  }

  void _onBlockUp(PointerUpEvent event) {
    final pending = _longPressPendingOnRelease;
    _cancelLongPress();
    if (pending && mounted) _openMenu();
  }

  @override
  void didUpdateWidget(covariant _TimelineEvent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.top != widget.top ||
        oldWidget.height != widget.height ||
        oldWidget.task.start != widget.task.start ||
        oldWidget.task.end != widget.task.end) {
      _adjustTop = 0;
      _adjustBottom = 0;
      _resetFallback?.cancel();
    }
  }

  @override
  void dispose() {
    _cancelLongPress();
    _resetFallback?.cancel();
    super.dispose();
  }

  double get _gridHeight =>
      CalendarTimeline._hours * CalendarTimeline._rowHeight;

  /// 父级给块体留的缝（`height = bottom - top - _edgeGap`）。拖拽下缘时
  /// 必须把它加回去再反算时刻，否则每次松手都会把结束时刻提前约 2px，
  /// 表现为「拖完块体缩一下」并逐次累积变矮。
  static const double _edgeGap = 2.0;

  /// 块体真实下缘（不含缝）的 px 位置。
  double get _rawBottom => widget.top + widget.height + _edgeGap;

  /// 15 分钟网格吸附（px 口径）。
  double _snapPx(double px) {
    final minutes = px / CalendarTimeline._rowHeight * 60;
    final snapped = (minutes / _snapMinutes).round() * _snapMinutes;
    return snapped / 60 * CalendarTimeline._rowHeight;
  }

  /// 拖拽中的吸附显示几何：[displayTop, displayBottom]（均为含缝的块体
  /// 边缘，直接用于 Positioned）。
  /// 拖上缘时吸附顶边、拖下缘时吸附底边，另一侧保持；吸附后不足
  /// 最小高度或越出网格时把被拖侧钳回来。
  (double, double) _displayGeometry() {
    var top = widget.top + _adjustTop;
    var bottom = _rawBottom + _adjustBottom;
    if (_dragging && _dragTopEdge != null) {
      if (_dragTopEdge!) {
        top = _snapPx(top).clamp(0.0, bottom - _minHeight - _edgeGap);
      } else {
        bottom = _snapPx(
          bottom,
        ).clamp(top + _minHeight + _edgeGap, _gridHeight);
      }
    }
    return (top.clamp(0.0, _gridHeight), bottom.clamp(0.0, _gridHeight));
  }

  void _dragStart(bool topEdge) {
    _cancelLongPress();
    _dragging = true;
    _dragTopEdge = topEdge;
  }

  void _dragUpdate(bool topEdge, DragUpdateDetails d) {
    _cancelLongPress();
    setState(() {
      if (topEdge) {
        final maxTop = widget.height + _adjustBottom - _minHeight;
        _adjustTop = (_adjustTop + d.delta.dy).clamp(-widget.top, maxTop);
      } else {
        final minBottom = _minHeight - widget.height + _adjustTop;
        final maxBottom =
            _gridHeight - widget.top - widget.height - _edgeGap - _adjustTop;
        _adjustBottom = (_adjustBottom + d.delta.dy).clamp(
          minBottom,
          maxBottom,
        );
      }
    });
  }

  void _dragEnd() {
    if (!_dragging) return;
    // 先取吸附后的显示几何（依赖 _dragging/_dragTopEdge 标记），再清标记。
    final (top, bottom) = _displayGeometry();
    _dragging = false;
    _dragTopEdge = null;
    // 本地偏移固化成吸附后几何：回写往返期间块体停在松手所见位置，
    // 不闪回未吸附的旧值。
    _adjustTop = top - widget.top;
    _adjustBottom = bottom - _rawBottom;
    setState(() {});
    final base = DateTime(
      widget.task.start.year,
      widget.task.start.month,
      widget.task.start.day,
    );
    DateTime at(double px) {
      final minutes = px / CalendarTimeline._rowHeight * 60;
      final snapped = (minutes / _snapMinutes).round() * _snapMinutes;
      return base.add(
        Duration(minutes: CalendarTimeline._startHour.toInt() * 60 + snapped),
      );
    }

    final start = at(top);
    final end = at(bottom);
    // 几何没变（原地点了一下边缘）就不打扰仓储。
    if (start == widget.task.start && end == (widget.task.end ?? start)) {
      if (_adjustTop != 0 || _adjustBottom != 0) {
        setState(() {
          _adjustTop = 0;
          _adjustBottom = 0;
        });
      }
      return;
    }
    widget.onResize?.call(widget.task, start, end);
    // 回写失败（或写入丢失）兜底：600ms 内父级没带来新几何就复位，
    // 不让块体停在拖拽后的假位置。
    _resetFallback?.cancel();
    _resetFallback = Timer(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      if (_adjustTop != 0 || _adjustBottom != 0) {
        setState(() {
          _adjustTop = 0;
          _adjustBottom = 0;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final (displayTop, displayBottom) = _displayGeometry();
    final top = displayTop;
    final height = math.max(_minHeight, displayBottom - displayTop);
    final canResize = _canResize;
    final showTime = !widget.dense && height >= 42;
    // 短事件也给手柄：命中条高度压到块高一半以内，圆点只在块足够高时
    // 画（避免压住标题文字）；低块整条边缘就是拖拽热区。
    final zoneH = math.min(_handleZone, height / 2);
    // 横向内边距随块宽收：窄块（周视图多泳道时只有 20 出头 px）再留 7px
    // 两边，内容区就被挤成 0 宽，标题会画到块外、盖住旁边的泳道。
    final hPad = (widget.width * 0.25).clamp(2.0, 7.0);
    final block = Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: hPad,
                vertical: widget.dense ? 3 : 4,
              ),
              decoration: BoxDecoration(
                // 少色块：块体不垫任务色浅底，强调只由 1px 任务色描边
                // 承担（与全天 chip 一样只留线），任务色仍能一眼认出。
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: widget.color.withValues(alpha: 0.55),
                  width: 1,
                ),
              ),
              // 内容裁到圆角框内：标题再长也只在自己这块里显示
              // （窄块里一个汉字就超出内容区，不裁会画到隔壁那块上）。
              clipBehavior: Clip.hardEdge,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.task.title,
                    maxLines: showTime ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: widget.dense ? 10.5 : 12,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      color: palette.textPrimary,
                    ),
                  ),
                  if (showTime)
                    Text(
                      '${widget.task.start.hour.toString().padLeft(2, '0')}:'
                      '${widget.task.start.minute.toString().padLeft(2, '0')}',
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.2,
                        color: palette.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        // 拖拽中的时间气泡：贴被拖边缘内侧，显示吸附后的时刻。
        if (_dragging && _dragTopEdge != null)
          Positioned(
            top: _dragTopEdge! ? 2 : null,
            bottom: _dragTopEdge! ? null : 2,
            right: 2,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: widget.color,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _bubbleText(displayTop, displayBottom, _dragTopEdge!),
                  style: TextStyle(
                    fontSize: 9.5,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    color: palette.background,
                  ),
                ),
              ),
            ),
          ),
        if (canResize) ...[
          // 手柄贴块内边缘：Positioned 超出父盒的部分不参与命中测试，
          // 放在块内才能稳定抢到纵向拖拽。
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: zoneH,
            child: _handle(true, height >= 30, zoneH),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: zoneH,
            child: _handle(false, height >= 30, zoneH),
          ),
        ],
      ],
    );

    // 长按块 = 悬浮卡片菜单（iOS 上下文菜单）。用 Listener + 定时器自己判
    // （见 [_armLongPress] 为什么不走 GestureDetector，以及手柄区为什么
    // 推迟到抬手）：块体 tap、手柄 verticalDrag 的竞技场成员与改动前完全
    // 一致。块在 Stack 上层先命中，空白区的长按新建收不到它的指针。
    return Positioned(
      left: widget.left,
      width: widget.width,
      top: top,
      height: height,
      child: widget.onLongPressMenu == null
          ? block
          : Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _armLongPress,
              onPointerMove: _onBlockMove,
              onPointerUp: _onBlockUp,
              onPointerCancel: (_) => _cancelLongPress(),
              child: block,
            ),
    );
  }

  /// 气泡文案：拖上缘显示新开始时刻，拖下缘显示新结束时刻。
  String _bubbleText(double top, double bottom, bool topEdge) {
    final px = topEdge ? top : bottom;
    final minutes =
        (px / CalendarTimeline._rowHeight * 60).round() +
        CalendarTimeline._startHour.toInt() * 60;
    final clamped = minutes.clamp(0, 24 * 60 - 1);
    return '${(clamped ~/ 60).toString().padLeft(2, '0')}:'
        '${(clamped % 60).toString().padLeft(2, '0')}';
  }

  Widget _handle(bool topEdge, bool showDot, double zoneH) {
    // 圆点骑在块体边缘上：第 3 轮反馈「上下 border 不要圆圈」+ 参考图
    // （实心条 + 骑在条两端的实心圆点）。热区仍在块内（Positioned 超出
    // 父盒的部分不参与命中测试），圆点只是画出去一半。
    return GestureDetector(
      key: ValueKey(
        'timeline-resize-${topEdge ? 'start' : 'end'}-${widget.task.id}',
      ),
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) => _dragStart(topEdge),
      onVerticalDragUpdate: (d) => _dragUpdate(topEdge, d),
      onVerticalDragEnd: (_) => _dragEnd(),
      onVerticalDragCancel: () => _dragEnd(),
      child: SizedBox.expand(
        // 短事件不画圆点（会压住标题），整条边缘就是拖拽热区。
        child: showDot
            ? Center(
                child: Transform.translate(
                  offset: Offset(0, topEdge ? -zoneH / 2 : zoneH / 2),
                  child: Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: widget.color,
                    ),
                  ),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

/// 草稿条的数据：起止时刻（点击空白换算 + 拖拽圆点调整后的最终值）。
class _TimelineDraft {
  const _TimelineDraft({required this.start, required this.end});

  final DateTime start;
  final DateTime end;
}

/// 「+ 新建日程」草稿条（参考图的实心条形）：点空白后先落下这一条，
/// 点它才打开新建面板。上下边缘的实心圆点可拖拽调起止（15 分钟吸附），
/// 调整结果经 [onResize] 回给时间轴更新 [_TimelineDraft]。
class _TimelineDraftBar extends StatefulWidget {
  const _TimelineDraftBar({
    super.key,
    required this.day,
    required this.left,
    required this.width,
    required this.top,
    required this.height,
    required this.palette,
    required this.onCreate,
    required this.onResize,
  });

  /// 本条所在列的自然日（拖拽边缘换算回时刻用）。
  final DateTime day;
  final double left;
  final double width;
  final double top;
  final double height;
  final CalendarPalette palette;
  final VoidCallback onCreate;
  final void Function(DateTime start, DateTime end) onResize;

  @override
  State<_TimelineDraftBar> createState() => _TimelineDraftBarState();
}

class _TimelineDraftBarState extends State<_TimelineDraftBar> {
  static const int _snapMinutes = 15;
  static const double _minHeight = 26;
  static const double _handleZone = 14;
  static const double _edgeGap = 2.0;

  double _adjustTop = 0;
  double _adjustBottom = 0;
  bool _dragging = false;
  bool? _dragTopEdge;

  @override
  void didUpdateWidget(covariant _TimelineDraftBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.top != widget.top || oldWidget.height != widget.height) {
      _adjustTop = 0;
      _adjustBottom = 0;
    }
  }

  double get _gridHeight =>
      CalendarTimeline._hours * CalendarTimeline._rowHeight;

  /// 15 分钟网格吸附（px 口径），与事件块同参。
  double _snapPx(double px) {
    final minutes = px / CalendarTimeline._rowHeight * 60;
    final snapped = (minutes / _snapMinutes).round() * _snapMinutes;
    return snapped / 60 * CalendarTimeline._rowHeight;
  }

  /// 拖拽中的吸附显示几何（含缝口径与事件块一致：height = 底 - 顶 - 2）。
  (double, double) _geometry() {
    final rawBottom = widget.top + widget.height + _edgeGap;
    var top = widget.top + _adjustTop;
    var bottom = rawBottom + _adjustBottom;
    if (_dragging && _dragTopEdge != null) {
      if (_dragTopEdge!) {
        top = _snapPx(top).clamp(0.0, bottom - _minHeight - _edgeGap);
      } else {
        bottom = _snapPx(bottom).clamp(
          top + _minHeight + _edgeGap,
          _gridHeight,
        );
      }
    }
    return (top.clamp(0.0, _gridHeight), bottom.clamp(0.0, _gridHeight));
  }

  void _dragStart(bool topEdge) {
    _dragging = true;
    _dragTopEdge = topEdge;
  }

  void _dragUpdate(bool topEdge, DragUpdateDetails d) {
    setState(() {
      if (topEdge) {
        final maxTop = widget.height + _adjustBottom - _minHeight;
        _adjustTop = (_adjustTop + d.delta.dy).clamp(-widget.top, maxTop);
      } else {
        final minBottom = _minHeight - widget.height + _adjustTop;
        final maxBottom =
            _gridHeight - widget.top - widget.height - _edgeGap - _adjustTop;
        _adjustBottom = (_adjustBottom + d.delta.dy).clamp(
          minBottom,
          maxBottom,
        );
      }
    });
  }

  void _dragEnd() {
    if (!_dragging) return;
    final (top, bottom) = _geometry();
    _dragging = false;
    _dragTopEdge = null;
    // 吸附后的几何换算回时刻，交父级更新草稿（重建时几何变化会清零
    // 本地位移，条停在松手所见位置，不闪回旧值）。
    final baseMinutes = CalendarTimeline._startHour.toInt() * 60;
    DateTime at(double px) {
      final minutes =
          (px / CalendarTimeline._rowHeight * 60).round() + baseMinutes;
      return DateTime(
        widget.day.year,
        widget.day.month,
        widget.day.day,
      ).add(Duration(minutes: minutes));
    }

    widget.onResize(at(top), at(bottom));
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final (displayTop, displayBottom) = _geometry();
    final top = displayTop;
    final height = math.max(_minHeight, displayBottom - displayTop);
    final zoneH = math.min(_handleZone, height / 2);
    final showTime = height >= 42;
    final bar = Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onCreate,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: palette.accent,
                borderRadius: BorderRadius.circular(10),
              ),
              clipBehavior: Clip.hardEdge,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add, size: 14, color: palette.onAccent),
                      const SizedBox(width: 2),
                      Flexible(
                        child: Text(
                          '新建日程',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                            color: palette.onAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (showTime)
                    Text(
                      '${_formatClock(displayTop)} – ${_formatClock(displayBottom)}',
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.2,
                        color: palette.onAccent.withValues(alpha: 0.85),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        // 上下边缘的实心圆点骑在条体边缘上（画出去一半）；拖拽热区仍在
        // 条内（Positioned 超出父盒的部分不参与命中测试）。
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: zoneH,
          child: GestureDetector(
            key: const ValueKey('timeline-draft-resize-start'),
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) => _dragStart(true),
            onVerticalDragUpdate: (d) => _dragUpdate(true, d),
            onVerticalDragEnd: (_) => _dragEnd(),
            onVerticalDragCancel: () => _dragEnd(),
            child: SizedBox.expand(
              child: Center(
                child: Transform.translate(
                  offset: Offset(0, -zoneH / 2),
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: palette.accent,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          height: zoneH,
          child: GestureDetector(
            key: const ValueKey('timeline-draft-resize-end'),
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) => _dragStart(false),
            onVerticalDragUpdate: (d) => _dragUpdate(false, d),
            onVerticalDragEnd: (_) => _dragEnd(),
            onVerticalDragCancel: () => _dragEnd(),
            child: SizedBox.expand(
              child: Center(
                child: Transform.translate(
                  offset: Offset(0, zoneH / 2),
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: palette.accent,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    return Positioned(
      left: widget.left,
      width: widget.width,
      top: top,
      height: height,
      child: bar,
    );
  }
}

/// 拖拽气泡/草稿条时刻标签用的时钟文案（px → HH:MM）。
String _formatClock(double px) {
  final minutes =
      (px / CalendarTimeline._rowHeight * 60).round() +
      CalendarTimeline._startHour.toInt() * 60;
  final clamped = minutes.clamp(0, 24 * 60 - 1);
  return '${(clamped ~/ 60).toString().padLeft(2, '0')}:'
      '${(clamped % 60).toString().padLeft(2, '0')}';
}

/// 泳道布局结果：任务 + 在簇内的泳道号 / 簇内总泳道数。
class TimelineLane {
  const TimelineLane(this.task, this.lane, this.lanes);

  final CalendarTask task;
  final int lane;
  final int lanes;
}

/// 一个「簇」= 时间上互相重叠的一组事件（簇内才有泳道竞争）。
///
/// [dropped] 是因泳道上限被削减掉的事件：界面上以「+N」角标提示，
/// 用户知道这一格还压着别的日程，而不是以为只有显示出来的那几条。
class TimelineCluster {
  const TimelineCluster({
    required this.lanes,
    required this.laneCount,
    required this.dropped,
  });

  /// 簇内实际画出来的泳道（每条一个 [TimelineLane]）。
  final List<TimelineLane> lanes;

  /// 簇内用掉的泳道数（= 各条 [TimelineLane.lanes]）。
  final int laneCount;

  /// 被削减掉的事件。
  final List<CalendarTask> dropped;

  /// 被削减掉的事件数。
  int get hidden => dropped.length;
}

/// 「+N」角标：这一格还压着 [hidden] 条没画出来的日程。
///
/// 贴在簇的**底部**、列内右侧（不越到邻日上），且避开块体的下边缘拖拽
/// 手柄——角标压在手柄上会让那一列看着「没有拖拽点」。
class _TimelineMoreBadge extends StatelessWidget {
  const _TimelineMoreBadge({required this.hidden, required this.palette});

  final int hidden;
  final CalendarPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: palette.background.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: palette.divider, width: 0.6),
      ),
      child: Text(
        '+$hidden',
        style: TextStyle(
          fontSize: 9,
          height: 1.1,
          fontWeight: FontWeight.w700,
          color: palette.textSecondary,
        ),
      ),
    );
  }
}

/// 日程页：未来两周按天分组。
class CalendarAgendaPane extends StatelessWidget {
  const CalendarAgendaPane({
    super.key,
    required this.groups,
    required this.today,
    required this.palette,
    required this.loading,
    required this.storageAvailable,
    this.storageMessage,
    this.onRetry,
    required this.onToggle,
    required this.onEdit,
    required this.onMenu,
  });

  final List<MapEntry<DateTime, List<CalendarTask>>> groups;
  final DateTime today;
  final CalendarPalette palette;
  final bool loading;
  final bool storageAvailable;
  final String? storageMessage;
  final VoidCallback? onRetry;
  final ValueChanged<CalendarTask> onToggle;
  final ValueChanged<CalendarTask> onEdit;

  /// 「⋯」/ 长按：在按钮旁弹出悬浮卡片菜单（编辑 / 完成 / 删除）。
  final void Function(BuildContext anchorContext, CalendarTask task) onMenu;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: palette.accent,
          ),
        ),
      );
    }
    if (!storageAvailable) {
      return Padding(
        padding: const EdgeInsets.only(top: 32),
        child: Text(
          storageMessage ?? '本地数据库未就绪',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: palette.textSecondary),
        ),
      );
    }
    if (groups.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.local_cafe_outlined,
              size: 44,
              color: palette.textSecondary,
            ),
            const SizedBox(height: 10),
            Text(
              '未来两周还没有日程',
              style: TextStyle(fontSize: 13, color: palette.textSecondary),
            ),
            const SizedBox(height: 4),
            Text(
              '休息，也是日程',
              style: TextStyle(
                fontSize: 11,
                color: palette.textSecondary.withValues(alpha: 0.85),
              ),
            ),
          ],
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, 116),
      itemCount: groups.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final entry = groups[index];
        final day = entry.key;
        final diff = day.difference(today).inDays;
        final rel = diff == 0
            ? '今天'
            : (diff == 1 ? '明天' : (diff == -1 ? '昨天' : null));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 12, 2, 2),
              child: Row(
                children: [
                  if (rel != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text(
                        rel,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: palette.accent,
                        ),
                      ),
                    ),
                  Text(
                    '${day.month}月${day.day}日',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '星期${'一二三四五六日'[day.weekday - DateTime.monday]}',
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            for (final task in entry.value)
              _AgendaRow(
                task: task,
                palette: palette,
                onToggle: () => onToggle(task),
                onEdit: () => onEdit(task),
                onMenu: (anchor) => onMenu(anchor, task),
              ),
          ],
        );
      },
    );
  }
}

class _AgendaRow extends StatelessWidget {
  const _AgendaRow({
    required this.task,
    required this.palette,
    required this.onToggle,
    required this.onEdit,
    required this.onMenu,
  });

  final CalendarTask task;
  final CalendarPalette palette;
  final VoidCallback onToggle;
  final VoidCallback onEdit;
  final ValueChanged<BuildContext> onMenu;

  @override
  Widget build(BuildContext context) {
    final color = calendarTaskColor(task.colorValue, task.id);
    final timeLabel = task.allDay
        ? '全天'
        : '${task.start.hour.toString().padLeft(2, '0')}:'
              '${task.start.minute.toString().padLeft(2, '0')} – '
              '${(task.end ?? task.start).hour.toString().padLeft(2, '0')}:'
              '${(task.end ?? task.start).minute.toString().padLeft(2, '0')}';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // 点卡 = 打开编辑（原型：日程点卡 → selectDate + openSheet({task})）；
      // 勾完成只由左侧圆点承担。
      onTap: onEdit,
      // 长按 = 弹出菜单（iOS 上下文菜单），删除走菜单里的红字项。
      onLongPress: () => onMenu(context),
      child: Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.fromLTRB(13, 11, 6, 11),
        decoration: BoxDecoration(
          color: palette.surfaceAlt,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggle,
              child: Container(
                width: 21,
                height: 21,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: task.completed ? palette.accent : null,
                  border: task.completed
                      ? null
                      : Border.all(color: palette.divider, width: 1.5),
                ),
                child: task.completed
                    ? const Icon(Icons.check, size: 13, color: Colors.white)
                    : null,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: task.completed
                          ? palette.completed
                          : palette.textPrimary,
                      decoration: task.completed
                          ? TextDecoration.lineThrough
                          : TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        timeLabel,
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            // 「⋯」= 悬浮卡片菜单入口（编辑 / 完成 / 删除）。
            Builder(
              builder: (buttonContext) => GestureDetector(
                key: ValueKey('agenda-menu-${task.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onMenu(buttonContext),
                child: Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.more_horiz,
                    size: 18,
                    color: palette.textSecondary.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
