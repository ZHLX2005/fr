import 'package:flutter/material.dart';

import '../../ui/global/sheet/main.dart';
import '../domain/calendar_date_utils.dart';
import '../domain/calendar_task.dart';
import 'calendar_controls.dart';
import 'calendar_palette.dart';
import 'calendar_pickers.dart';

Future<CalendarTaskDraft?> showCalendarTaskSheet(
  BuildContext context, {
  required CalendarPalette palette,
  required DateTime initialDate,
  TimeOfDay? initialTime,
  CalendarTask? initialTask,
}) {
  return showBaseSheet<CalendarTaskDraft>(
    context: context,
    barrierAlpha: 0.18,
    builder: (sheetContext) {
      return _TaskSheetForm(
        palette: palette,
        sheetContext: sheetContext,
        initialDate: initialDate,
        initialTime: initialTime,
        initialTask: initialTask,
      );
    },
  );
}

/// 表单主体。TextEditingController 的生命周期绑定在 State 上——
/// 之前放在 `showCalendarTaskSheet` 的 finally 里 dispose，
/// 但 `showBaseSheet` 的 Future 在退出动画结束前就完成，
/// 动画期间 TextField 重建会引用已 dispose 的 controller（debug 断言崩溃）。
class _TaskSheetForm extends StatefulWidget {
  const _TaskSheetForm({
    required this.palette,
    required this.sheetContext,
    required this.initialDate,
    this.initialTime,
    this.initialTask,
  });

  final CalendarPalette palette;
  final BuildContext sheetContext;
  final DateTime initialDate;
  final TimeOfDay? initialTime;
  final CalendarTask? initialTask;

  @override
  State<_TaskSheetForm> createState() => _TaskSheetFormState();
}

class _TaskSheetFormState extends State<_TaskSheetForm> {
  late final TextEditingController _titleController;
  late final TextEditingController _notesController;
  late bool _allDay;
  late DateTime _date;
  late TimeOfDay _time;

  bool get _editing => widget.initialTask != null;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.initialTask?.title);
    _notesController = TextEditingController(text: widget.initialTask?.notes);
    _allDay = widget.initialTask?.allDay ?? false;
    _date = calendarDateOnly(widget.initialTask?.start ?? widget.initialDate);
    _time =
        widget.initialTime ??
        (widget.initialTask == null || widget.initialTask!.allDay
            ? TimeOfDay.now()
            : TimeOfDay.fromDateTime(widget.initialTask!.start));
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final canSave = _titleController.text.trim().isNotEmpty;

    return BaseSheetScaffold.fullWidth(
      surfaceColor: palette.overlay,
      handleColor: palette.divider,
      radius: 26,
      avoidKeyboard: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 16),
              TextField(
                controller: _titleController,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  hintText: '要做什么？',
                  hintStyle: TextStyle(
                    color: palette.textSecondary,
                    fontWeight: FontWeight.w400,
                  ),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  counterText: '',
                ),
                style: TextStyle(
                  fontSize: 20,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
                cursorColor: palette.accent,
              ),
              Divider(color: palette.divider),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _MetaChip(
                    icon: Icons.calendar_today_outlined,
                    label: '${_date.year}年${_date.month}月${_date.day}日',
                    palette: palette,
                    onTap: () async {
                      final picked = await showCalendarDatePicker(
                        context,
                        palette: palette,
                        initialDate: _date,
                      );
                      if (picked != null) {
                        setState(() => _date = calendarDateOnly(picked));
                      }
                    },
                  ),
                  if (!_allDay)
                    _MetaChip(
                      icon: Icons.schedule,
                      label:
                          '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}',
                      palette: palette,
                      onTap: () async {
                        final picked = await showCalendarTimePicker(
                          context,
                          palette: palette,
                          initialTime: _time,
                        );
                        if (picked != null) {
                          setState(() => _time = picked);
                        }
                      },
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(
                    Icons.wb_sunny_outlined,
                    size: 19,
                    color: palette.textSecondary,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '全天任务',
                    style: TextStyle(
                      fontSize: 14,
                      color: palette.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  CalendarSwitch(
                    value: _allDay,
                    palette: palette,
                    onChanged: (value) {
                      setState(() => _allDay = value);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _notesController,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: '备注（可选）',
                  hintStyle: TextStyle(
                    color: palette.textSecondary,
                    fontSize: 14,
                  ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 10,
                  ),
                ),
                style: TextStyle(
                  fontSize: 14,
                  color: palette.textPrimary,
                ),
                cursorColor: palette.accent,
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: CalendarActionButton(
                  label: _editing ? '保存修改' : '添加任务',
                  palette: palette,
                  onTap: canSave ? () => _save() : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _save() {
    final start = _allDay
        ? calendarDayStart(_date)
        : DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);
    final source = widget.initialTask;
    final end = _allDay
        ? start.add(const Duration(days: 1))
        : (source != null && source.end != null
            ? _shiftEndPreserveDuration(source, start)
            : start.add(const Duration(hours: 1)));
    Navigator.of(widget.sheetContext).pop(
      CalendarTaskDraft(
        title: _titleController.text.trim(),
        notes: _notesController.text,
        start: start,
        end: end,
        allDay: _allDay,
        priority: source?.priority ?? 0,
        colorValue: source?.colorValue,
      ),
    );
  }
}

/// 编辑改开始时刻时保持原时长：end = 新 start + 原(end - start)。
/// 结束时间为空的单点任务沿用「+1 小时」。
DateTime _shiftEndPreserveDuration(CalendarTask task, DateTime newStart) {
  final oldEnd = task.end;
  if (oldEnd == null) return newStart.add(const Duration(hours: 1));
  return newStart.add(oldEnd.difference(task.start));
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.icon,
    required this.label,
    required this.palette,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final CalendarPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: palette.surfaceAlt,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: palette.divider.withValues(alpha: 0.7)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: palette.accent),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(fontSize: 12, color: palette.textPrimary),
            ),
          ],
        ),
      ),
    );
  }
}
