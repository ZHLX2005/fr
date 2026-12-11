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
  });

  final FixedExtentScrollController controller;
  final int count;
  final int selected;
  final CalendarPalette palette;
  final ValueChanged<int> onSelected;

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
              child: Text(
                index.toString().padLeft(2, '0'),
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
