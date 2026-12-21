import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';
import '../../services/gallery_service.dart';
import '../ui/global/empty_state/main.dart';
import '../ui/global/button/main.dart';
import '../ui/global/dialog/main.dart';
import '../ui/global/notification/main.dart';
import 'docs_archive_picker_page.dart';

/// 图库管理页面
/// 展示所有图片和相册分组，支持图片移动
class GalleryManagePage extends StatefulWidget {
  const GalleryManagePage({super.key, this.galleryService});

  /// 可注入的图库服务（测试用）；缺省走真实相册。
  final GalleryService? galleryService;

  @override
  State<GalleryManagePage> createState() => _GalleryManagePageState();
}

class _GalleryManagePageState extends State<GalleryManagePage> {
  late final GalleryService _galleryService =
      widget.galleryService ?? GalleryService();
  final ScrollController _scrollController = ScrollController();

  // 相册列表
  List<AssetPathEntity> _albums = [];
  bool _isLoading = true;
  bool _hasPermission = false;

  // 当前选中的相册
  AssetPathEntity? _selectedAlbum;

  // 「证件文件」自动分组：iOS 进页面即建好；Android 首次移入后才落成系统相册
  AssetPathEntity? _docsAlbum;
  int _docsCount = 0;
  bool _docsMoving = false;

  // 图片列表（分页）
  final List<AssetEntity> _images = [];
  final Map<String, Uint8List> _thumbnails = {};
  int _currentPage = 0;
  final int _pageSize = 60;
  bool _hasMore = true;
  bool _isLoadingMore = false;

  // 选中的图片（用于移动）
  final Set<AssetEntity> _selectedImages = {};
  bool _isSelectMode = false;

  @override
  void initState() {
    super.initState();
    _initGallery();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_isLoadingMore || !_hasMore) return;

    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.position.pixels;
    final delta = 200; // 距离底部200px时开始加载

    if (maxScroll - currentScroll < delta) {
      _loadMoreImages();
    }
  }

  Future<void> _initGallery() async {
    setState(() => _isLoading = true);

    // 请求权限
    final hasPermission = await _galleryService.checkPermission();
    if (!hasPermission) {
      setState(() {
        _isLoading = false;
        _hasPermission = false;
      });
      _showPermissionDialog();
      return;
    }

    setState(() => _hasPermission = true);

    // 加载相册
    await _loadAlbums();
  }

  Future<void> _loadAlbums() async {
    var albums = await _galleryService.getAlbums();

    // 「证件文件」分组自动生成：iOS 能立即建空相册，Android 首次移入时才落成系统相册
    var docsAlbum = _galleryService.findDocsGroup(albums);
    if (docsAlbum == null) {
      docsAlbum = await _galleryService.ensureDocsGroup(albums: albums);
      if (docsAlbum != null && _albumById(albums, docsAlbum.id) == null) {
        albums = [...albums, docsAlbum];
      }
    }
    final docsCount = docsAlbum == null
        ? 0
        : await _galleryService.getAssetCount(docsAlbum);

    if (!mounted) return;
    setState(() {
      _albums = albums;
      _docsAlbum = docsAlbum;
      _docsCount = docsCount;
      _isLoading = false;
      // 刷新后列表里的相册是新实例，按 id 重新对齐当前选中项
      // （AssetPathEntity 没重写 ==，实例不在 items 里 DropdownButton 会断言失败）
      final current = _selectedAlbum;
      if (current != null) {
        _selectedAlbum = _albumById(albums, current.id);
      }
      // 默认选择第一个相册（通常是"最近添加"）
      if (albums.isNotEmpty && _selectedAlbum == null) {
        _selectedAlbum = albums.first;
        _loadImages(albums.first);
      }
    });
  }

  AssetPathEntity? _albumById(List<AssetPathEntity> albums, String id) {
    for (final album in albums) {
      if (album.id == id) return album;
    }
    return null;
  }

  Future<void> _loadImages(AssetPathEntity album, {bool reset = true}) async {
    if (reset) {
      setState(() {
        _currentPage = 0;
        _hasMore = true;
        _images.clear();
        _thumbnails.clear();
        _isLoading = true;
      });
    } else {
      setState(() => _isLoadingMore = true);
    }

    final images = await _galleryService.getAssets(
      album: album,
      page: _currentPage,
      pageSize: _pageSize,
    );

    // 加载缩略图
    final thumbnails = <String, Uint8List>{};
    for (final image in images) {
      final thumb = await _galleryService.getThumbnail(image);
      if (thumb != null) {
        thumbnails[image.id] = thumb;
      }
    }

    setState(() {
      _images.addAll(images);
      _thumbnails.addAll(thumbnails);
      _hasMore = images.length >= _pageSize;
      _currentPage++;
      _isLoading = false;
      _isLoadingMore = false;
    });
  }

  Future<void> _loadMoreImages() async {
    if (_selectedAlbum == null || _isLoadingMore || !_hasMore) return;
    await _loadImages(_selectedAlbum!, reset: false);
  }

  void _showPermissionDialog() {
    showIosDialog(
      context: context,
      builder: (context) => IosDialogShell(
        title: '需要图库权限',
        message: '请授予图库访问权限以查看和管理您的图片。\n\n'
            '您可以在设置中手动开启权限后重试。',
        actions: [
          IosDialogAction(
            label: '取消',
            onPressed: () => Navigator.pop(context),
          ),
          IosDialogAction(
            label: '重试',
            isDefault: true,
            onPressed: () {
              Navigator.pop(context);
              _initGallery();
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('图库管理'),
        actions: [
          if (_isSelectMode)
            TextButton.icon(
              onPressed: _selectedImages.isEmpty ? null : _showMoveDialog,
              icon: Icon(Icons.drive_file_move),
              label: const Text('移动'),
            ),
          if (_isSelectMode)
            TextButton.icon(
              onPressed: _exitSelectMode,
              icon: Icon(Icons.close),
              label: const Text('取消'),
            )
          else
            IconButton(
              icon: Icon(Icons.check_circle_outline),
              onPressed: _enterSelectMode,
              tooltip: '选择图片',
            ),
        ],
      ),
      body: _hasPermission
          ? Column(
              children: [
                // 相册选择器
                _buildAlbumSelector(theme),
                // 「证件文件」自动分组（固定入口 + 多选移入）
                _buildDocsGroupCard(theme),
                // 图片网格
                Expanded(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : _images.isEmpty
                      ? _buildEmptyState()
                      : _buildImageGrid(theme),
                ),
                // 选择状态栏
                if (_isSelectMode) _buildSelectBar(theme),
              ],
            )
          : _buildPermissionRequired(),
    );
  }

  Widget _buildPermissionRequired() {
    return BaseEmptyState(
      icon: Icons.photo_library_outlined,
      title: '需要图库权限',
      actionLabel: '请求权限',
      onAction: _initGallery,
    );
  }

  Widget _buildAlbumSelector(ThemeData theme) {
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(bottom: BorderSide(color: theme.dividerColor, width: 1)),
      ),
      child: Row(
        children: [
          Icon(Icons.folder_outlined),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButton<AssetPathEntity>(
              value: _selectedAlbum,
              isExpanded: true,
              underline: const SizedBox.shrink(),
              hint: const Text('选择相册'),
              items: _albums.map((album) {
                return DropdownMenuItem<AssetPathEntity>(
                  value: album,
                  child: Row(
                    children: [
                      Expanded(child: Text(album.name)),
                      const SizedBox(width: 8),
                      FutureBuilder<int>(
                        future: _galleryService.getAssetCount(album),
                        builder: (context, count) {
                          return Text(
                            '${count.data ?? 0}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (album) async {
                if (album != null) {
                  setState(() => _selectedAlbum = album);
                  await _loadImages(album);
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  /// 「证件文件」自动分组卡片：固定入口，不藏在相册下拉里。
  ///
  /// 点卡片查看分组内容（Android 未建组前直接进选图页），右侧主按钮是
  /// 多选移入；若当前正在主页面多选，按钮变成「移入所选 N」一步归档。
  Widget _buildDocsGroupCard(ThemeData theme) {
    final cs = theme.colorScheme;
    final album = _docsAlbum;
    final viewingDocs = album != null && _selectedAlbum?.id == album.id;
    final movingSelection = _isSelectMode && _selectedImages.isNotEmpty;
    final subtitle = album == null
        ? '证件 / 文件 / 办公照 · 移入第一张时自动建组'
        : _docsCount > 0
        ? '证件 / 文件 / 办公照 · 已归档 $_docsCount 张，与生活照分开'
        : '证件 / 文件 / 办公照 · 与生活照分开管理';

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: Material(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('gallery-docs-card'),
          onTap: _onDocsCardTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: viewingDocs
                  ? Border.all(color: cs.primary, width: 1.2)
                  : null,
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(Icons.badge_outlined, color: cs.primary, size: 21),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              GalleryService.docsGroupName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: cs.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              album == null ? '自动生成' : '已自动生成',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: cs.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  key: const ValueKey('gallery-docs-archive-button'),
                  onPressed: movingSelection
                      ? _moveSelectedToDocs
                      : _openDocsArchivePicker,
                  icon: const Icon(Icons.library_add_check_outlined, size: 17),
                  label: Text(
                    movingSelection ? '移入所选 ${_selectedImages.length}' : '多选移入',
                  ),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _onDocsCardTap() {
    final docs = _docsAlbum;
    if (docs == null) {
      // 分组还没落成（Android 首次移入前）：直接进选图页
      _openDocsArchivePicker();
      return;
    }
    if (_selectedAlbum?.id == docs.id) return;
    setState(() => _selectedAlbum = docs);
    _loadImages(docs);
  }

  void _moveSelectedToDocs() {
    if (_selectedImages.isEmpty) return;
    final docs = _docsAlbum;
    if (docs != null && _selectedAlbum?.id == docs.id) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('这些图片已在「${GalleryService.docsGroupName}」分组里')),
      );
      return;
    }
    final images = _selectedImages.toList();
    _moveToDocsGroup(images);
  }

  Future<void> _openDocsArchivePicker() async {
    if (_docsMoving) return;
    final selected = await Navigator.of(context).push<List<AssetEntity>>(
      MaterialPageRoute(
        builder: (_) => DocsArchivePickerPage(galleryService: _galleryService),
      ),
    );
    if (!mounted || selected == null || selected.isEmpty) return;
    await _moveToDocsGroup(selected);
  }

  Future<void> _moveToDocsGroup(List<AssetEntity> images) async {
    if (images.isEmpty || _docsMoving) return;
    _docsMoving = true;
    try {
      if (!mounted) return;
      showIosLoadingDialog(
        context,
        '正在移入「${GalleryService.docsGroupName}」…\n共 ${images.length} 张',
      );

      final result = await _moveImagesToDocs(images);

      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop(); // 关闭加载弹窗

      // 刷新相册列表：Android 上首次移入后「证件文件」才真正成为系统相册
      var albums = await _galleryService.getAlbums();
      var docsAlbum = _galleryService.findDocsGroup(albums) ?? result.album;
      if (docsAlbum != null && _albumById(albums, docsAlbum.id) == null) {
        albums = [...albums, docsAlbum];
      }
      final docsCount = docsAlbum == null
          ? 0
          : await _galleryService.getAssetCount(docsAlbum);
      if (!mounted) return;
      setState(() {
        _albums = albums;
        _docsAlbum = docsAlbum;
        _docsCount = docsCount;
        final current = _selectedAlbum;
        if (current != null) {
          _selectedAlbum = _albumById(albums, current.id);
        }
      });

      // 重新加载当前相册
      final currentAlbum = _selectedAlbum;
      if (currentAlbum != null) {
        await _loadImages(currentAlbum, reset: true);
      }

      if (!mounted) return;
      _showDocsMoveFeedback(result);
      _exitSelectMode();
    } finally {
      _docsMoving = false;
    }
  }

  /// 调用图库服务移动图片；服务层异常也收成 [DocsMoveResult]，
  /// 保证加载弹窗一定能关掉、界面一定有反馈。
  Future<DocsMoveResult> _moveImagesToDocs(List<AssetEntity> images) async {
    try {
      return await _galleryService.moveToDocsGroup(images, album: _docsAlbum);
    } catch (e) {
      debugPrint('移入「${GalleryService.docsGroupName}」异常: $e');
      return DocsMoveResult(
        movedCount: 0,
        failedCount: images.length,
        errors: ['$e'],
        album: _docsAlbum,
      );
    }
  }

  void _showDocsMoveFeedback(DocsMoveResult result) {
    final docsName = GalleryService.docsGroupName;
    final String message;
    if (result.cancelled && result.movedCount == 0) {
      message = '已取消移入「$docsName」';
    } else if (result.failedCount == 0 && result.movedCount > 0) {
      message = '✅ 已移入「$docsName」${result.movedCount} 张';
    } else if (result.movedCount == 0) {
      message =
          '❌ 移入「$docsName」失败'
          '${result.errors.isNotEmpty ? '\n${result.errors.first}' : ''}';
    } else {
      message =
          '⚠️ 部分成功：${result.movedCount} 张已移入「$docsName」，'
          '${result.failedCount} 张失败';
    }
    final showDetails = result.errors.isNotEmpty && !result.cancelled;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
        action: showDetails
            ? SnackBarAction(
                label: '查看详情',
                textColor: Theme.of(context).colorScheme.inverseSurface,
                onPressed: () => _showDocsMoveErrors(context, result.errors),
              )
            : null,
      ),
    );
  }

  void _showDocsMoveErrors(BuildContext context, List<String> errors) {
    showIosDialog(
      context: context,
      builder: (context) => IosDialogShell(
        title: '移入错误详情',
        content: _buildErrorListContent(context, errors),
        actions: [
          IosDialogAction(
            label: '关闭',
            isDefault: true,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return const BaseEmptyState(
      icon: Icons.photo_outlined,
      message: '此相册为空',
    );
  }

  Widget _buildImageGrid(ThemeData theme) {
    return GridView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.all(4),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      ),
      itemCount: _images.length + (_isLoadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        // 显示加载更多指示器
        if (index == _images.length) {
          return Container(
            color: theme.colorScheme.surfaceContainerHighest,
            child: const Center(child: CircularProgressIndicator()),
          );
        }
        final image = _images[index];
        final isSelected = _selectedImages.contains(image);
        final thumbnail = _thumbnails[image.id];

        return GestureDetector(
          onTap: () => _isSelectMode
              ? _toggleImageSelection(image)
              : _previewImage(image),
          onLongPress: () {
            if (!_isSelectMode) {
              _enterSelectMode();
              _toggleImageSelection(image);
            }
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Container(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: isSelected
                        ? theme.colorScheme.primary
                        : Theme.of(context).colorScheme.surface.withValues(alpha: 0.0),
                    width: 2,
                  ),
                ),
                child: thumbnail != null
                    ? Image.memory(thumbnail, fit: BoxFit.cover)
                    : Container(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: const Center(child: CircularProgressIndicator()),
                      ),
              ),
              if (isSelected)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.check,
                      color: Theme.of(context).colorScheme.surface,
                      size: 16,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSelectBar(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        border: Border(top: BorderSide(color: theme.dividerColor, width: 1)),
      ),
      child: Row(
        children: [
          Text(
            '已选择 ${_selectedImages.length} 张图片',
            style: theme.textTheme.titleSmall,
          ),
          const Spacer(),
          TextButton.icon(
            onPressed: _selectedImages.isEmpty ? null : _selectAll,
            icon: Icon(Icons.select_all, size: 18),
            label: const Text('全选'),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _selectedImages.isEmpty ? null : _showDeleteConfirm,
            icon: Icon(Icons.delete_outline, size: 18),
            label: const Text('删除'),
            style: EmphasisButton.dangerEmphasis(context),
          ),
        ],
      ),
    );
  }

  void _toggleImageSelection(AssetEntity image) {
    setState(() {
      if (_selectedImages.contains(image)) {
        _selectedImages.remove(image);
      } else {
        _selectedImages.add(image);
      }
    });
  }

  void _enterSelectMode() {
    setState(() => _isSelectMode = true);
  }

  void _exitSelectMode() {
    setState(() {
      _isSelectMode = false;
      _selectedImages.clear();
    });
  }

  void _selectAll() {
    setState(() {
      _selectedImages.clear();
      _selectedImages.addAll(_images);
    });
  }

  void _showDeleteConfirm() {
    showIosDialog(
      context: context,
      builder: (context) => IosDialogShell(
        title: '确认删除',
        message: '确定要删除选中的 ${_selectedImages.length} 张图片吗？\n\n此操作不可恢复。',
        actions: [
          IosDialogAction(
            label: '取消',
            onPressed: () => Navigator.pop(context),
          ),
          IosDialogAction(
            label: '删除',
            isDestructive: true,
            isDefault: true,
            onPressed: () {
              Navigator.pop(context);
              _deleteImages();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _deleteImages() async {
    if (_selectedImages.isEmpty) return;

    // 显示加载对话框
    if (!mounted) return;
    showIosLoadingDialog(context, '正在删除 ${_selectedImages.length} 张图片...');

    int successCount = 0;
    int failCount = 0;
    bool canManageMedia = false;
    final List<String> errorMessages = [];

    try {
      // 用户已在自己的确认弹窗点了删除，此时才查系统媒体管理权限：
      // 未开启时系统删除确认照旧弹，删完提示一次「去开启」，点动作才跳设置。
      canManageMedia = await _galleryService.canManageMedia();
      final idsToDelete = _selectedImages.map((e) => e.id).toList();
      final result = await PhotoManager.editor.deleteWithIds(idsToDelete);

      successCount = result.length;
      failCount = _selectedImages.length - result.length;

      if (failCount > 0) {
        errorMessages.add('$failCount 张图片删除失败');
      }
    } catch (e) {
      debugPrint('批量删除图片失败: $e');
      failCount = _selectedImages.length;
      errorMessages.add('删除出错: $e');
    }

    if (mounted) {
      Navigator.pop(context); // 关闭加载对话框

      // 显示结果
      String message;
      if (failCount == 0) {
        message = '✅ 已删除 $successCount 张图片';
      } else {
        message = '⚠️ 部分成功：$successCount 张已删除，$failCount 张失败';
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 3),
          action: failCount > 0
              ? SnackBarAction(
                  label: '查看详情',
                  textColor: Theme.of(context).colorScheme.inverseSurface,
                  onPressed: () => _showDeleteErrors(context, errorMessages),
                )
              : null,
        ),
      );

      // 删除成功后提示一次：开启「媒体管理」可免掉系统删除确认。
      // 点通知的「去开启」才跳系统设置，不在确认后插新弹窗、不与系统 IntentSender 抢前台。
      if (successCount > 0 && !canManageMedia) {
        AppNotification.show(
          context,
          '开启「媒体管理」后删除不再弹系统确认',
          action: '去开启',
          onAction: () async {
            final launched = await _galleryService.requestManageMedia();
            if (!launched && mounted) {
              _toastManageUnsupported();
            }
          },
        );
      }

      // 重新加载当前相册
      if (_selectedAlbum != null) {
        await _loadImages(_selectedAlbum!, reset: true);
      }
    }

    _exitSelectMode();
  }

  void _toastManageUnsupported() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('需 Android 12 及以上才能开启媒体管理')),
    );
  }

  void _showDeleteErrors(BuildContext context, List<String> errors) {
    showIosDialog(
      context: context,
      builder: (context) => IosDialogShell(
        title: '删除错误详情',
        content: _buildErrorListContent(context, errors),
        actions: [
          IosDialogAction(
            label: '关闭',
            isDefault: true,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  /// 错误详情列表的通用内容区（删除/移动共用）。
  Widget _buildErrorListContent(BuildContext context, List<String> errors) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 320),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
        itemCount: errors.length,
        itemBuilder: (context, index) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              '• ${errors[index]}',
              style: theme.textTheme.bodySmall?.copyWith(height: 1.35),
            ),
          );
        },
      ),
    );
  }

  void _showMoveDialog() {
    showDialog(
      context: context,
      builder: (context) => _MoveImageDialog(
        albums: _albums,
        currentAlbum: _selectedAlbum,
        onMove: (targetAlbum) => _moveImages(targetAlbum),
      ),
    );
  }

  Future<void> _moveImages(AssetPathEntity targetAlbum) async {
    Navigator.pop(context);

    // 显示加载对话框
    if (!mounted) return;
    showIosLoadingDialog(
      context,
      '正在移动 ${_selectedImages.length} 张图片...\n目标：${targetAlbum.name}',
    );

    int successCount = 0;
    int failCount = 0;
    final List<String> errorMessages = [];

    try {
      // 逐个移动图片
      for (final image in _selectedImages) {
        try {
          debugPrint('开始移动图片: ${image.title} 到 ${targetAlbum.name}');

          // 获取原图数据并保存到目标相册
          final bytes = await image.originBytes;
          if (bytes == null) {
            debugPrint('无法读取图片数据: ${image.title}');
            failCount++;
            errorMessages.add('${image.title}: 无法读取图片数据');
            continue;
          }

          final title =
              image.title ?? 'image_${DateTime.now().millisecondsSinceEpoch}';

          // 保存图片到系统图库（会进入"最近添加"）
          final result = await PhotoManager.editor.saveImage(
            bytes,
            title: title,
            filename: title,
          );

          // ignore: unnecessary_null_comparison, dead_code
          if (result == null) {
            debugPrint('保存图片失败: ${image.title}');
            failCount++;
            errorMessages.add('${image.title}: 保存失败');
            continue;
          }

          debugPrint('图片已保存到图库: ${result.id}, 尝试添加到相册...');

          // 将图片添加到目标相册
          await PhotoManager.editor.copyAssetToPath(
            asset: result,
            pathEntity: targetAlbum,
          );

          // 删除原图
          await PhotoManager.editor.deleteWithIds([image.id]);

          successCount++;
          debugPrint('成功移动图片: ${image.title}');
        } catch (e) {
          debugPrint('移动单张图片失败: $e');
          failCount++;
          errorMessages.add('${image.title}: ${e.toString()}');
        }
      }
    } catch (e) {
      debugPrint('批量移动图片失败: $e');
    }

    if (mounted) {
      Navigator.pop(context); // 关闭加载对话框

      // 显示结果
      String message;
      if (failCount == 0) {
        message = '✅ 成功移动 $successCount 张图片到 ${targetAlbum.name}';
      } else if (successCount == 0) {
        message = '❌ 移动失败';
        if (errorMessages.isNotEmpty) {
          message += '\n${errorMessages.first}';
        }
      } else {
        message = '⚠️ 部分成功：$successCount 张成功，$failCount 张失败';
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 3),
          action: failCount > 0
              ? SnackBarAction(
                  label: '查看详情',
                  textColor: Theme.of(context).colorScheme.inverseSurface,
                  onPressed: () => _showMoveErrors(context, errorMessages),
                )
              : null,
        ),
      );

      // 重新加载当前相册
      if (_selectedAlbum != null) {
        await _loadImages(_selectedAlbum!, reset: true);
      }
    }

    _exitSelectMode();
  }

  void _showMoveErrors(BuildContext context, List<String> errors) {
    showIosDialog(
      context: context,
      builder: (context) => IosDialogShell(
        title: '移动错误详情',
        content: _buildErrorListContent(context, errors),
        actions: [
          IosDialogAction(
            label: '关闭',
            isDefault: true,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  void _previewImage(AssetEntity image) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => _ImagePreviewPage(image: image)),
    );
  }
}

/// 移动图片对话框
class _MoveImageDialog extends StatefulWidget {
  final List<AssetPathEntity> albums;
  final AssetPathEntity? currentAlbum;
  final Future<void> Function(AssetPathEntity) onMove;

  const _MoveImageDialog({
    required this.albums,
    required this.currentAlbum,
    required this.onMove,
  });

  @override
  State<_MoveImageDialog> createState() => _MoveImageDialogState();
}

class _MoveImageDialogState extends State<_MoveImageDialog> {
  AssetPathEntity? _selectedAlbum;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return IosDialogShell(
      title: '移动到...',
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320),
        child: ListView.separated(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: widget.albums.length,
          separatorBuilder: (context, index) => Container(
            height: 0.6,
            margin: const EdgeInsets.only(left: 52),
            color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
          ),
          itemBuilder: (context, index) {
            final album = widget.albums[index];
            final isCurrent = widget.currentAlbum?.id == album.id;
            final isSelected = _selectedAlbum?.id == album.id;

            return InkWell(
              onTap: () => setState(() => _selectedAlbum = album),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.folder_outlined,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        album.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 15,
                          fontWeight: isSelected
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (isCurrent)
                      Text(
                        '当前',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      )
                    else if (isSelected)
                      Icon(
                        Icons.check,
                        size: 18,
                        color: theme.colorScheme.primary,
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
      actions: [
        IosDialogAction(
          label: '取消',
          onPressed: () => Navigator.pop(context),
        ),
        IosDialogAction(
          label: '移动',
          isDefault: true,
          onPressed:
              _selectedAlbum != null && _selectedAlbum != widget.currentAlbum
              ? () => widget.onMove(_selectedAlbum!)
              : null,
        ),
      ],
    );
  }
}

/// 图片预览页面（显示元信息）
class _ImagePreviewPage extends StatefulWidget {
  final AssetEntity image;

  const _ImagePreviewPage({required this.image});

  @override
  State<_ImagePreviewPage> createState() => _ImagePreviewPageState();
}

class _ImagePreviewPageState extends State<_ImagePreviewPage> {
  Uint8List? _imageData;

  @override
  void initState() {
    super.initState();
    _loadImageData();
  }

  Future<void> _loadImageData() async {
    final data = await widget.image.originBytes;
    setState(() {
      _imageData = data;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final image = widget.image;

    return Scaffold(
      appBar: AppBar(
        title: const Text('图片详情'),
        actions: [
          IconButton(
            icon: Icon(Icons.info_outline),
            onPressed: () => _showMetadataSheet(context, theme, image),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: _imageData != null
                  ? Image.memory(_imageData!, fit: BoxFit.contain)
                  : const CircularProgressIndicator(),
            ),
          ),
          _buildBasicInfo(theme, image),
        ],
      ),
    );
  }

  Widget _buildBasicInfo(ThemeData theme, AssetEntity image) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            image.title ?? '未知',
            style: theme.textTheme.titleMedium,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _buildInfoChip(
                theme,
                Icons.photo_size_select_large,
                '${image.width}×${image.height}',
              ),
              _buildInfoChip(
                theme,
                Icons.access_time,
                _formatDate(image.createDateTime),
              ),
              if (image.latitude != null && image.longitude != null)
                _buildInfoChip(
                  theme,
                  Icons.location_on,
                  '${image.latitude!.toStringAsFixed(4)}, ${image.longitude!.toStringAsFixed(4)}',
                ),
              _buildInfoChip(theme, Icons.image, image.mimeType ?? 'image'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInfoChip(ThemeData theme, IconData icon, String label) {
    return Chip(
      avatar: Icon(icon, size: 16),
      label: Text(label, style: theme.textTheme.bodySmall),
      visualDensity: VisualDensity.compact,
    );
  }

  void _showMetadataSheet(
    BuildContext context,
    ThemeData theme,
    AssetEntity image,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (context, scrollController) => Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              Container(
                margin: const EdgeInsets.symmetric(vertical: 12),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.4,
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline),
                    const SizedBox(width: 8),
                    Text('图片元信息', style: theme.textTheme.titleMedium),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.all(16),
                  children: [
                    _buildMetadataSection('基本信息', [
                      _buildMetadataItem('文件名', image.title ?? '未知'),
                      _buildMetadataItem('ID', image.id),
                      _buildMetadataItem('类型', image.type.toString()),
                      _buildMetadataItem('MIME', image.mimeType ?? '未知'),
                      _buildMetadataItem('宽度', '${image.width} px'),
                      _buildMetadataItem('高度', '${image.height} px'),
                      _buildMetadataItem('方向', '${image.orientation}°'),
                    ]),
                    const SizedBox(height: 16),
                    _buildMetadataSection('时间信息', [
                      _buildMetadataItem(
                        '创建时间',
                        _formatDate(image.createDateTime),
                      ),
                      _buildMetadataItem(
                        '修改时间',
                        _formatDate(image.modifiedDateTime),
                      ),
                    ]),
                    const SizedBox(height: 16),
                    _buildMetadataSection('地理信息', [
                      _buildMetadataItem(
                        '纬度',
                        image.latitude?.toStringAsFixed(8) ?? '无',
                      ),
                      _buildMetadataItem(
                        '经度',
                        image.longitude?.toStringAsFixed(8) ?? '无',
                      ),
                    ]),
                    const SizedBox(height: 16),
                    _buildMetadataSection('相册信息', [
                      _buildMetadataItem('相对路径', image.relativePath ?? '未知'),
                      _buildMetadataItem(
                        '视频时长',
                        image.type == AssetType.video
                            ? '${image.duration} ms'
                            : '不适用',
                      ),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMetadataSection(String title, List<Widget> children) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        ...children,
      ],
    );
  }

  Widget _buildMetadataItem(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              label,
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(fontSize: 13),
              overflow: TextOverflow.ellipsis,
              maxLines: 3,
            ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} '
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }
}
