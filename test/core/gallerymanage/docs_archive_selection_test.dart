import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:xiaodouzi_fr/core/gallerymanage/docs_archive_selection.dart';
import 'package:xiaodouzi_fr/services/gallery_service.dart';

import 'gallery_test_helpers.dart';

void main() {
  group('日期分组', () {
    final base = DateTime(2026, 12, 21, 9, 30);
    final yesterday = DateTime(2026, 12, 20, 23, 59);
    final older = DateTime(2026, 12, 19, 8);

    test('按本地自然日分组，保持传入顺序', () {
      final assets = [
        makeTestAsset('a', base.add(const Duration(hours: 2))),
        makeTestAsset('b', yesterday),
        makeTestAsset('c', base),
        makeTestAsset('d', older),
      ];
      final groups = groupDocsAssetsByDay(assets);
      expect(groups.map((g) => g.day).toList(), [
        DateTime(2026, 12, 21),
        DateTime(2026, 12, 20),
        DateTime(2026, 12, 19),
      ]);
      expect(groups[0].assets.map((a) => a.id).toList(), ['a', 'c']);
      expect(groups[1].assets.map((a) => a.id).toList(), ['b']);
      expect(groups[2].assets.map((a) => a.id).toList(), ['d']);
    });

    test('空列表返回空分组', () {
      expect(groupDocsAssetsByDay(const []), isEmpty);
    });

    test('isSameDocsDay 只看年月日', () {
      expect(
        isSameDocsDay(
          DateTime(2026, 12, 21, 0, 0),
          DateTime(2026, 12, 21, 23, 59),
        ),
        isTrue,
      );
      expect(
        isSameDocsDay(DateTime(2026, 12, 21), DateTime(2026, 12, 22)),
        isFalse,
      );
    });
  });

  group('buildDocsPickerEntries', () {
    final day1 = DateTime(2026, 12, 21, 10);
    final day2 = DateTime(2026, 12, 20, 10);

    test('每天先出日期标头，再按 3 张一行拆行', () {
      final assets = [
        for (var i = 0; i < 4; i++) makeTestAsset('d1-$i', day1),
        for (var i = 0; i < 2; i++) makeTestAsset('d2-$i', day2),
      ];
      final entries = buildDocsPickerEntries(assets);
      expect(entries.length, 5); // 标头2 + 行(2+1)
      expect(entries[0], isA<DocsPickerDayHeader>());
      expect((entries[0] as DocsPickerDayHeader).assets.length, 4);
      expect(entries[1], isA<DocsPickerAssetRow>());
      expect((entries[1] as DocsPickerAssetRow).assets.length, 3);
      expect(entries[2], isA<DocsPickerAssetRow>());
      expect((entries[2] as DocsPickerAssetRow).assets.length, 1);
      expect(entries[3], isA<DocsPickerDayHeader>());
      expect(entries[4], isA<DocsPickerAssetRow>());
      expect((entries[4] as DocsPickerAssetRow).assets.length, 2);
    });

    test('自定义列数', () {
      final assets = [for (var i = 0; i < 5; i++) makeTestAsset('a$i', day1)];
      final entries = buildDocsPickerEntries(assets, columns: 2);
      // 标头 + 3 行
      expect(entries.length, 4);
      expect((entries[1] as DocsPickerAssetRow).assets.length, 2);
      expect((entries[3] as DocsPickerAssetRow).assets.length, 1);
    });

    test('空列表返回空条目', () {
      expect(buildDocsPickerEntries(const []), isEmpty);
    });
  });

  group('DocsArchiveSelection', () {
    test('切换选中与选择序号', () {
      final s = DocsArchiveSelection();
      expect(s.isEmpty, isTrue);
      expect(s.toggle('a'), isTrue);
      expect(s.toggle('b'), isTrue);
      expect(s.toggle('c'), isTrue);
      expect(s.orderedIds, ['a', 'b', 'c']);
      expect(s.orderOf('a'), 1);
      expect(s.orderOf('c'), 3);
      expect(s.orderOf('x'), 0);
      expect(s.toggle('b'), isFalse);
      expect(s.orderedIds, ['a', 'c']);
      expect(s.orderOf('c'), 2);
      expect(s.count, 2);
    });

    test('addAll 保持已选序号，新选中的按传入顺序追加', () {
      final s = DocsArchiveSelection();
      s.toggle('b');
      s.addAll(['a', 'b', 'c']);
      expect(s.orderedIds, ['b', 'a', 'c']);
    });

    test('toggleGroup：未全选则补齐，全选则整组取消', () {
      final s = DocsArchiveSelection()..toggle('x');
      s.toggleGroup(['a', 'b']);
      expect(s.orderedIds, ['x', 'a', 'b']);
      s.toggleGroup(['a', 'b']);
      expect(s.orderedIds, ['x']);
      expect(s.contains('a'), isFalse);
    });

    test('invert 在给定范围内反选', () {
      final s = DocsArchiveSelection()
        ..toggle('a')
        ..toggle('c');
      s.invert(['a', 'b', 'c']);
      expect(s.orderedIds, ['b']);
      s.invert(['a', 'b', 'c']);
      expect(s.orderedIds, ['a', 'c']);
    });

    test('containsAll 空集合返回 false', () {
      final s = DocsArchiveSelection();
      expect(s.containsAll(const []), isFalse);
      s.toggle('a');
      expect(s.containsAll(['a']), isTrue);
      expect(s.containsAll(['a', 'b']), isFalse);
    });

    test('clear / removeAll', () {
      final s = DocsArchiveSelection()..addAll(['a', 'b', 'c']);
      s.removeAll(['a', 'c']);
      expect(s.orderedIds, ['b']);
      s.clear();
      expect(s.isEmpty, isTrue);
    });
  });

  group('docsAssetsInRecentDays', () {
    final now = DateTime(2026, 12, 21, 15);
    final assets = [
      makeTestAsset('future', DateTime(2026, 12, 22, 1)),
      makeTestAsset('today', DateTime(2026, 12, 21, 0, 5)),
      makeTestAsset('d6', DateTime(2026, 12, 15, 23, 59)),
      makeTestAsset('d7', DateTime(2026, 12, 14, 23, 59)),
      makeTestAsset('old', DateTime(2026, 11, 1)),
    ];

    test('1 天 = 今天', () {
      expect(
        docsAssetsInRecentDays(assets, 1, now: now).map((a) => a.id).toList(),
        ['today'],
      );
    });

    test('7 天含今天与边界当天，不含第 8 天和未来', () {
      expect(
        docsAssetsInRecentDays(assets, 7, now: now).map((a) => a.id).toList(),
        ['today', 'd6'],
      );
    });

    test('days <= 0 返回空', () {
      expect(docsAssetsInRecentDays(assets, 0, now: now), isEmpty);
    });
  });

  group('formatDocsDayLabel', () {
    final now = DateTime(2026, 12, 21, 15); // 周一

    test('今天 / 昨天', () {
      expect(formatDocsDayLabel(DateTime(2026, 12, 21, 0, 1), now: now), '今天');
      expect(
        formatDocsDayLabel(DateTime(2026, 12, 20, 23, 59), now: now),
        '昨天',
      );
    });

    test('今年内带星期', () {
      expect(formatDocsDayLabel(DateTime(2026, 12, 19), now: now), '12月19日 周六');
      expect(formatDocsDayLabel(DateTime(2026, 1, 1), now: now), '1月1日 周四');
    });

    test('跨年带年份', () {
      expect(
        formatDocsDayLabel(DateTime(2025, 12, 31), now: now),
        '2025年12月31日',
      );
    });
  });

  group('GalleryService 证件分组纯逻辑', () {
    final service = GalleryService();

    test('分组名与默认目录常量', () {
      expect(GalleryService.docsGroupName, '证件文件');
      expect(GalleryService.docsGroupRelativePath, 'Pictures/证件文件');
    });

    test('isDocsGroup / findDocsGroup 跳过「全部照片」且容忍首尾空格', () {
      final all = AssetPathEntity(id: 'all', name: '证件文件', isAll: true);
      final docs = AssetPathEntity(id: 'docs', name: ' 证件文件 ');
      final camera = AssetPathEntity(id: 'cam', name: '相机');
      expect(service.isDocsGroup(all), isFalse);
      expect(service.isDocsGroup(docs), isTrue);
      expect(service.isDocsGroup(camera), isFalse);
      expect(service.findDocsGroup([all, camera, docs])?.id, 'docs');
      expect(service.findDocsGroup([all, camera]), isNull);
    });

    test('normalizeDocsRelativePath 规范化各种书写', () {
      expect(
        service.normalizeDocsRelativePath('  Pictures/证件文件/ '),
        'Pictures/证件文件',
      );
      expect(
        service.normalizeDocsRelativePath('/Pictures//证件文件//'),
        'Pictures/证件文件',
      );
      expect(
        service.normalizeDocsRelativePath(r'Pictures\证件文件'),
        'Pictures/证件文件',
      );
      expect(service.normalizeDocsRelativePath('   '), 'Pictures/证件文件');
      expect(service.normalizeDocsRelativePath('///'), 'Pictures/证件文件');
    });

    test('DocsMoveResult 状态判定', () {
      const ok = DocsMoveResult(movedCount: 2, failedCount: 0);
      expect(ok.allMoved, isTrue);
      expect(ok.hasMoved, isTrue);
      const partial = DocsMoveResult(movedCount: 1, failedCount: 1);
      expect(partial.allMoved, isFalse);
      expect(partial.hasMoved, isTrue);
      const none = DocsMoveResult(
        movedCount: 0,
        failedCount: 2,
        cancelled: true,
      );
      expect(none.allMoved, isFalse);
      expect(none.hasMoved, isFalse);
    });

    test('docsTargetRelativePath 没有分组时回落到默认目录', () async {
      expect(await service.docsTargetRelativePath(null), 'Pictures/证件文件');
    });

    test('moveToDocsGroup 空列表直接返回 0 结果', () async {
      final r = await service.moveToDocsGroup(const []);
      expect(r.movedCount, 0);
      expect(r.failedCount, 0);
      expect(r.errors, isEmpty);
    });

    test('moveToDocsGroup 在非移动平台给出明确失败，不抛异常', () async {
      final r = await service.moveToDocsGroup([
        makeTestAsset('a', DateTime(2026, 12, 21)),
      ]);
      expect(r.movedCount, 0);
      expect(r.failedCount, 1);
      expect(r.errors.single, contains('不支持'));
    });
  });
}
