import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:path_provider/path_provider.dart';

/// 日历族桌面小组件的背景模式。
enum CalendarWidgetBgMode {
  /// 跟随主题：用自有暖米底板（c_surface，随系统深浅色）。
  theme,

  /// 用户自选图片：图片铺满 + 主题色薄纱保证文字对比度。
  image,
}

/// 小组件背景的当前取值（只读快照）。
@immutable
class CalendarWidgetBgState {
  const CalendarWidgetBgState({
    this.mode = CalendarWidgetBgMode.theme,
    this.imagePath,
  });

  final CalendarWidgetBgMode mode;

  /// 图片模式下的本地文件绝对路径（非图片模式为 null）。
  final String? imagePath;

  bool get isImage => mode == CalendarWidgetBgMode.image;

  /// 设置行右侧的模式文案。
  String get label => isImage ? '自定义图片' : '跟随主题';

  CalendarWidgetBgState withMode(CalendarWidgetBgMode next) {
    return CalendarWidgetBgState(
      mode: next,
      imagePath: next == CalendarWidgetBgMode.image ? imagePath : null,
    );
  }
}

/// 日历族桌面小组件（今日日程 + 单任务）的背景设置。
///
/// 数据落 home_widget 的全局 KV（与小组件数据同一份 SharedPreferences）：
/// - `calendar_widget_bg_mode`：`theme` / `image`
/// - `calendar_widget_bg_image`：图片模式下的内部存储绝对路径
///
/// Kotlin 端（[WidgetBackground]）读这两个键渲染；图片由本服务拷进应用
/// 私有目录，AppWidgetProvider 与应用同进程，可直接按路径解码。
class CalendarWidgetBackground {
  CalendarWidgetBackground._();

  /// 两个日历族 Provider 的全限定类名（home_widget 要求全限定名）。
  static const String calendarProvider =
      'io.github.xiaodouzi.fr.native.widget.CalendarWidgetProvider';
  static const String taskProvider =
      'io.github.xiaodouzi.fr.native.widget.CalendarTaskWidgetProvider';

  static const String keyMode = 'calendar_widget_bg_mode';
  static const String keyImage = 'calendar_widget_bg_image';

  static const String _modeTheme = 'theme';
  static const String _modeImage = 'image';

  /// 私有目录下的图片文件名（无扩展名：解码按文件内容嗅探）。
  static const String _imageFileName = 'calendar_widget_bg';

  /// 测试注入的存储目录；null 时用应用私有 support 目录。
  @visibleForTesting
  static Directory? debugStorageDir;

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 读取当前背景设置。非 Android / 读失败一律回落到跟随主题。
  static Future<CalendarWidgetBgState> load() async {
    if (!_supported) return const CalendarWidgetBgState();
    try {
      final mode = await HomeWidget.getWidgetData<String>(keyMode)
          .timeout(const Duration(seconds: 3));
      final path = await HomeWidget.getWidgetData<String>(keyImage)
          .timeout(const Duration(seconds: 3));
      return stateFromPrefs(mode: mode, imagePath: path);
    } catch (error, stack) {
      debugPrint('[CalendarWidgetBackground] load failed: $error\n$stack');
      return const CalendarWidgetBgState();
    }
  }

  /// 把 KV 里的原始值还原成状态（坏数据/旧版本一律按跟随主题处理）。
  @visibleForTesting
  static CalendarWidgetBgState stateFromPrefs({String? mode, String? imagePath}) {
    if (mode != _modeImage) return const CalendarWidgetBgState();
    if (imagePath == null || imagePath.isEmpty) {
      return const CalendarWidgetBgState();
    }
    return CalendarWidgetBgState(
      mode: CalendarWidgetBgMode.image,
      imagePath: imagePath,
    );
  }

  /// 恢复跟随主题（同时清掉图片文件）。
  static Future<void> useTheme() async {
    if (!_supported) return;
    await _deleteStoredImage();
    try {
      await _save(mode: CalendarWidgetBgMode.theme);
    } catch (error, stack) {
      debugPrint('[CalendarWidgetBackground] useTheme failed: $error\n$stack');
    }
  }

  /// 把相册选中的图片拷进私有目录并切到图片模式。
  ///
  /// 返回是否成功；[sourcePath] 是 image_picker 给出的临时路径——系统
  /// 会清理该文件，所以必须拷贝一份。
  static Future<bool> setImage(String sourcePath) async {
    if (!_supported) return false;
    try {
      final dir = await _imageDir();
      final target = File('${dir.path}${Platform.pathSeparator}$_imageFileName');
      await _deleteStoredImage();
      await File(sourcePath).copy(target.path);
      await _save(mode: CalendarWidgetBgMode.image, imagePath: target.path);
      return true;
    } catch (error, stack) {
      debugPrint('[CalendarWidgetBackground] setImage failed: $error\n$stack');
      return false;
    }
  }

  /// 只写 KV 并刷新小组件（测试可直接调用）。
  @visibleForTesting
  static Future<void> saveForTest({
    required CalendarWidgetBgMode mode,
    String? imagePath,
  }) {
    return _save(mode: mode, imagePath: imagePath);
  }

  static Future<void> _save({
    required CalendarWidgetBgMode mode,
    String? imagePath,
  }) async {
    final isImage = mode == CalendarWidgetBgMode.image && imagePath != null;
    await HomeWidget.saveWidgetData<String>(
      keyMode,
      isImage ? _modeImage : _modeTheme,
    );
    await HomeWidget.saveWidgetData<String>(keyImage, isImage ? imagePath : '');
    await refresh();
  }

  /// 让两个日历族小组件按新背景重渲染。
  static Future<void> refresh() async {
    try {
      await HomeWidget.updateWidget(qualifiedAndroidName: calendarProvider);
      await HomeWidget.updateWidget(qualifiedAndroidName: taskProvider);
    } catch (error, stack) {
      debugPrint('[CalendarWidgetBackground] refresh failed: $error\n$stack');
    }
  }

  static Future<Directory> _imageDir() async {
    final override = debugStorageDir;
    if (override != null) {
      if (!override.existsSync()) override.createSync(recursive: true);
      return override;
    }
    return getApplicationSupportDirectory();
  }

  static Future<void> _deleteStoredImage() async {
    try {
      final file = File(
        '${(await _imageDir()).path}${Platform.pathSeparator}$_imageFileName',
      );
      if (file.existsSync()) file.deleteSync();
    } catch (error) {
      debugPrint('[CalendarWidgetBackground] delete image failed: $error');
    }
  }
}