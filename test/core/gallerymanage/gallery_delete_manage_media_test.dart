// 任务 #35：图库删除只保留我们自己的一次确认。
//
// 本测试覆盖「未开启 Android 媒体管理」路径：
// - mock photo_manager 的 MethodChannel，让权限查询、取图、缩图、删除都走内存假数据；
// - Windows 上 Platform.isAndroid == false，GalleryService.canManageMedia() 直接返回 false
//   （等价于系统确认没被免掉），所以这里覆盖不到「已授予」分支 —— 那条只能靠真机/模拟器；
// - 断言：点了我们自己的确认弹窗后删除照常执行，且出现一次「去开启」的系统确认免弹提示。
//
// 顺带证明：我们没有在确认之后再加一层引导弹窗 / 自动跳设置（点击「去开启」才跳）。

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/core/gallerymanage/gallery_manage_page.dart';
import 'package:xiaodouzi_fr/core/ui/global/dialog/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const photoManagerChannel = MethodChannel('com.fluttercandies/photo_manager');

  // 1×1 透明 PNG：缩图 FutureBuilder 拿到真实字节才不会永远停在 loading。
  final Uint8List thumb = base64.decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==',
  );

  final List<String> deletedIds = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    deletedIds.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(photoManagerChannel, (call) async {
          switch (call.method) {
            case 'requestPermissionExtend':
            case 'getPermissionState':
              return 3; // PermissionState.authorized
            case 'getAssetPathList':
              return {
                'data': [
                  {
                    'id': 'all',
                    'name': '所有图片',
                    'isAll': true,
                    'assetCount': 1,
                    'albumType': 1,
                    'darwinAssetCollectionType': 1,
                    'darwinAssetCollectionSubtype': 209,
                  },
                ],
              };
            case 'getAssetCountFromPath':
              return 1;
            case 'getAssetListRange':
            case 'getAssetListPaged':
              return {
                'data': [
                  {
                    'id': 'asset-1',
                    'type': 1,
                    'width': 100,
                    'height': 100,
                    'duration': 0,
                    'orientation': 0,
                    'createDt': 1700000000,
                    'modifiedDt': 1700000000,
                    'title': 'test.jpg',
                    'isFavorite': false,
                    'isTrashed': false,
                  },
                ],
              };
            case 'getThumb':
              return thumb;
            case 'deleteWithIds':
              final ids = (call.arguments as Map)['ids'] as List<dynamic>;
              deletedIds.addAll(ids.cast<String>());
              return ids;
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(photoManagerChannel, null);
  });

  testWidgets('未开启媒体管理：删除照常执行，结束后出现一次「去开启」提示', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: GalleryManagePage()));
    await tester.pumpAndSettle();

    expect(find.text('图库管理'), findsOneWidget);

    // 长按格子进入多选（本页只有格子这一处 GestureDetector 带 onLongPress）
    final cell = find.byWidgetPredicate(
      (widget) => widget is GestureDetector && widget.onLongPress != null,
    );
    expect(cell, findsOneWidget);
    await tester.longPress(cell);
    await tester.pumpAndSettle();

    // 第一层确认：选择栏「删除」→ 我们自己的确认弹窗（iOS 风格）
    await tester.tap(find.widgetWithText(OutlinedButton, '删除'));
    await tester.pumpAndSettle();
    final dialogDelete = find.descendant(
      of: find.byType(IosDialogShell),
      matching: find.text('删除'),
    );
    expect(dialogDelete, findsOneWidget);
    await tester.tap(dialogDelete);

    // 不用 pumpAndSettle：AppNotification 自带 2.6s 计时器，settle 会把提示走完
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }

    expect(deletedIds, ['asset-1']);
    expect(find.text('开启「媒体管理」后删除不再弹系统确认'), findsOneWidget);
    expect(find.text('去开启'), findsOneWidget);
  });
}
