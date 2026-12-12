// 任务提醒的系统级调度。
//
// 每个任务可配置「提前量 + 次数 + 间隔」（参考系统时钟稍后提醒的口径）：
// 首次在开始前 lead 分钟响，之后每隔 interval 分钟再响一次，共 count 次。
// 任务的每次增改删完成都会全量重排该任务的通知：先取消旧的（按 id 段），
// 再把未来时刻逐条注册到系统通知栏；已过去的时刻直接跳过。
//
// 时间口径：调度用绝对时刻（TZDateTime.from(…, tz.UTC) 保留 instant），
// 不依赖 IANA 时区库名——设备改时区后已注册的系统闹钟仍是正确时刻。
// 全天任务的基准时刻为当天 09:00（开始时刻是 0 点，午夜响铃无意义），
// 见 [CalendarTask.reminderBase]。

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../domain/calendar_task.dart';

/// 单任务最大提醒次数（与表单选项一致）。
const int kReminderMaxCount = 5;

/// 系统通知 id 段位：taskId * 10 + 次序。Android 通知 id 上限 2^31-1，
/// 本地任务 id 远小于 2.1 亿，安全。
int reminderNotificationId(int taskId, int index) => taskId * 10 + index;

/// 计算提醒触发时刻（未过滤已过去时刻）。
///
/// [start] 传任务的开始时刻；全天任务请传 [CalendarTask.reminderBase]。
/// [leadMinutes] 为 null 表示不提醒，返回空表。
List<DateTime> reminderFireTimes({
  required DateTime start,
  required int? leadMinutes,
  required int count,
  required int intervalMinutes,
}) {
  if (leadMinutes == null) return const <DateTime>[];
  final DateTime first = start.subtract(Duration(minutes: leadMinutes));
  return <DateTime>[
    for (var i = 0; i < count; i++)
      first.add(Duration(minutes: i * intervalMinutes)),
  ];
}

class CalendarReminderScheduler {
  CalendarReminderScheduler._();

  static final CalendarReminderScheduler instance =
      CalendarReminderScheduler._();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  static const String _channelId = 'calendar_reminders';
  static const String _channelName = '任务提醒';

  Future<void> _ensureInit() async {
    if (_initialized) return;
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      tzdata.initializeTimeZones();
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
        onDidReceiveNotificationResponse: _onTap,
      );
    }
    _initialized = true;
  }

  /// 通知点按：payload 为 `calendar-task:<id>`。跳转到对应任务留作
  /// 后续（需要路由中心支持带参打开日历），现在仅打印。
  void _onTap(NotificationResponse response) {
    debugPrint('[calendar-reminder] 通知点按 payload=${response.payload}');
  }

  AndroidNotificationDetails _androidDetails() {
    return const AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: '茶禅日历的任务到点提醒',
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.reminder,
    );
  }

  DarwinNotificationDetails _darwinDetails() {
    return const DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      interruptionLevel: InterruptionLevel.timeSensitive,
    );
  }

  /// 重排一个任务的全部提醒（增改删完成后调用）。
  ///
  /// 已完成 / 未配置提醒 → 只取消。已过去的触发时刻跳过；全部时刻都
  /// 已过去时通知不会出现。exact 精确闹钟权限缺失时自动降级为 inexact。
  Future<void> syncTask(CalendarTask task) async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    await _ensureInit();

    final List<DateTime> times = reminderFireTimes(
      start: task.reminderBase,
      leadMinutes: task.reminderLeadMinutes,
      count: task.reminderCount,
      intervalMinutes: task.reminderIntervalMinutes,
    );
    // 取消按 id 段全清（次数可能缩小，旧的高序号通知也要清掉）。
    await cancelTask(task.id);
    if (task.completed || times.isEmpty) return;

    final bool exact =
        await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.canScheduleExactNotifications() ??
        false;

    final String when = task.allDay
        ? '${task.start.month}/${task.start.day} 全天'
        : '${task.start.month}/${task.start.day} '
              '${task.start.hour.toString().padLeft(2, '0')}:'
              '${task.start.minute.toString().padLeft(2, '0')}';
    final details = NotificationDetails(
      android: _androidDetails(),
      iOS: _darwinDetails(),
    );
    final DateTime now = DateTime.now();

    for (var i = 0; i < times.length; i++) {
      final DateTime at = times[i];
      if (!at.isAfter(now)) continue;
      try {
        await _plugin.zonedSchedule(
          id: reminderNotificationId(task.id, i),
          title: '任务提醒 · $when',
          body: task.title,
          payload: 'calendar-task:${task.id}',
          notificationDetails: details,
          scheduledDate: tz.TZDateTime.from(at, tz.UTC),
          androidScheduleMode: exact
              ? AndroidScheduleMode.exactAllowWhileIdle
              : AndroidScheduleMode.inexactAllowWhileIdle,
        );
      } catch (error) {
        // 单条失败不影响其余：exact 权限运行中被收回等场景。
        debugPrint('[calendar-reminder] 调度失败 id=${task.id} #$i: $error');
      }
    }
  }

  /// 取消某任务已注册的全部提醒通知。
  Future<void> cancelTask(int taskId) async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    for (var i = 0; i < kReminderMaxCount; i++) {
      await _plugin.cancel(id: reminderNotificationId(taskId, i));
    }
  }
}
