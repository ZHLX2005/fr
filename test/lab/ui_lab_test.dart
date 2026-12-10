import 'package:flutter_test/flutter_test.dart';

import 'package:xiaodouzi_fr/dev/ui_lab/ui_lab_app.dart';

void main() {
  testWidgets('UI Lab 首页可渲染并打开滑动外壳原型', (tester) async {
    await tester.pumpWidget(const UiLabApp());
    await tester.pumpAndSettle();

    expect(find.text('浏览器 UI 原型台'), findsOneWidget);
    expect(find.text('左右滑外壳'), findsOneWidget);

    await tester.tap(find.text('左右滑外壳'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('返回原型列表'), findsOneWidget);
    expect(find.byTooltip('预览比例'), findsOneWidget);
    expect(find.text('比例：手机'), findsOneWidget);
    expect(find.text('对话'), findsWidgets);
    expect(find.text('说明'), findsWidgets);
  });

  testWidgets('全屏预览工具栏可隐藏并恢复', (tester) async {
    await tester.pumpWidget(const UiLabApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('左右滑外壳'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('隐藏工具栏'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('显示工具栏'), findsOneWidget);

    await tester.tap(find.byTooltip('显示工具栏'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('预览比例'), findsOneWidget);
  });

  testWidgets('滑动外壳可展开侧栏并打开调参面板', (tester) async {
    await tester.pumpWidget(const UiLabApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('左右滑外壳'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('展开 / 收起栏目'));
    await tester.pumpAndSettle();

    // 侧栏展开后底部按钮才可点（收起态侧栏 IgnorePointer）。
    await tester.tap(find.text('调参面板'));
    await tester.pumpAndSettle();

    expect(find.text('滑动外壳调参'), findsOneWidget);
    expect(find.text('侧栏正常宽度'), findsOneWidget);
  });
}