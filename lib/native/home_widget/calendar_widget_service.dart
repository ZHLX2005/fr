import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../../core/calendar/domain/calendar_task.dart';

/// 日历族桌面小组件服务（今日日程 + 单任务）。
///
/// 同步策略与 [TimetableWidgetService] 同口径：Dart 端写 SharedPreferences
/// （home_widget 插件的全局 KV），Kotlin 端只做渲染；主进程被杀后系统
/// 30 分钟周期 onUpdate 仍能正确显示。
///
/// 单任务小组件的实例绑定（home_widget 的 KV 是全局的，只能按 key 区分）：
/// - pin 前先写 `calendar_task_widget_pending`，再 requestPinWidget；
/// - pin 后（以及每次进入日历页）用 [reconcileTaskWidgets] 枚举已安装实例，
///   给尚未绑定的实例按 pending 写 `calendar_task_widget_<id>`；
/// - 任务增改后 [syncTask] 把数据重写给所有绑定了该任务 id 的实例。
class CalendarWidgetService {
  CalendarWidgetService._();

  // 必须用 qualifiedAndroidName 全限定类名，否则 home_widget 插件拼包名 +
  // 简单类名找不到子包 .native.widget 下的 Provider（异常被静默吞掉）。
  static const String _calendarProvider =
      'io.github.xiaodouzi.fr.native.widget.CalendarWidgetProvider';
  static const String _taskProvider =
      'io.github.xiaodouzi.fr.native.widget.CalendarTaskWidgetProvider';

  static const String _calendarJsonKey = 'calendar_widget_json';
  static const String _pendingKey = 'calendar_task_widget_pending';
  static const String _pendingIdKey = 'calendar_task_widget_pending_id';

  /// 「今日日程」小组件：今天的日期行 + 最多 6 条任务（[tasks] 已按开始时间
  /// 排序；全天任务 time 传「全天」）。日历页每次刷新后调用。
  static Future<void> updateToday(
    DateTime today,
    List<CalendarTask> tasks, {
    int maxRows = 6,
  }) async {
    if (kIsWeb) return;
    try {
      final weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
      final rows = <Map<String, Object?>>[];
      for (final task in tasks.take(maxRows)) {
        final time = task.allDay
            ? '全天'
            : '${task.start.hour.toString().padLeft(2, '0')}:'
                '${task.start.minute.toString().padLeft(2, '0')}';
        rows.add({'time': time, 'title': task.title, 'done': task.completed});
      }
      final json =
          '{"date":"${today.month}月${today.day}日 ${weekdays[today.weekday - 1]}",'
          '"tasks":${_encodeRows(rows)}}';
      await HomeWidget.saveWidgetData(_calendarJsonKey, json);
      await HomeWidget.updateWidget(qualifiedAndroidName: _calendarProvider);
    } catch (error, stack) {
      debugPrint(
        '[CalendarWidgetService] updateToday failed: $error\n$stack',
      );
    }
  }

  static String _encodeRows(List<Map<String, Object?>> rows) {
    final buf = StringBuffer('[');
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (i > 0) buf.write(',');
      buf.write(
        '{"time":"${row['time']}",'
        '"title":"${(row['title'] as String).replaceAll('"', "'")}",'
        '"done":${row['done']}}',
      );
    }
    buf.write(']');
    return buf.toString();
  }

  /// 「添加到桌面」：把任务写成 pending 数据后请求系统弹出钉选对话框。
  /// pin 结果是异步的用户操作——钉选完成后由 [reconcileTaskWidgets] 补绑定。
  static Future<void> pinTask(CalendarTask task) async {
    if (kIsWeb) return;
    try {
      await HomeWidget.saveWidgetData(_pendingKey, _taskJson(task));
      await HomeWidget.saveWidgetData<int>(_pendingIdKey, task.id);
      final supported =
          await HomeWidget.isRequestPinWidgetSupported() ?? false;
      if (!supported) return;
      await HomeWidget.requestPinWidget(
        qualifiedAndroidName: _taskProvider,
      );
      // 给系统钉选对话框一点时间；用户取消也无害（下次 reconcile 再试）。
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      await reconcileTaskWidgets();
    } catch (error, stack) {
      debugPrint('[CalendarWidgetService] pinTask failed: $error\n$stack');
    }
  }

  /// 把 [task] 的最新数据重写给所有绑定了该任务 id 的单任务小组件实例。
  /// 任务编辑 / 勾完成 / 删除后调用（删除传 null 只清绑定）。
  static Future<void> syncTask(CalendarTask? task, {int? taskId}) async {
    if (kIsWeb) return;
    try {
      final id = task?.id ?? taskId;
      if (id == null) return;
      final infos = await _taskWidgets();
      for (final info in infos) {
        final widgetId = info.androidWidgetId;
        if (widgetId == null) continue;
        final bound = await HomeWidget.getWidgetData<int>(_bindKey(widgetId));
        if (bound != id) continue;
        await HomeWidget.saveWidgetData(
          _dataKey(widgetId),
          task == null ? '' : _taskJson(task),
        );
      }
      await HomeWidget.updateWidget(qualifiedAndroidName: _taskProvider);
    } catch (error, stack) {
      debugPrint('[CalendarWidgetService] syncTask failed: $error\n$stack');
    }
  }

  /// 绑定补齐：给所有还没有绑定的单任务小组件实例写 pending 任务的数据。
  /// pin 完成后、以及每次进入日历页时调用（覆盖「钉选后没等 reconcile 就
  /// 退出应用」的场景）。
  static Future<void> reconcileTaskWidgets() async {
    if (kIsWeb) return;
    try {
      final pending = await HomeWidget.getWidgetData<String>(_pendingKey);
      final pendingId = await HomeWidget.getWidgetData<int>(_pendingIdKey);
      if (pending == null || pending.isEmpty || pendingId == null) return;
      var changed = false;
      final infos = await _taskWidgets();
      for (final info in infos) {
        final widgetId = info.androidWidgetId;
        if (widgetId == null) continue;
        final bound = await HomeWidget.getWidgetData<int>(_bindKey(widgetId));
        if (bound != null) continue;
        await HomeWidget.saveWidgetData<int>(_bindKey(widgetId), pendingId);
        await HomeWidget.saveWidgetData<String>(
          _dataKey(widgetId),
          pending,
        );
        changed = true;
      }
      if (changed) {
        await HomeWidget.updateWidget(qualifiedAndroidName: _taskProvider);
      }
    } catch (error, stack) {
      debugPrint(
        '[CalendarWidgetService] reconcileTaskWidgets failed: $error\n$stack',
      );
    }
  }

  static Future<List<HomeWidgetInfo>> _taskWidgets() async {
    final infos = await HomeWidget.getInstalledWidgets();
    return infos
        .where(
          (info) =>
              info.androidClassName == 'CalendarTaskWidgetProvider' ||
              (info.androidClassName ?? '').endsWith('.CalendarTaskWidgetProvider'),
        )
        .toList();
  }

  static String _bindKey(int widgetId) => 'calendar_task_widget_bind_$widgetId';
  static String _dataKey(int widgetId) => 'calendar_task_widget_$widgetId';

  static String _taskJson(CalendarTask task) {
    final time = task.allDay
        ? '${task.start.month}月${task.start.day}日 全天'
        : '${task.start.month}月${task.start.day}日 '
            '${task.start.hour.toString().padLeft(2, '0')}:'
            '${task.start.minute.toString().padLeft(2, '0')}';
    return '{"title":"${task.title.replaceAll('"', "'")}",'
        '"time":"$time",'
        '"done":${task.completed}}';
  }
}
