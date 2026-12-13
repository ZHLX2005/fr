import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/native/home_widget/calendar_widget_background.dart';

/// 日历族小组件自定义背景（第 7 轮反馈）的持久化与图片拷贝。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('home_widget');
  late List<MethodCall> calls;

  setUp(() {
    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    CalendarWidgetBackground.debugStorageDir = null;
  });

  group('stateFromPrefs', () {
    test('非图片模式一律回落跟随主题', () {
      expect(
        CalendarWidgetBackground.stateFromPrefs(mode: 'theme', imagePath: '/a'),
        isA<CalendarWidgetBgState>()
            .having((s) => s.mode, 'mode', CalendarWidgetBgMode.theme)
            .having((s) => s.imagePath, 'path', isNull),
      );
      expect(
        CalendarWidgetBackground.stateFromPrefs(mode: null, imagePath: null)
            .mode,
        CalendarWidgetBgMode.theme,
      );
    });

    test('图片路径缺失时回落跟随主题', () {
      expect(
        CalendarWidgetBackground.stateFromPrefs(mode: 'image', imagePath: '')
            .mode,
        CalendarWidgetBgMode.theme,
      );
      expect(
        CalendarWidgetBackground.stateFromPrefs(mode: 'image').mode,
        CalendarWidgetBgMode.theme,
      );
    });

    test('图片模式带路径', () {
      final state = CalendarWidgetBackground.stateFromPrefs(
        mode: 'image',
        imagePath: '/data/app/calendar_widget_bg',
      );
      expect(state.mode, CalendarWidgetBgMode.image);
      expect(state.imagePath, '/data/app/calendar_widget_bg');
      expect(state.label, '自定义图片');
    });
  });

  group('KV 持久化', () {
    test('图片模式写 mode=image、路径并刷新两个 Provider', () async {
      await CalendarWidgetBackground.saveForTest(
        mode: CalendarWidgetBgMode.image,
        imagePath: '/data/app/calendar_widget_bg',
      );

      final saved = <String, Object?>{
        for (final call in calls)
          if (call.method == 'saveWidgetData')
            (call.arguments as Map)['id'] as String:
                (call.arguments as Map)['data'],
      };
      expect(saved[CalendarWidgetBackground.keyMode], 'image');
      expect(
        saved[CalendarWidgetBackground.keyImage],
        '/data/app/calendar_widget_bg',
      );

      final updated = calls
          .where((c) => c.method == 'updateWidget')
          .map((c) => (c.arguments as Map)['qualifiedAndroidName'])
          .toList();
      expect(
        updated,
        containsAll(<String>[
          CalendarWidgetBackground.calendarProvider,
          CalendarWidgetBackground.taskProvider,
        ]),
      );
    });

    test('跟随主题清空图片键', () async {
      await CalendarWidgetBackground.saveForTest(
        mode: CalendarWidgetBgMode.theme,
      );
      final saved = <String, Object?>{
        for (final call in calls)
          if (call.method == 'saveWidgetData')
            (call.arguments as Map)['id'] as String:
                (call.arguments as Map)['data'],
      };
      expect(saved[CalendarWidgetBackground.keyMode], 'theme');
      expect(saved[CalendarWidgetBackground.keyImage], '');
    });
  });

  group('图片拷贝', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('fr_widget_bg_');
      CalendarWidgetBackground.debugStorageDir = root;
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('setImage 把图片拷进私有目录并切到图片模式', () async {
      final source = File('${root.path}${Platform.pathSeparator}picked.jpg')
        ..writeAsBytesSync(List<int>.generate(64, (i) => i));
      final stored = File(
        '${root.path}${Platform.pathSeparator}calendar_widget_bg',
      );

      final ok = await CalendarWidgetBackground.setImage(source.path);

      expect(ok, isTrue);
      expect(stored.existsSync(), isTrue);
      expect(stored.readAsBytesSync(), source.readAsBytesSync());
      final imageCall = calls.lastWhere(
        (c) =>
            c.method == 'saveWidgetData' &&
            (c.arguments as Map)['id'] == CalendarWidgetBackground.keyImage,
      );
      expect((imageCall.arguments as Map)['data'], stored.path);
    });

    test('useTheme 删除已拷贝的图片', () async {
      final source = File('${root.path}${Platform.pathSeparator}picked.jpg')
        ..writeAsBytesSync(const <int>[1, 2, 3]);
      await CalendarWidgetBackground.setImage(source.path);
      final stored = File(
        '${root.path}${Platform.pathSeparator}calendar_widget_bg',
      );
      expect(stored.existsSync(), isTrue);

      await CalendarWidgetBackground.useTheme();

      expect(stored.existsSync(), isFalse);
    });
  });
}