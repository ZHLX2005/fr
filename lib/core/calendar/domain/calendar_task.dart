import 'package:flutter/foundation.dart';

/// 日历任务领域模型。
///
/// 数据层与 UI 层共用；不依赖 sqflite，也不持有数据库句柄。
@immutable
class CalendarTask {
  const CalendarTask({
    required this.id,
    required this.title,
    required this.start,
    required this.createdAt,
    required this.updatedAt,
    this.notes,
    this.end,
    this.allDay = false,
    this.completedAt,
    this.priority = 0,
    this.colorValue,
    this.reminderLeadMinutes,
    this.reminderCount = 1,
    this.reminderIntervalMinutes = 10,
    this.repeatsAnnually = false,
  });

  final int id;
  final String title;
  final String? notes;

  /// 本地时间；全天任务为当天 00:00。
  final DateTime start;

  /// 结束时间。全天任务通常为次日 00:00；单点任务可为空。
  final DateTime? end;

  final bool allDay;

  /// 非空即已完成。
  final DateTime? completedAt;

  /// 0 = 普通；数值越大优先级越高。
  final int priority;

  /// ARGB 颜色值；null 时 UI 用主题强调色。
  final int? colorValue;

  /// 任务提醒：提前多少分钟提醒。null = 不提醒，0 = 准时。
  ///
  /// 全天任务的基准时刻见 [reminderBase]。
  final int? reminderLeadMinutes;

  /// 提醒次数：从首次时刻起，每隔 [reminderIntervalMinutes] 再提醒一次，
  /// 共 [reminderCount] 次（对齐系统时钟「稍后提醒」的次数口径）。
  final int reminderCount;

  /// 多次提醒的间隔（分钟）。
  final int reminderIntervalMinutes;

  /// 每年重复：提醒时间不带年，作为每年的重要日（生日 / 纪念日）提醒。
  ///
  /// 任务本身仍落在一个具体日期上（「今年的这一天」）；开启后提醒按
  /// 「每年同月同日」逐年重排（见 CalendarReminderScheduler）。
  final bool repeatsAnnually;

  /// 提醒的基准时刻：非全天任务为开始时刻；全天任务定为当天 09:00
  /// （开始时刻是 0 点，「准时」在午夜响铃没有意义）。
  DateTime get reminderBase =>
      allDay ? DateTime(start.year, start.month, start.day, 9) : start;

  bool get hasReminder => reminderLeadMinutes != null;

  final DateTime createdAt;
  final DateTime updatedAt;

  bool get completed => completedAt != null;

  CalendarTask copyWith({
    int? id,
    String? title,
    String? notes,
    DateTime? start,
    DateTime? end,
    bool? allDay,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    int? priority,
    int? colorValue,
    bool clearColorValue = false,
    int? reminderLeadMinutes,
    bool clearReminderLeadMinutes = false,
    int? reminderCount,
    int? reminderIntervalMinutes,
    bool? repeatsAnnually,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return CalendarTask(
      id: id ?? this.id,
      title: title ?? this.title,
      notes: notes ?? this.notes,
      start: start ?? this.start,
      end: end ?? this.end,
      allDay: allDay ?? this.allDay,
      completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
      priority: priority ?? this.priority,
      colorValue: clearColorValue ? null : (colorValue ?? this.colorValue),
      reminderLeadMinutes: clearReminderLeadMinutes
          ? null
          : (reminderLeadMinutes ?? this.reminderLeadMinutes),
      reminderCount: reminderCount ?? this.reminderCount,
      reminderIntervalMinutes:
          reminderIntervalMinutes ?? this.reminderIntervalMinutes,
      repeatsAnnually: repeatsAnnually ?? this.repeatsAnnually,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory CalendarTask.fromRow(Map<String, Object?> row) {
    final startAt = row['start_at'] as int;
    final endAt = row['end_at'] as int?;
    final completedAt = row['completed_at'] as int?;

    return CalendarTask(
      id: row['id'] as int,
      title: row['title'] as String,
      notes: row['notes'] as String?,
      start: DateTime.fromMillisecondsSinceEpoch(startAt),
      end: endAt == null ? null : DateTime.fromMillisecondsSinceEpoch(endAt),
      allDay: (row['all_day'] as int? ?? 0) != 0,
      completedAt: completedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(completedAt),
      priority: row['priority'] as int? ?? 0,
      colorValue: row['color'] as int?,
      reminderLeadMinutes: row['reminder_lead_minutes'] as int?,
      reminderCount: row['reminder_count'] as int? ?? 1,
      reminderIntervalMinutes: row['reminder_interval_minutes'] as int? ?? 10,
      repeatsAnnually: (row['repeats_annually'] as int? ?? 0) != 0,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
    );
  }

  Map<String, Object?> toRow({bool includeId = true}) {
    return {
      if (includeId) 'id': id,
      'title': title,
      'notes': notes,
      'start_at': start.millisecondsSinceEpoch,
      'end_at': end?.millisecondsSinceEpoch,
      'all_day': allDay ? 1 : 0,
      'completed_at': completedAt?.millisecondsSinceEpoch,
      'priority': priority,
      'color': colorValue,
      'reminder_lead_minutes': reminderLeadMinutes,
      'reminder_count': reminderCount,
      'reminder_interval_minutes': reminderIntervalMinutes,
      'repeats_annually': repeatsAnnually ? 1 : 0,
      'created_at': createdAt.millisecondsSinceEpoch,
      'updated_at': updatedAt.millisecondsSinceEpoch,
    };
  }
}

/// 新建任务时的输入；由 UI 的添加任务表单产出。
@immutable
class CalendarTaskDraft {
  const CalendarTaskDraft({
    required this.title,
    required this.start,
    this.notes,
    this.end,
    this.allDay = false,
    this.priority = 0,
    this.colorValue,
    this.reminderLeadMinutes,
    this.reminderCount = 1,
    this.reminderIntervalMinutes = 10,
    this.repeatsAnnually = false,
  });

  final String title;
  final String? notes;
  final DateTime start;
  final DateTime? end;
  final bool allDay;
  final int priority;
  final int? colorValue;

  /// 提醒配置：null = 不提醒；0 = 准时；正数 = 提前 N 分钟。
  final int? reminderLeadMinutes;
  final int reminderCount;
  final int reminderIntervalMinutes;

  /// 每年重复：提醒时间不带年，作为每年的重要日提醒（同 [CalendarTask.repeatsAnnually]）。
  final bool repeatsAnnually;
}
