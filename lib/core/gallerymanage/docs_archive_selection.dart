// 「证件文件」归档选图的纯逻辑：按天分组、网格行拆排、多选状态、快捷选择。
//
// 与 UI 解耦，不触碰 photo_manager 的平台通道，便于单测。

import 'dart:math' as math;

import 'package:photo_manager/photo_manager.dart';

/// 取本地自然日（时分秒归零）。
DateTime docsDateOnly(DateTime time) =>
    DateTime(time.year, time.month, time.day);

/// 两个时间是否落在同一个本地自然日。
bool isSameDocsDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// 按本地自然日分组后的图片组。
class DocsDayGroup {
  DocsDayGroup({required this.day, required List<AssetEntity> assets})
    : assets = List<AssetEntity>.unmodifiable(assets);

  /// 当天 00:00（本地时间）。
  final DateTime day;

  /// 当天的图片（保持传入顺序）。
  final List<AssetEntity> assets;

  int get count => assets.length;
}

/// 按本地自然日把图片分组。
///
/// 保持传入的先后顺序（图库接口按创建时间倒序返回，所以分组天然最新在前）；
/// 同一天归到首次出现的位置。
List<DocsDayGroup> groupDocsAssetsByDay(List<AssetEntity> assets) {
  final buckets = <String, List<AssetEntity>>{};
  final days = <String, DateTime>{};
  final order = <String>[];
  for (final asset in assets) {
    final day = docsDateOnly(asset.createDateTime);
    final key = '${day.year}-${day.month}-${day.day}';
    var bucket = buckets[key];
    if (bucket == null) {
      bucket = <AssetEntity>[];
      buckets[key] = bucket;
      days[key] = day;
      order.add(key);
    }
    bucket.add(asset);
  }
  return [
    for (final key in order)
      DocsDayGroup(day: days[key]!, assets: buckets[key]!),
  ];
}

/// 归档选图网格的一个列表项：日期分组标题，或一行缩略图。
sealed class DocsPickerEntry {
  const DocsPickerEntry();
}

/// 日期分组标题（带「全选这天 / 取消这天」）。
class DocsPickerDayHeader extends DocsPickerEntry {
  const DocsPickerDayHeader({required this.day, required this.assets});

  final DateTime day;
  final List<AssetEntity> assets;
}

/// 一行缩略图（最后一行不足 [columns] 张时也正常占位）。
class DocsPickerAssetRow extends DocsPickerEntry {
  const DocsPickerAssetRow({required this.assets});

  final List<AssetEntity> assets;
}

/// 把图片列表摊平成可交给 `ListView.builder` 的条目序列：
/// 每天先出一行日期标题，再按 [columns] 张一行拆成若干行。
List<DocsPickerEntry> buildDocsPickerEntries(
  List<AssetEntity> assets, {
  int columns = 3,
}) {
  assert(columns > 0, 'columns 必须大于 0');
  if (assets.isEmpty) return const <DocsPickerEntry>[];
  final entries = <DocsPickerEntry>[];
  for (final group in groupDocsAssetsByDay(assets)) {
    entries.add(DocsPickerDayHeader(day: group.day, assets: group.assets));
    for (var start = 0; start < group.assets.length; start += columns) {
      final end = math.min(start + columns, group.assets.length);
      entries.add(DocsPickerAssetRow(assets: group.assets.sublist(start, end)));
    }
  }
  return entries;
}

/// 归档选图的多选状态：按选择先后保序（界面显示 1、2、3… 选择序号）。
class DocsArchiveSelection {
  /// Dart 的默认 Set 字面量是 LinkedHashSet，自带插入顺序。
  final Set<String> _selected = <String>{};

  int get count => _selected.length;

  bool get isEmpty => _selected.isEmpty;

  bool get isNotEmpty => _selected.isNotEmpty;

  /// 选中的图片 id（选择顺序不可变视图）。
  List<String> get orderedIds => List<String>.unmodifiable(_selected);

  bool contains(String id) => _selected.contains(id);

  /// 1 起始的选择序号；未选中返回 0。
  int orderOf(String id) {
    if (!_selected.contains(id)) return 0;
    var order = 0;
    for (final current in _selected) {
      order++;
      if (current == id) return order;
    }
    return 0;
  }

  /// 切换单张图片的选中状态，返回切换后是否处于选中态。
  bool toggle(String id) {
    if (_selected.remove(id)) return false;
    _selected.add(id);
    return true;
  }

  /// 选中 [ids]（已选中的保持原序号，新选中的按传入顺序追加）。
  void addAll(Iterable<String> ids) => _selected.addAll(ids);

  /// 取消选中 [ids]。
  void removeAll(Iterable<String> ids) => _selected.removeAll(ids);

  /// [ids] 是否全部已选中（空集合返回 false，避免空组显示成「全选」态）。
  bool containsAll(Iterable<String> ids) {
    var any = false;
    for (final id in ids) {
      any = true;
      if (!_selected.contains(id)) return false;
    }
    return any;
  }

  /// 一组图片（如某一天）的快捷选择：全部已选则整组取消，否则补齐未选的。
  void toggleGroup(Iterable<String> ids) {
    if (containsAll(ids)) {
      removeAll(ids);
    } else {
      addAll(ids);
    }
  }

  /// 反选：[ids] 范围内已选的取消、未选的选上。
  void invert(Iterable<String> ids) {
    for (final id in ids) {
      if (!_selected.remove(id)) {
        _selected.add(id);
      }
    }
  }

  void clear() => _selected.clear();
}

/// 取出最近 [days] 个自然日（含今天）内的图片。
///
/// [now] 可注入，便于单测跨天边界。
List<AssetEntity> docsAssetsInRecentDays(
  List<AssetEntity> assets,
  int days, {
  DateTime? now,
}) {
  if (days <= 0) return const <AssetEntity>[];
  final today = docsDateOnly(now ?? DateTime.now());
  final cutoff = DateTime(today.year, today.month, today.day - (days - 1));
  return assets.where((asset) {
    final day = docsDateOnly(asset.createDateTime);
    return !day.isBefore(cutoff) && !day.isAfter(today);
  }).toList();
}

/// 日期分组标题文案：今天 / 昨天 / M月D日 周X / YYYY年M月D日。
String formatDocsDayLabel(DateTime day, {DateTime? now}) {
  final target = docsDateOnly(day);
  final today = docsDateOnly(now ?? DateTime.now());
  if (target == today) return '今天';
  final yesterday = DateTime(today.year, today.month, today.day - 1);
  if (target == yesterday) return '昨天';
  const weekdays = <String>['一', '二', '三', '四', '五', '六', '日'];
  final weekday = '周${weekdays[target.weekday - 1]}';
  if (target.year == today.year) {
    return '${target.month}月${target.day}日 $weekday';
  }
  return '${target.year}年${target.month}月${target.day}日';
}
