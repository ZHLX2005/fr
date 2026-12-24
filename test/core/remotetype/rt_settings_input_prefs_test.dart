// 远程输入设置页：两个输入偏好（清空仅本地 / 重放前清理电脑相同长度）。
//
// 契约：
//   · 默认：清空仅影响本地输入 = 开；重放前清理电脑相同长度 = 关；
//   · 设置页两行开关能读默认值、可切换并落盘（RtPrefs 可读回）。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_prefs.dart';
import 'package:xiaodouzi_fr/core/remotetype/settings/rt_settings_page.dart';

Future<void> _openSettings(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showRtSettingsPage(context),
              child: const Text('打开设置'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开设置'));
  await tester.pumpAndSettle();
}

Finder _switchOf(String title) => find.descendant(
  of: find.ancestor(of: find.text(title), matching: find.byType(ListTile)),
  matching: find.byType(Switch),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('RtPrefs 默认值：清空仅本地开、重放不先清空', () async {
    expect(await RtPrefs.loadClearLocalOnly(), isTrue);
    expect(await RtPrefs.loadReplayClearPc(), isFalse);
  });

  test('RtPrefs 落盘往返', () async {
    await RtPrefs.saveClearLocalOnly(false);
    await RtPrefs.saveReplayClearPc(true);
    expect(await RtPrefs.loadClearLocalOnly(), isFalse);
    expect(await RtPrefs.loadReplayClearPc(), isTrue);
  });

  testWidgets('设置页默认显示两个偏好并可切换落盘', (tester) async {
    await _openSettings(tester);

    expect(find.text('清空仅影响本地输入'), findsOneWidget);
    expect(find.textContaining('清空只清手机输入框'), findsOneWidget);
    expect(find.text('重放前清理电脑相同长度'), findsOneWidget);
    expect(find.textContaining('不先清空，只把全文作为新输入重放'), findsOneWidget);

    final clearSwitch = _switchOf('清空仅影响本地输入');
    await tester.ensureVisible(clearSwitch);
    await tester.pumpAndSettle();
    await tester.tap(clearSwitch);
    await tester.pumpAndSettle();
    expect(await RtPrefs.loadClearLocalOnly(), isFalse);
    expect(find.textContaining('清空时把电脑端相同长度的内容一并清掉'), findsOneWidget);

    final replaySwitch = _switchOf('重放前清理电脑相同长度');
    await tester.ensureVisible(replaySwitch);
    await tester.pumpAndSettle();
    await tester.tap(replaySwitch);
    await tester.pumpAndSettle();
    expect(await RtPrefs.loadReplayClearPc(), isTrue);
    expect(find.textContaining('先清掉电脑端相同长度内容'), findsOneWidget);
  });
}
