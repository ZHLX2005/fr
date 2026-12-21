import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:xiaodouzi_fr/core/gallerymanage/docs_archive_picker_page.dart';

import 'gallery_test_helpers.dart';

void main() {
  testWidgets('点选/按天全选/快捷选择，确认后按选择顺序返回', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 10);
    final yesterday = DateTime(now.year, now.month, now.day - 1, 12);
    final tenDaysAgo = DateTime(now.year, now.month, now.day - 10, 12);
    final fake = FakeGalleryService(
      allAssets: [
        makeTestAsset('a', today.add(const Duration(minutes: 30))),
        makeTestAsset('b', today),
        makeTestAsset('c', yesterday),
        makeTestAsset('d', tenDaysAgo),
      ],
    );

    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        home: const Scaffold(body: Text('root')),
      ),
    );
    final resultFuture = navKey.currentState!.push<List<AssetEntity>>(
      MaterialPageRoute(
        builder: (_) => DocsArchivePickerPage(galleryService: fake),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('移入「证件文件」'), findsOneWidget);
    expect(find.text('今天 (2)'), findsOneWidget);
    expect(find.text('近 7 天 (3)'), findsOneWidget);
    expect(find.text('点击照片即可多选'), findsOneWidget);

    // 确认按钮初始禁用
    var confirm = tester.widget<FilledButton>(
      find.byKey(const ValueKey('docs-picker-confirm')),
    );
    expect(confirm.onPressed, isNull);

    // 点 c 再点 a：按选择顺序编号 1、2
    await tester.tap(find.byKey(const ValueKey('docs-picker-asset-c')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('docs-picker-asset-a')));
    await tester.pump();
    expect(find.text('已选 2 张'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);

    // 再点 c 取消
    await tester.tap(find.byKey(const ValueKey('docs-picker-asset-c')));
    await tester.pump();
    expect(find.text('已选 1 张'), findsOneWidget);

    // 今天的标头点「全选这天」补上 a、b
    await tester.tap(find.text('全选这天').first);
    await tester.pump();
    expect(find.text('已选 2 张'), findsOneWidget);
    expect(find.text('取消这天'), findsOneWidget);

    // 同一天再点一次整组取消
    await tester.tap(find.text('取消这天'));
    await tester.pump();
    expect(find.text('点击照片即可多选'), findsOneWidget);

    // 快捷「今天」选中 a、b 后确认返回
    await tester.tap(find.text('今天 (2)'));
    await tester.pump();
    expect(find.text('已选 2 张'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('docs-picker-confirm')));
    await tester.pumpAndSettle();
    final result = await resultFuture;
    expect(result?.map((asset) => asset.id).toList(), ['a', 'b']);
  });

  testWidgets('近 7 天 / 反选 / 清空 / 全选 快捷项', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 10);
    final yesterday = DateTime(now.year, now.month, now.day - 1, 12);
    final tenDaysAgo = DateTime(now.year, now.month, now.day - 10, 12);
    final fake = FakeGalleryService(
      allAssets: [
        makeTestAsset('a', today),
        makeTestAsset('b', yesterday),
        makeTestAsset('c', tenDaysAgo),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(home: DocsArchivePickerPage(galleryService: fake)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('近 7 天 (2)'));
    await tester.pump();
    expect(find.text('已选 2 张'), findsOneWidget);

    await tester.tap(find.text('反选'));
    await tester.pump();
    expect(find.text('已选 1 张'), findsOneWidget);

    await tester.tap(find.text('清空'));
    await tester.pump();
    expect(find.text('点击照片即可多选'), findsOneWidget);

    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(find.text('已选 3 张'), findsOneWidget);
  });

  testWidgets('图库为空时给出空态，确认按钮不可用', (tester) async {
    final fake = FakeGalleryService(allAssets: const []);
    await tester.pumpWidget(
      MaterialApp(home: DocsArchivePickerPage(galleryService: fake)),
    );
    await tester.pumpAndSettle();

    expect(find.text('图库里还没有照片'), findsOneWidget);
    final confirm = tester.widget<FilledButton>(
      find.byKey(const ValueKey('docs-picker-confirm')),
    );
    expect(confirm.onPressed, isNull);
  });
}
