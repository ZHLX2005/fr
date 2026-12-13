// 日历调试台的内存仓储：可写、可增删改勾选，语义对齐 SQLite 实现。
//
// 为什么不是只读桩：调试交互（拖拽改时长、勾选完成、删除、快速添加）都
// 会写回仓储，桩实现要么报错要么静默吞掉，调试时反而要先分辨「是 UI 坏了
// 还是桩没实现」。这里维护一个 List，行为与 `SqliteCalendarRepository`
// 保持同一口径：
// - `tasksOnDay`：跨天任务在覆盖到的每一天都出现；
// - `taskDateKeysBetween`：`end` 含当天（与 SQLite 实现一致）；
// - 排序：全天优先 → 未完成优先 → 开始时间。

import '../../core/calendar/domain/calendar_date_utils.dart';
import '../../core/calendar/domain/calendar_task.dart';
import '../../core/storage/calendar_store.dart';

/// 可写内存仓储 + 一组围绕「今天」铺开的种子数据。
class CalendarLabRepository implements CalendarTaskRepository {
  CalendarLabRepository({DateTime? today}) {
    _seed(today ?? DateTime.now());
  }

  final List<CalendarTask> _tasks = <CalendarTask>[];
  int _nextId = 1;

  /// 种子数据：覆盖泳道重叠、全天、已完成、跨天、其它月份（年视图标记）。
  void _seed(DateTime now) {
    final today = calendarDateOnly(now);
    final yesterday = today.subtract(const Duration(days: 1));
    final monthStart = DateTime(today.year, today.month, 1);
    final nextMonth = DateTime(today.year, today.month + 1, 1);

    void add({
      required String title,
      required DateTime start,
      DateTime? end,
      String? notes,
      bool allDay = false,
      bool completed = false,
      int? colorValue,
    }) {
      final now = DateTime.now();
      _tasks.add(
        CalendarTask(
          id: _nextId++,
          title: title,
          notes: notes,
          start: start,
          end: end,
          allDay: allDay,
          completedAt: completed ? now : null,
          colorValue: colorValue,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }

    DateTime at(int hour, int minute) =>
        DateTime(today.year, today.month, today.day, hour, minute);

    // 今天：两条重叠（验证泳道并排）+ 一条被拖过的短任务。
    add(
      title: '晨会 · 需求对齐',
      start: at(8, 0),
      end: at(9, 15),
      notes: '站会 15 分钟，剩下聊本周排期',
    );
    add(title: '写代码', start: at(8, 45), end: at(10, 30));
    add(title: '午休', start: at(12, 30), end: at(13, 15), completed: true);
    add(title: '健身', start: at(19, 0), end: at(20, 0));

    // 今天：全天 + 跨天任务。跨天的用全天任务表达（时间轴里跨天事件会
    // 在每列画一整条竖带，那不是我们要展示的形态）。
    add(
      title: '产品评审日',
      start: calendarDateOnly(today),
      end: calendarDateOnly(today).add(const Duration(days: 1)),
      allDay: true,
    );
    add(
      title: '出差 · 上海',
      start: calendarDateOnly(today),
      end: calendarDateOnly(today).add(const Duration(days: 3)),
      allDay: true,
    );
    // 跨零点的定时任务：当天 22:00 到次日 01:30，验证时间轴按日裁剪。
    add(
      title: '夜间发布',
      start: at(22, 0),
      end: calendarDateOnly(today)
          .add(const Duration(days: 1, hours: 1, minutes: 30)),
    );

    // 本周其它天：让周视图每一列都有内容。
    for (var i = 1; i <= 6; i++) {
      final day = today.add(Duration(days: i));
      add(
        title: '日程 $i',
        start: DateTime(day.year, day.month, day.day, 9 + i, 0),
        end: DateTime(day.year, day.month, day.day, 10 + i, 30),
      );
    }

    // 昨天：已完成，验证「显示已完成」开关。
    add(
      title: '回顾 · 昨天',
      start: DateTime(
        yesterday.year,
        yesterday.month,
        yesterday.day,
        20,
        0,
      ),
      end: DateTime(yesterday.year, yesterday.month, yesterday.day, 21, 0),
      completed: true,
    );

    // 其它月份：年视图迷你月卡要有圆点与计数。
    add(
      title: '月初计划',
      start: monthStart.add(const Duration(hours: 10)),
      end: monthStart.add(const Duration(hours: 11)),
    );
    add(
      title: '下月 kickoff',
      start: nextMonth.add(const Duration(hours: 14)),
      end: nextMonth.add(const Duration(hours: 15)),
    );
  }

  @override
  Future<List<CalendarTask>> tasksOnDay(
    DateTime day, {
    bool includeCompleted = true,
  }) async {
    final start = calendarDayStart(day);
    final end = calendarDayEnd(day);
    final out = _tasks.where((task) {
      // 与 SQLite：start_at < dayEnd AND (end_at IS NULL ? start_at >= dayStart
      // : end_at > dayStart)。
      if (!task.start.isBefore(end)) return false;
      final taskEnd = task.end;
      if (taskEnd == null) return !task.start.isBefore(start);
      return taskEnd.isAfter(start);
    }).toList();
    if (!includeCompleted) out.removeWhere((task) => task.completed);
    out.sort((a, b) {
      if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
      if (a.completed != b.completed) return a.completed ? 1 : -1;
      return a.start.compareTo(b.start);
    });
    return out;
  }

  @override
  Future<Set<String>> taskDateKeysBetween(
    DateTime start,
    DateTime end, {
    bool includeCompleted = true,
  }) async {
    final rangeStart = calendarDayStart(start);
    final rangeEnd = calendarDayEnd(end);
    final rangeLast = rangeEnd.subtract(const Duration(days: 1));
    final result = <String>{};
    for (final task in _tasks) {
      if (!includeCompleted && task.completed) continue;
      if (!task.start.isBefore(rangeEnd)) continue;
      final taskEnd = task.end;
      if (taskEnd != null && !taskEnd.isAfter(rangeStart)) continue;

      final taskStart = calendarDateOnly(task.start);
      DateTime lastDay;
      if (taskEnd == null) {
        lastDay = taskStart;
      } else {
        final endDay = calendarDateOnly(taskEnd);
        final endsAtMidnight =
            taskEnd.hour == 0 &&
            taskEnd.minute == 0 &&
            taskEnd.second == 0 &&
            taskEnd.millisecond == 0;
        lastDay = endsAtMidnight
            ? endDay.subtract(const Duration(days: 1))
            : endDay;
      }

      var cursor = calendarMaxDate(taskStart, rangeStart);
      final limit = calendarMinDate(lastDay, rangeLast);
      while (!cursor.isAfter(limit)) {
        result.add(calendarDateKey(cursor));
        cursor = cursor.add(const Duration(days: 1));
      }
    }
    return result;
  }

  @override
  Future<CalendarTask> create(CalendarTaskDraft draft) async {
    final title = draft.title.trim();
    if (title.isEmpty) {
      throw ArgumentError.value(draft.title, 'title', '任务标题不能为空');
    }
    final now = DateTime.now();
    final start = draft.allDay ? calendarDayStart(draft.start) : draft.start;
    final end =
        draft.end ??
        (draft.allDay
            ? start.add(const Duration(days: 1))
            : start.add(const Duration(hours: 1)));
    final task = CalendarTask(
      id: _nextId++,
      title: title,
      notes: draft.notes?.trim().isEmpty == true ? null : draft.notes?.trim(),
      start: start,
      end: end,
      allDay: draft.allDay,
      priority: draft.priority,
      colorValue: draft.colorValue,
      reminderLeadMinutes: draft.reminderLeadMinutes,
      reminderCount: draft.reminderCount,
      reminderIntervalMinutes: draft.reminderIntervalMinutes,
      repeatsAnnually: draft.repeatsAnnually,
      createdAt: now,
      updatedAt: now,
    );
    _tasks.add(task);
    return task;
  }

  @override
  Future<void> update(CalendarTask task) async {
    final index = _tasks.indexWhere((t) => t.id == task.id);
    if (index < 0) return;
    _tasks[index] = task.copyWith(updatedAt: DateTime.now());
  }

  @override
  Future<void> toggleCompleted(CalendarTask task) async {
    final index = _tasks.indexWhere((t) => t.id == task.id);
    if (index < 0) return;
    final current = _tasks[index];
    final now = DateTime.now();
    _tasks[index] = current.completed
        ? current.copyWith(clearCompletedAt: true, updatedAt: now)
        : current.copyWith(completedAt: now, updatedAt: now);
  }

  @override
  Future<void> delete(int id) async {
    _tasks.removeWhere((t) => t.id == id);
  }
}

/// 内存键值设置：会话内可写，刷新页面回到默认值。
///
/// 日历页只读 `calendar.showCompleted` / `calendar.mondayFirst`，用 Map
/// 存就够——用 Map 而不是常量返回，是为了让设置面板的开关在调试期间能
/// 真正生效并保持到本次会话结束。
class CalendarLabSettings implements KeyValueRepository {
  CalendarLabSettings([Map<String, String>? initial])
    : _values = <String, String>{...?initial};

  final Map<String, String> _values;

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> remove(String key) async => _values.remove(key);
}
