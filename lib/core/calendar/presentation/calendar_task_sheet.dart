import 'package:flutter/material.dart';

import '../../ui/global/sheet/main.dart';
import '../domain/calendar_date_utils.dart';
import '../domain/calendar_task.dart';
import 'calendar_controls.dart';
import 'calendar_palette.dart';
import 'calendar_pickers.dart';

/// 添加任务底部表单。返回 null 表示取消。
Future<CalendarTaskDraft?> showCalendarTaskSheet(
  BuildContext context, {
  required CalendarPalette palette,
  required DateTime initialDate,
  TimeOfDay? initialTime,
}) {
  return showBaseSheet<CalendarTaskDraft>(
    context: context,
    barrierAlpha: 0.18,
    builder: (_) => _CalendarTaskSheet(
      palette: palette,
      initialDate: initialDate,
      initialTime: initialTime,
    ),
  );
}

/// 表单本体做成 StatefulWidget：控制器随子树一起 dispose。
///
/// 旧实现把 TextEditingController 建在函数里、`await showBaseSheet` 返回后
/// 立即 dispose；而弹层的退场动画还没播完，TextField 仍在重建，debug 下会
/// 触发「A TextEditingController was used after being disposed」——表现就是
/// 提交后表单闪一下/报错。交给 State.dispose 在元素真正卸载时释放。
class _CalendarTaskSheet extends StatefulWidget {
  const _CalendarTaskSheet({
    required this.palette,
    required this.initialDate,
    this.initialTime,
  });

  final CalendarPalette palette;
  final DateTime initialDate;
  final TimeOfDay? initialTime;

  @override
  State<_CalendarTaskSheet> createState() => _CalendarTaskSheetState();
}

class _CalendarTaskSheetState extends State<_CalendarTaskSheet> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _notes = TextEditingController();

  late DateTime _date = calendarDateOnly(widget.initialDate);
  late TimeOfDay _time = widget.initialTime ?? TimeOfDay.now();
  bool _allDay = false;

  @override
  void initState() {
    super.initState();
    _title.addListener(_onTitleChanged);
  }

  void _onTitleChanged() => setState(() {});

  @override
  void dispose() {
    _title.removeListener(_onTitleChanged);
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _submit(BuildContext sheetContext) {
    final start = _allDay
        ? calendarDayStart(_date)
        : DateTime(
            _date.year,
            _date.month,
            _date.day,
            _time.hour,
            _time.minute,
          );
    Navigator.of(sheetContext).pop(
      CalendarTaskDraft(
        title: _title.text.trim(),
        notes: _notes.text,
        start: start,
        end: _allDay
            ? start.add(const Duration(days: 1))
            : start.add(const Duration(hours: 1)),
        allDay: _allDay,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final canSave = _title.text.trim().isNotEmpty;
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
                controller: _title,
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
                    style: TextStyle(fontSize: 14, color: palette.textPrimary),
                  ),
                  const Spacer(),
                  CalendarSwitch(
                    value: _allDay,
                    palette: palette,
                    onChanged: (value) => setState(() => _allDay = value),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _notes,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: '备注（可选）',
                  hintStyle: TextStyle(
                    color: palette.textSecondary,
                    fontSize: 14,
                  ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                ),
                style: TextStyle(fontSize: 14, color: palette.textPrimary),
                cursorColor: palette.accent,
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: CalendarActionButton(
                  label: '添加任务',
                  palette: palette,
                  onTap: canSave ? () => _submit(context) : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
