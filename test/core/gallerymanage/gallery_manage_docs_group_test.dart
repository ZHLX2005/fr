import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:xiaodouzi_fr/core/gallerymanage/gallery_manage_page.dart';
import 'package:xiaodouzi_fr/services/gallery_service.dart';

import 'gallery_test_helpers.dart';

AssetPathEntity _allAlbum() =>
    AssetPathEntity(id: 'all', name: '全部照片', isAll: true);
AssetPathEntity _docsAlbum() =>
    AssetPathEntity(id: 'docs', name: GalleryService.docsGroupName);
AssetPathEntity _cameraAlbum() => AssetPathEntity(id: 'cam', name: '相机');

void main() {
  testWidgets('已有证件分组：卡片展示已自动生成与数量，选图移入后刷新并提示', (tester) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 10);
    final assets = [
      makeTestAsset('a', today),
      makeTestAsset('b', today.add(const Duration(minutes: 5))),
    ];
    final fake = FakeGalleryService(
      allAssets: assets,
      albums: [_allAlbum(), _docsAlbum()],
    );

    await tester.pumpWidget(
      MaterialApp(home: GalleryManagePage(galleryService: fake)),
    );
    await tester.pumpAndSettle();

    expect(find.text('已自动生成'), findsOneWidget);
    expect(find.text('多选移入'), findsOneWidget);
    expect(find.textContaining('已归档 2 张'), findsOneWidget);

    // 从卡片主按钮进选图页
    await tester.tap(find.byKey(const ValueKey('gallery-docs-archive-button')));
    await tester.pumpAndSettle();
    expect(find.text('移入「证件文件」'), findsOneWidget);

    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(find.text('已选 2 张'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('docs-picker-confirm')));
    await tester.pumpAndSettle();

    expect(fake.moveCalls, 1);
    expect(fake.lastMoved?.map((asset) => asset.id).toList(), ['a', 'b']);
    expect(fake.lastMoveAlbum?.id, 'docs');
    expect(find.text('✅ 已移入「证件文件」2 张'), findsOneWidget);
  });

  testWidgets('未建组时显示自动生成，点卡片进选图页，首次移入后分组落成', (tester) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 10);
    final fake = FakeGalleryService(
      allAssets: [makeTestAsset('a', today)],
      albums: [_allAlbum(), _cameraAlbum()],
    );

    await tester.pumpWidget(
      MaterialApp(home: GalleryManagePage(galleryService: fake)),
    );
    await tester.pumpAndSettle();

    expect(find.text('自动生成'), findsOneWidget);
    expect(find.textContaining('移入第一张时自动建组'), findsOneWidget);

    // 点卡片（未建组前）直接进选图页
    await tester.tap(find.byKey(const ValueKey('gallery-docs-card')));
    await tester.pumpAndSettle();
    expect(find.text('移入「证件文件」'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('docs-picker-asset-a')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('docs-picker-confirm')));
    await tester.pumpAndSettle();

    expect(fake.moveCalls, 1);
    expect(fake.lastMoveAlbum, isNull);
    expect(find.text('已自动生成'), findsOneWidget);
    expect(find.textContaining('已归档 1 张'), findsOneWidget);
    expect(find.text('✅ 已移入「证件文件」1 张'), findsOneWidget);
  });

  testWidgets('主页面多选后卡片按钮变成「移入所选 N」，一键移入', (tester) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 10);
    final fake = FakeGalleryService(
      allAssets: [
        makeTestAsset('a', today),
        makeTestAsset('b', today.add(const Duration(minutes: 5))),
      ],
      albums: [_allAlbum(), _docsAlbum()],
    );

    await tester.pumpWidget(
      MaterialApp(home: GalleryManagePage(galleryService: fake)),
    );
    await tester.pumpAndSettle();

    // 长按网格里的第一张进入多选
    await tester.longPress(find.byType(Image).first);
    await tester.pumpAndSettle();
    expect(find.text('已选择 1 张图片'), findsOneWidget);
    expect(find.text('移入所选 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('gallery-docs-archive-button')));
    await tester.pumpAndSettle();

    expect(fake.moveCalls, 1);
    expect(fake.lastMoved?.length, 1);
    expect(find.text('✅ 已移入「证件文件」1 张'), findsOneWidget);
    expect(find.text('已选择 1 张图片'), findsNothing);
    expect(find.byTooltip('选择图片'), findsOneWidget);
  });
}
