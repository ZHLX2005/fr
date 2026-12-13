import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../native/home_widget/calendar_widget_background.dart';
import '../../ui/global/ios/main.dart';

/// 小组件背景设置抽屉（第 7 轮反馈「小组件需要自己定义背景 + 支持自定义
/// 背景」）。
///
/// 面板由全局件装配：IosSheet 抽屉 + IosSettingsCard 分组卡 +
/// IosSettingsRow 行；点中一行即生效并收场，✓ 只作关闭。
///
/// 返回生效后的模式；未做任何选择（✕ / 遮罩关闭）返回 null。
Future<CalendarWidgetBgMode?> showCalendarWidgetBackgroundSheet(
  BuildContext context, {
  required CalendarWidgetBgMode mode,
}) {
  return showIosSheet<CalendarWidgetBgMode>(
    context: context,
    builder: (sheetContext) => _WidgetBackgroundSheet(initialMode: mode),
  );
}

class _WidgetBackgroundSheet extends StatefulWidget {
  const _WidgetBackgroundSheet({required this.initialMode});

  final CalendarWidgetBgMode initialMode;

  @override
  State<_WidgetBackgroundSheet> createState() => _WidgetBackgroundSheetState();
}

class _WidgetBackgroundSheetState extends State<_WidgetBackgroundSheet> {
  late CalendarWidgetBgMode _mode = widget.initialMode;
  bool _picking = false;

  Future<void> _pickImage() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2000,
        maxHeight: 2000,
        imageQuality: 90,
      );
      if (picked == null) {
        if (mounted) setState(() => _picking = false);
        return;
      }
      final ok = await CalendarWidgetBackground.setImage(picked.path);
      if (!mounted) return;
      if (!ok) {
        setState(() => _picking = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('图片保存失败，请重试')),
        );
        return;
      }
      _mode = CalendarWidgetBgMode.image;
      Navigator.of(context).pop(CalendarWidgetBgMode.image);
    } catch (error) {
      debugPrint('[CalendarWidgetBackground] pick image failed: $error');
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _applyTheme() async {
    await CalendarWidgetBackground.useTheme();
    if (!mounted) return;
    _mode = CalendarWidgetBgMode.theme;
    Navigator.of(context).pop(CalendarWidgetBgMode.theme);
  }

  @override
  Widget build(BuildContext context) {
    return IosSheet(
      title: '小组件背景',
      fillHeight: false,
      confirmTooltip: '完成',
      onConfirm: () => Navigator.of(context).pop(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: IosSettingsCard(
          children: [
            IosSettingsRow(
              icon: Icons.palette_outlined,
              label: '跟随主题',
              onTap: _applyTheme,
              trailing: _mode == CalendarWidgetBgMode.theme
                  ? const Icon(Icons.check_rounded, size: 20)
                  : null,
            ),
            IosSettingsRow(
              icon: Icons.wallpaper_outlined,
              label: _picking ? '正在读取图片…' : '自选图片',
              onTap: _picking ? null : _pickImage,
              trailing: _mode == CalendarWidgetBgMode.image && !_picking
                  ? const Icon(Icons.check_rounded, size: 20)
                  : null,
            ),
            if (_mode == CalendarWidgetBgMode.image)
              IosSettingsRow(
                icon: Icons.hide_image_outlined,
                label: '移除自定义图片',
                onTap: _applyTheme,
              ),
          ],
        ),
      ),
    );
  }
}