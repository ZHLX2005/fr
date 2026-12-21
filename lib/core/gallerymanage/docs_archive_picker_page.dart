// 「证件归档」选图页：从图库全部照片里多选，把选中的图片移入「证件文件」分组。
//
// 设计层面的便利（针对拍证件 / 文件 / 办公资料这类场景）：
// - 进页直接是全部照片（按天分组），点一下即选中，不需要先长按进多选；
// - 每张已选照片右上角显示选择序号（1、2、3…），心里有数；
// - 每天的标头带「全选这天 / 取消这天」，拍证件往往集中在同一天；
// - 顶部快捷选择：今天 / 近 7 天 / 全选 / 反选 / 清空；
// - 底部常驻主按钮「移入证件文件」，一步完成，不再经过相册选择弹窗。
//
// 选完点主按钮把选中的 [AssetEntity] 列表 pop 回图库管理页，由它执行移动。

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../services/gallery_service.dart';
import '../ui/global/empty_state/main.dart';
import '../ui/global/nav/main.dart';
import 'docs_archive_selection.dart';

class DocsArchivePickerPage extends StatefulWidget {
  const DocsArchivePickerPage({
    super.key,
    this.galleryService,
    this.pageSize = 60,
  });

  /// 可注入的图库服务（测试用）；缺省走真实相册。
  final GalleryService? galleryService;

  /// 每页加载的张数。
  final int pageSize;

  @override
  State<DocsArchivePickerPage> createState() => _DocsArchivePickerPageState();
}

class _DocsArchivePickerPageState extends State<DocsArchivePickerPage> {
  late final GalleryService _galleryService =
      widget.galleryService ?? GalleryService();
  final ScrollController _scrollController = ScrollController();
  final DocsArchiveSelection _selection = DocsArchiveSelection();
  final List<AssetEntity> _assets = [];
  final Map<String, Uint8List> _thumbnails = {};

  int _page = 0;
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadNextPage();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_isLoading || _isLoadingMore || !_hasMore) return;
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.maxScrollExtent - position.pixels < 320) {
      _loadNextPage();
    }
  }

  Future<void> _loadNextPage() async {
    if (_isLoadingMore || !_hasMore) return;
    if (_page > 0) {
      setState(() => _isLoadingMore = true);
    }
    try {
      final assets = await _galleryService.getAllAssets(
        page: _page,
        pageSize: widget.pageSize,
      );
      if (!mounted) return;
      // 同一张图不重复入列（分页边界可能重叠）
      final known = _assets.map((asset) => asset.id).toSet();
      final fresh = assets.where((asset) => known.add(asset.id)).toList();
      setState(() {
        _assets.addAll(fresh);
        _hasMore = assets.length >= widget.pageSize;
        _page++;
        _isLoading = false;
        _isLoadingMore = false;
      });
      if (fresh.isNotEmpty) {
        await _loadThumbnails(fresh);
      }
    } catch (e) {
      debugPrint('加载待归档图片失败: $e');
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _isLoadingMore = false;
        _hasMore = false;
      });
    }
  }

  /// 分批并发取缩略图，每批取完统一刷新一次，避免大相册串行卡顿。
  Future<void> _loadThumbnails(List<AssetEntity> assets) async {
    const batchSize = 12;
    for (var start = 0; start < assets.length; start += batchSize) {
      final batch = assets.sublist(
        start,
        math.min(start + batchSize, assets.length),
      );
      final results = await Future.wait(
        batch.map((asset) async {
          final thumb = await _galleryService.getThumbnail(asset);
          return MapEntry(asset.id, thumb);
        }),
      );
      if (!mounted) return;
      setState(() {
        for (final entry in results) {
          final thumb = entry.value;
          if (thumb != null) {
            _thumbnails[entry.key] = thumb;
          }
        }
      });
    }
  }

  // ── 快捷选择 ──────────────────────────────────────────────────────

  void _selectTargets(Iterable<AssetEntity> targets) {
    setState(() {
      _selection.addAll(targets.map((asset) => asset.id));
    });
  }

  void _selectToday() {
    _selectTargets(docsAssetsInRecentDays(_assets, 1));
  }

  void _selectRecentWeek() {
    _selectTargets(docsAssetsInRecentDays(_assets, 7));
  }

  void _selectAllLoaded() {
    _selectTargets(_assets);
  }

  void _invertSelection() {
    setState(() {
      _selection.invert(_assets.map((asset) => asset.id));
    });
  }

  void _clearSelection() {
    if (_selection.isEmpty) return;
    setState(() => _selection.clear());
  }

  void _toggleDay(DocsPickerDayHeader header) {
    setState(() {
      _selection.toggleGroup(header.assets.map((asset) => asset.id));
    });
  }

  void _toggleAsset(AssetEntity asset) {
    setState(() => _selection.toggle(asset.id));
  }

  /// 按选择顺序取回选中的图片（序号 1 在最前）。
  List<AssetEntity> _selectedAssetsInOrder() {
    final byId = <String, AssetEntity>{
      for (final asset in _assets) asset.id: asset,
    };
    return <AssetEntity>[
      for (final id in _selection.orderedIds)
        if (byId[id] != null) byId[id]!,
    ];
  }

  void _confirm() {
    final selected = _selectedAssetsInOrder();
    if (selected.isEmpty) return;
    Navigator.of(context).pop(selected);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = buildDocsPickerEntries(_assets);
    final todayCount = docsAssetsInRecentDays(_assets, 1).length;
    final weekCount = docsAssetsInRecentDays(_assets, 7).length;

    return Scaffold(
      appBar: AppNavBar.standard(title: '移入「${GalleryService.docsGroupName}」'),
      body: Column(
        children: [
          _buildQuickBar(theme, todayCount, weekCount),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _assets.isEmpty
                ? const BaseEmptyState(
                    icon: Icons.photo_library_outlined,
                    title: '图库里还没有照片',
                    message: '先去拍几张证件或文件照片，再来归档',
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.only(bottom: 12),
                    itemCount: entries.length + (_isLoadingMore ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index >= entries.length) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      final entry = entries[index];
                      if (entry is DocsPickerDayHeader) {
                        return _buildDayHeader(theme, entry);
                      }
                      return _buildAssetRow(theme, entry as DocsPickerAssetRow);
                    },
                  ),
          ),
          _buildBottomBar(theme),
        ],
      ),
    );
  }

  Widget _buildQuickBar(ThemeData theme, int todayCount, int weekCount) {
    final cs = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(
          bottom: BorderSide(color: theme.dividerColor, width: 0.6),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _QuickChip(
              icon: Icons.today_outlined,
              label: todayCount > 0 ? '今天 ($todayCount)' : '今天',
              onTap: todayCount > 0 ? _selectToday : null,
            ),
            const SizedBox(width: 8),
            _QuickChip(
              icon: Icons.date_range_outlined,
              label: weekCount > 0 ? '近 7 天 ($weekCount)' : '近 7 天',
              onTap: weekCount > 0 ? _selectRecentWeek : null,
            ),
            const SizedBox(width: 8),
            _QuickChip(
              icon: Icons.select_all,
              label: '全选',
              onTap: _assets.isEmpty ? null : _selectAllLoaded,
            ),
            const SizedBox(width: 8),
            _QuickChip(
              icon: Icons.flip_to_back_outlined,
              label: '反选',
              onTap: _assets.isEmpty ? null : _invertSelection,
            ),
            const SizedBox(width: 8),
            _QuickChip(
              icon: Icons.deselect_outlined,
              label: '清空',
              onTap: _selection.isEmpty ? null : _clearSelection,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDayHeader(ThemeData theme, DocsPickerDayHeader header) {
    final cs = theme.colorScheme;
    final ids = header.assets.map((asset) => asset.id);
    final allSelected = _selection.containsAll(ids);
    final selectedCount = header.assets
        .where((asset) => _selection.contains(asset.id))
        .length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
      child: Row(
        children: [
          Text(
            formatDocsDayLabel(header.day),
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              selectedCount > 0
                  ? '${header.assets.length} 张 · 已选 $selectedCount'
                  : '${header.assets.length} 张',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          TextButton(
            key: ValueKey(
              'docs-picker-day-toggle-${header.day.millisecondsSinceEpoch}',
            ),
            onPressed: () => _toggleDay(header),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            child: Text(
              allSelected ? '取消这天' : '全选这天',
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssetRow(ThemeData theme, DocsPickerAssetRow row) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: i < row.assets.length
                  ? _buildAssetTile(theme, row.assets[i])
                  : const SizedBox.shrink(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAssetTile(ThemeData theme, AssetEntity asset) {
    final cs = theme.colorScheme;
    final selected = _selection.contains(asset.id);
    final order = _selection.orderOf(asset.id);
    final thumb = _thumbnails[asset.id];
    return GestureDetector(
      key: ValueKey('docs-picker-asset-${asset.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _toggleAsset(asset),
      child: AspectRatio(
        aspectRatio: 1,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Stack(
            fit: StackFit.expand,
            children: [
              thumb != null
                  ? Image.memory(
                      thumb,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    )
                  : Container(
                      color: cs.surfaceContainerHighest,
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.image_outlined,
                        size: 28,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                      ),
                    ),
              if (selected)
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: cs.primary, width: 3),
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected
                        ? cs.primary
                        : cs.surface.withValues(alpha: 0.65),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? cs.primary
                          : cs.onSurfaceVariant.withValues(alpha: 0.55),
                      width: 1.5,
                    ),
                  ),
                  child: selected
                      ? Text(
                          '$order',
                          style: TextStyle(
                            color: cs.onPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            height: 1,
                          ),
                        )
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(ThemeData theme) {
    final cs = theme.colorScheme;
    final count = _selection.count;
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: theme.dividerColor, width: 0.6)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  count == 0 ? '点击照片即可多选' : '已选 $count 张',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: count == 0 ? cs.onSurfaceVariant : cs.onSurface,
                  ),
                ),
              ),
              FilledButton.icon(
                key: const ValueKey('docs-picker-confirm'),
                onPressed: count == 0 ? null : _confirm,
                icon: const Icon(Icons.drive_file_move_outlined, size: 18),
                label: const Text('移入证件文件'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 快捷选择小胶囊（今天 / 近 7 天 / 全选 / 反选 / 清空）。
class _QuickChip extends StatelessWidget {
  const _QuickChip({required this.icon, required this.label, this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final enabled = onTap != null;
    final fg = enabled ? cs.onSurface : cs.onSurface.withValues(alpha: 0.35);
    return Material(
      color: cs.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: enabled ? cs.primary : fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 13,
                  color: fg,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
