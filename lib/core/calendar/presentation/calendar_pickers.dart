import 'package:flutter/material.dart';

import '../../ui/global/ios/main.dart';
import '../domain/calendar_date_utils.dart';
import 'calendar_controls.dart';
import 'calendar_grid.dart';
import 'calendar_palette.dart';

const _kMonthNames = [
  '一月',
  '二月',
  '三月',
  '四月',
  '五月',
  '六月',
  '七月',
  '八月',
  '九月',
  '十月',
  '十一月',
  '十二月',
];

/// 日期选择抽屉（iOS 抽屉：左 ✕ 取消、右 ✓ 确认，底部不再有确认按钮）。
Future<DateTime?> showCalendarDatePicker(
  BuildContext context, {
  required CalendarPalette palette,
  required DateTime initialDate,
}) {
  var selected = calendarDateOnly(initialDate);
  var visibleMonth = DateTime(selected.year, selected.month, 1);

  return showIosSheet<DateTime>(
    context: context,
    builder: (sheetContext) {
      return StatefulBuilder(
        builder: (context, setSheetState) {
          return IosSheet(
            title: '选择日期',
            fillHeight: false,
            confirmTooltip: '选择',
            onConfirm: () => Navigator.of(sheetContext).pop(selected),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: IosSettingsCard(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
                children: [
                  Row(
                    children: [
                      CalendarIconButton(
                        icon: Icons.chevron_left,
                        palette: palette,
                        size: 36,
                        iconSize: 20,
                        onTap: () {
                          setSheetState(() {
                            visibleMonth = DateTime(
                              visibleMonth.year,
                              visibleMonth.month - 1,
                              1,
                            );
                          });
                        },
                      ),
                      Expanded(
                        child: Center(
                          child: Text(
                            '${visibleMonth.year}年 ${_kMonthNames[visibleMonth.month - 1]}',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                      ),
                      CalendarIconButton(
                        icon: Icons.chevron_right,
                        palette: palette,
                        size: 36,
                        iconSize: 20,
                        onTap: () {
                          setSheetState(() {
                            visibleMonth = DateTime(
                              visibleMonth.year,
                              visibleMonth.month + 1,
                              1,
                            );
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  CalendarMonthGrid(
                    month: visibleMonth,
                    selectedDate: selected,
                    markedDates: const {},
                    mondayFirst: true,
                    palette: palette,
                    showHolidays: false,
                    onSelected: (date) {
                      setSheetState(() {
                        selected = calendarDateOnly(date);
                        visibleMonth = DateTime(date.year, date.month, 1);
                      });
                    },
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

/// 通用选项选择抽屉（第 6 轮反馈「弹窗面板复用全局组件」）：整张面板由
/// 全局件装配（IosSheet 抽屉 + IosSettingsCard 分组卡 + IosSettingsRow 行），
/// 点中一行即带回该值收场，✓ 只作确认/关闭用。
///
/// 返回单字段 record：点中行 → `(value,)`；关闭/取消 → null。这样 T 本身
/// 允许为 null（提前量的「不提醒」）也不会与「没选」混淆。
///
/// [options] 值允许为 null（如提前量的「不提醒」），故用记录元组而非 Map。
Future<(T,)?> showCalendarOptionPicker<T>(
  BuildContext context, {
  required String title,
  required List<(T, String)> options,
  required T selected,
  String confirmTooltip = '完成',
}) {
  T picked = selected;
  return showIosSheet<(T,)>(
    context: context,
    builder: (sheetContext) => IosSheet(
      title: title,
      fillHeight: false,
      confirmTooltip: confirmTooltip,
      onConfirm: () => Navigator.of(sheetContext).pop((picked,)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: IosSettingsCard(
          children: [
            for (final (T value, String label) in options)
              IosSettingsRow(
                label: label,
                onTap: () => Navigator.of(sheetContext).pop((value,)),
                trailing: value == selected
                        // 选中行右侧 ✓（全局件只提供行壳，选中态由调用方画）。
                        ? const Icon(
                            Icons.check_rounded,
                            size: 20,
                          )
                        : null,
              ),
          ],
        ),
      ),
    ),
  );
}

/// 提醒间隔展示文案：60 以下「N 分钟」，整小时「N 小时」，混合「X 小时 Y 分钟」。
String calendarReminderIntervalLabel(int minutes) {
  if (minutes < 60) return '$minutes 分钟';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (rest == 0) return '$hours 小时';
  return '$hours 小时 $rest 分钟';
}

/// 时长选择抽屉（第 6 轮反馈「提醒间隔用时间 picker，不要 tab 选择」）：
/// 与 [showCalendarTimePicker] 同款滚轮（时 + 分），确认带回总分钟数。
Future<int?> showCalendarDurationPicker(
  BuildContext context, {
  required int initialMinutes,
}) {
  return showIosSheet<int>(
    context: context,
    builder: (sheetContext) => _DurationPickerForm(
      sheetContext: sheetContext,
      initialMinutes: initialMinutes,
    ),
  );
}

/// 时长选择器主体。滚轮 controller 的生命周期绑在 State 上，理由同
/// [_TimePickerForm]：抽屉退场动画期间滚轮仍会重建。
class _DurationPickerForm extends StatefulWidget {
  const _DurationPickerForm({
    required this.sheetContext,
    required this.initialMinutes,
  });

  final BuildContext sheetContext;
  final int initialMinutes;

  @override
  State<_DurationPickerForm> createState() => _DurationPickerFormState();
}

class _DurationPickerFormState extends State<_DurationPickerForm> {
  late final FixedExtentScrollController _hourController;
  late final FixedExtentScrollController _minuteController;
  late int _hour;
  late int _minute;

  @override
  void initState() {
    super.initState();
    _hour = widget.initialMinutes ~/ 60;
    _minute = widget.initialMinutes % 60;
    _hourController = FixedExtentScrollController(initialItem: _hour);
    _minuteController = FixedExtentScrollController(initialItem: _minute);
  }

  @override
  void dispose() {
    _hourController.dispose();
    _minuteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CalendarPalette.of(context);
    return IosSheet(
      title: '选择间隔',
      fillHeight: false,
      confirmTooltip: '选择',
      onConfirm: () => Navigator.of(
        widget.sheetContext,
      ).pop(_hour * 60 + _minute),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: IosSettingsCard(
          padding: const EdgeInsets.symmetric(vertical: 6),
          children: [
            SizedBox(
              height: 180,
              child: Row(
                children: [
                  Expanded(
                    child: _WheelColumn(
                      controller: _hourController,
                      count: 24,
                      selected: _hour,
                      palette: palette,
                      suffix: '小时',
                      onSelected: (value) => setState(() => _hour = value),
                    ),
                  ),
                  Expanded(
                    child: _WheelColumn(
                      controller: _minuteController,
                      count: 60,
                      selected: _minute,
                      palette: palette,
                      suffix: '分钟',
                      onSelected: (value) => setState(() => _minute = value),
                    ),
                  ),
                ],
              ),
            ),
            // 换算说明行：滚轮只有时/分两列原始数字，这里把合成的总间隔
            // 读出来（也是测试拨轮落点的自校验锚点）。
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '提醒间隔 ${calendarReminderIntervalLabel(_hour * 60 + _minute)}',
                key: const ValueKey('calendar.intervalCaption'),
                style: TextStyle(
                  fontSize: 13,
                  color: palette.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 时间选择抽屉（iOS 抽屉：左 ✕ 取消、右 ✓ 确认，底部不再有确认按钮）。
Future<TimeOfDay?> showCalendarTimePicker(
  BuildContext context, {
  required CalendarPalette palette,
  required TimeOfDay initialTime,
}) {
  return showIosSheet<TimeOfDay>(
    context: context,
    builder: (sheetContext) => _TimePickerForm(
      sheetContext: sheetContext,
      palette: palette,
      initialTime: initialTime,
    ),
  );
}

/// 时间选择器主体。滚轮 controller 的生命周期绑在 State 上——抽屉退场动画
/// 期间 ListWheelScrollView 仍会重建，controller 提前释放会触发断言。
class _TimePickerForm extends StatefulWidget {
  const _TimePickerForm({
    required this.sheetContext,
    required this.palette,
    required this.initialTime,
  });

  final BuildContext sheetContext;
  final CalendarPalette palette;
  final TimeOfDay initialTime;

  @override
  State<_TimePickerForm> createState() => _TimePickerFormState();
}

class _TimePickerFormState extends State<_TimePickerForm> {
  late final FixedExtentScrollController _hourController;
  late final FixedExtentScrollController _minuteController;
  late int _hour;
  late int _minute;

  @override
  void initState() {
    super.initState();
    _hour = widget.initialTime.hour;
    _minute = widget.initialTime.minute;
    _hourController = FixedExtentScrollController(initialItem: _hour);
    _minuteController = FixedExtentScrollController(initialItem: _minute);
  }

  @override
  void dispose() {
    _hourController.dispose();
    _minuteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    return IosSheet(
      title: '选择时间',
      fillHeight: false,
      confirmTooltip: '选择',
      onConfirm: () => Navigator.of(
        widget.sheetContext,
      ).pop(TimeOfDay(hour: _hour, minute: _minute)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: IosSettingsCard(
          padding: const EdgeInsets.symmetric(vertical: 6),
          children: [
            SizedBox(
              height: 180,
              child: Row(
                children: [
                  Expanded(
                    child: _WheelColumn(
                      controller: _hourController,
                      count: 24,
                      selected: _hour,
                      palette: palette,
                      onSelected: (value) => setState(() => _hour = value),
                    ),
                  ),
                  Text(
                    ':',
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  Expanded(
                    child: _WheelColumn(
                      controller: _minuteController,
                      count: 60,
                      selected: _minute,
                      palette: palette,
                      onSelected: (value) => setState(() => _minute = value),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WheelColumn extends StatelessWidget {
  const _WheelColumn({
    required this.controller,
    required this.count,
    required this.selected,
    required this.palette,
    required this.onSelected,
    this.suffix,
  });

  final FixedExtentScrollController controller;
  final int count;
  final int selected;
  final CalendarPalette palette;
  final ValueChanged<int> onSelected;

  /// 数字后缀（如「小时」「分钟」）；时间选择器不带后缀（时:分两列）。
  final String? suffix;

  @override
  Widget build(BuildContext context) {
    return ListWheelScrollView.useDelegate(
      controller: controller,
      itemExtent: 40,
      diameterRatio: 1.4,
      physics: const FixedExtentScrollPhysics(),
      onSelectedItemChanged: onSelected,
      childDelegate: ListWheelChildBuilderDelegate(
        childCount: count,
        builder: (context, index) {
          final active = index == selected;
          return Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: active ? palette.accentSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text.rich(
                TextSpan(
                  text: index.toString().padLeft(2, '0'),
                  children: [
                    if (suffix != null)
                      TextSpan(
                        text: ' $suffix',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: active
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: active
                              ? palette.accent
                              : palette.textSecondary,
                        ),
                      ),
                  ],
                ),
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: active ? palette.accent : palette.textSecondary,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
