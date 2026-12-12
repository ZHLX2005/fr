import 'package:flutter/material.dart';

import '../../ui/global/ios/main.dart';
import '../domain/calendar_date_utils.dart';
import '../domain/calendar_task.dart';
import 'calendar_palette.dart';
import 'calendar_pickers.dart';

/// 新建 / 编辑日程抽屉（iOS 抽屉）：头部左 ✕ 关闭、右 ✓ 保存，正文都是设置卡，
/// 保存按钮不再放在抽屉最下面。
Future<CalendarTaskDraft?> showCalendarTaskSheet(
  BuildContext context, {
  required DateTime initialDate,
  TimeOfDay? initialTime,
  CalendarTask? initialTask,
}) {
  return showIosSheet<CalendarTaskDraft>(
    context: context,
    builder: (sheetContext) {
      return _TaskSheetForm(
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
    required this.sheetContext,
    required this.initialDate,
    this.initialTime,
    this.initialTask,
  });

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

  /// 「更多设置」是否展开：编辑已有备注 / 全天任务时默认展开，新建时收起。
  late bool _moreExpanded;

  bool get _editing => widget.initialTask != null;

  @override
  void initState() {
    super.initState();
    final source = widget.initialTask;
    _titleController = TextEditingController(text: source?.title);
    _notesController = TextEditingController(text: source?.notes);
    _allDay = source?.allDay ?? false;
    _date = calendarDateOnly(source?.start ?? widget.initialDate);
    _time =
        widget.initialTime ??
        (source == null || source.allDay
            ? TimeOfDay.now()
            : TimeOfDay.fromDateTime(source.start));
    _moreExpanded = _allDay || (source?.notes?.isNotEmpty ?? false);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  /// 保存用的开始时刻：全天任务落到当天 0 点。
  DateTime get _startDateTime => _allDay
      ? calendarDayStart(_date)
      : DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);

  /// 保存用的结束时刻：编辑保持原时长、新建默认 1 小时、全天为次日 0 点。
  DateTime get _endDateTime {
    final start = _startDateTime;
    if (_allDay) return start.add(const Duration(days: 1));
    final source = widget.initialTask;
    if (source != null && source.end != null) {
      return _shiftEndPreserveDuration(source, start);
    }
    return start.add(const Duration(hours: 1));
  }

  /// 结束列的展示日期：全天任务按「含当天」展示（模型里的结束是次日 0 点）。
  DateTime get _endDisplayDate =>
      _allDay ? _endDateTime.subtract(const Duration(days: 1)) : _endDateTime;

  @override
  Widget build(BuildContext context) {
    final palette = CalendarPalette.of(context);
    final canSave = _titleController.text.trim().isNotEmpty;

    return IosSheet(
      title: _editing ? '编辑' : '新建',
      onClose: () => Navigator.of(widget.sheetContext).pop(),
      onConfirm: canSave ? _save : null,
      // 通栏贴边 + 高度 0.94 屏高 + 键盘几何解耦：键盘弹起时抽屉顶边与头部
      // 不动，键盘直接盖住下半部分（此前是「整层上抬 + 高度压缩」叠加）。
      edgeToEdge: true,
      heightFactor: 0.94,
      child: _KeyboardRevealViewport(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              IosSettingsCard(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                children: [_buildTitleField(palette)],
              ),
              const SizedBox(height: 12),
              IosSettingsCard(
                children: [
                  _buildTimeRangeRow(palette),
                  IosDisclosureRow(
                    label: '更多设置',
                    expanded: _moreExpanded,
                    onTap: () => setState(() => _moreExpanded = !_moreExpanded),
                  ),
                  if (_moreExpanded) ...[
                    IosSettingsRow(
                      icon: Icons.wb_sunny_outlined,
                      label: '全天任务',
                      trailing: IosSwitch(
                        value: _allDay,
                        onChanged: (value) => setState(() => _allDay = value),
                      ),
                    ),
                    _buildNotesField(palette),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTitleField(CalendarPalette palette) {
    return TextField(
      controller: _titleController,
      autofocus: true,
      onChanged: (_) => setState(() {}),
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        hintText: '输入日程内容，如明天十点开会',
        hintStyle: TextStyle(
          color: palette.textSecondary,
          fontWeight: FontWeight.w400,
        ),
        border: InputBorder.none,
        isDense: true,
        contentPadding: EdgeInsets.zero,
        counterText: '',
      ),
      style: TextStyle(
        fontSize: 17,
        height: 1.35,
        fontWeight: FontWeight.w500,
        color: palette.textPrimary,
      ),
      cursorColor: palette.accent,
    );
  }

  /// 开始 / › / 结束。「开始」的时刻与日期可点（时刻 → 时间选择器，日期 →
  /// 日期选择器）；「结束」沿用现有实现由开始时刻推导（编辑保持原时长），
  /// 只展示不可点。
  Widget _buildTimeRangeRow(CalendarPalette palette) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _DateTimeColumn(
              key: const ValueKey('calendar.taskSheet.start'),
              label: '开始',
              palette: palette,
              timeText: _allDay ? '全天' : _formatTime(_startDateTime),
              dateText: _formatDate(_startDateTime),
              onTapTime: _allDay ? null : _pickTime,
              onTapDate: _pickDate,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 28),
            child: Icon(
              Icons.chevron_right,
              size: 20,
              color: palette.textSecondary,
            ),
          ),
          Expanded(
            child: _DateTimeColumn(
              key: const ValueKey('calendar.taskSheet.end'),
              label: '结束',
              palette: palette,
              timeText: _allDay ? '全天' : _formatTime(_endDateTime),
              dateText: _formatDate(_endDisplayDate),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNotesField(CalendarPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: TextField(
        controller: _notesController,
        minLines: 1,
        maxLines: 3,
        decoration: InputDecoration(
          hintText: '备注（可选）',
          hintStyle: TextStyle(color: palette.textSecondary, fontSize: 14),
          border: InputBorder.none,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
        ),
        style: TextStyle(fontSize: 14, color: palette.textPrimary),
        cursorColor: palette.accent,
      ),
    );
  }

  Future<void> _pickDate() async {
    final picked = await showCalendarDatePicker(
      context,
      palette: CalendarPalette.of(context),
      initialDate: _date,
    );
    if (picked != null && mounted) {
      setState(() => _date = calendarDateOnly(picked));
    }
  }

  Future<void> _pickTime() async {
    final picked = await showCalendarTimePicker(
      context,
      palette: CalendarPalette.of(context),
      initialTime: _time,
    );
    if (picked != null && mounted) {
      setState(() => _time = picked);
    }
  }

  void _save() {
    final source = widget.initialTask;
    Navigator.of(widget.sheetContext).pop(
      CalendarTaskDraft(
        title: _titleController.text.trim(),
        notes: _notesController.text,
        start: _startDateTime,
        end: _endDateTime,
        allDay: _allDay,
        priority: source?.priority ?? 0,
        colorValue: source?.colorValue,
      ),
    );
  }
}

/// 键盘期间的「滚动到可见」视口：只把正文滚动区的下边界抬到键盘上沿，
/// 不改抽屉自身的高度与位置。
///
/// 抽屉几何已与键盘解耦（`IosSheet.edgeToEdge`），所以正文的滚动视口仍然
/// 延伸到键盘背后——输入框落在视口内时 EditableText 的 showCaretOnScreen
/// 不会滚动它。这里补一层 padding 收缩视口，焦点进入备注框时就能自然滚到
/// 键盘上方。只有本件订阅 viewInsets，设置卡作为已构建的 child 不会重建。
class _KeyboardRevealViewport extends StatelessWidget {
  const _KeyboardRevealViewport({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: child,
    );
  }
}

class _DateTimeColumn extends StatelessWidget {
  const _DateTimeColumn({
    super.key,
    required this.label,
    required this.palette,
    required this.timeText,
    required this.dateText,
    this.onTapTime,
    this.onTapDate,
  });

  final String label;
  final CalendarPalette palette;
  final String timeText;
  final String dateText;
  final VoidCallback? onTapTime;
  final VoidCallback? onTapDate;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 13, color: palette.textSecondary),
          ),
          const SizedBox(height: 4),
          _TapValue(
            text: timeText,
            onTap: onTapTime,
            style: TextStyle(
              fontSize: 28,
              height: 1.15,
              fontWeight: FontWeight.w400,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          _TapValue(
            text: dateText,
            onTap: onTapDate,
            style: TextStyle(fontSize: 15, color: palette.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// 展示值：可点时才有按压反馈（不可点的「结束」列点下去没有回弹，避免误以为能改）。
class _TapValue extends StatelessWidget {
  const _TapValue({required this.text, required this.style, this.onTap});

  final String text;
  final TextStyle style;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(text, style: style),
    );
    if (onTap == null) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: content,
    );
  }
}

String _formatTime(DateTime value) =>
    '${value.hour.toString().padLeft(2, '0')}:'
    '${value.minute.toString().padLeft(2, '0')}';

String _formatDate(DateTime value) => '${value.month}月${value.day}日';

/// 编辑改开始时刻时保持原时长：end = 新 start + 原(end - start)。
/// 结束时间为空的单点任务沿用「+1 小时」。
DateTime _shiftEndPreserveDuration(CalendarTask task, DateTime newStart) {
  final oldEnd = task.end;
  if (oldEnd == null) return newStart.add(const Duration(hours: 1));
  return newStart.add(oldEnd.difference(task.start));
}
