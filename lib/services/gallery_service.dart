import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

/// 「移入证件文件」的结果汇总。
class DocsMoveResult {
  const DocsMoveResult({
    required this.movedCount,
    required this.failedCount,
    this.errors = const [],
    this.cancelled = false,
    this.album,
  });

  /// 已移入分组的张数（iOS 上是已加入相册的张数）。
  final int movedCount;

  /// 失败 / 未生效的张数。
  final int failedCount;

  /// 逐张错误说明（用于「查看详情」）。
  final List<String> errors;

  /// 用户在系统授权弹窗里取消了操作。
  final bool cancelled;

  /// 移动后解析到的分组相册实体（Android 上首次移入后才会出现）。
  final AssetPathEntity? album;

  bool get allMoved => failedCount == 0 && movedCount > 0;

  bool get hasMoved => movedCount > 0;
}

/// 图库管理服务
/// 负责访问和管理设备图库
class GalleryService {
  /// 「证件文件」自动分组的相册名。
  ///
  /// 用于收纳拍照的文件、证件、办公资料，与生活照片分开管理。
  static const String docsGroupName = '证件文件';

  /// Android 上「证件文件」分组对应的 MediaStore 相对目录。
  ///
  /// Android 的相册是按目录划分的 bucket，没有文件的空目录不会出现在相册
  /// 列表里；第一次移入时用这个相对路径保存/移动图片，目录与相册随之自动生成。
  static const String docsGroupRelativePath = 'Pictures/证件文件';

  /// 申请 / 查询相册权限，返回原始 [PermissionState]。
  ///
  /// 只申请**图片**读权限：`RequestType.image` + `mediaLocation: false`，
  /// 不借机要视频和地理位置（Android 13+ 对应 READ_MEDIA_IMAGES）。
  /// 「有限访问」（iOS limited / Android 部分授权）也算有权限，否则
  /// 用户只授权几张图时会看到空白页却不知道原因。
  Future<PermissionState?> ensurePermission({bool request = true}) async {
    if (kIsWeb) return null;
    try {
      return request
          ? await PhotoManager.requestPermissionExtend(
              requestOption: const PermissionRequestOption(
                androidPermission: AndroidPermission(
                  type: RequestType.image,
                  mediaLocation: false,
                ),
              ),
            )
          : await PhotoManager.getPermissionState(
              requestOption: const PermissionRequestOption(
                androidPermission: AndroidPermission(
                  type: RequestType.image,
                  mediaLocation: false,
                ),
              ),
            );
    } catch (e) {
      debugPrint('请求权限失败: $e');
      return null;
    }
  }

  /// 检查并请求图库权限（含有限访问）。
  Future<bool> checkPermission() async {
    final state = await ensurePermission();
    return state?.hasAccess ?? false;
  }

  /// Android 12+ 的「媒体管理」特殊权限是否已开启。
  ///
  /// 开启后 photo_manager 的 deleteWithIds 不再弹系统删除确认（MediaStore
  /// createDeleteRequest），我们自己的一次确认照旧保留。iOS / Android 11 及以下
  /// 恒为 false —— 那两个平台的系统确认绕不开。
  Future<bool> canManageMedia() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return await PhotoManager.canManageMedia();
    } catch (e) {
      debugPrint('查询媒体管理权限失败: $e');
      return false;
    }
  }

  /// 跳到系统「特殊应用权限 → 媒体管理」开关页。
  ///
  /// 系统没有回调，调用方在用户返回后重新 [canManageMedia] 查询。
  /// 仅在 Android 且确实未授予时由用户主动触发（删除完成后的「去开启」通知）。
  Future<bool> requestManageMedia() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return await PhotoManager.requestManageMedia();
    } catch (e) {
      debugPrint('打开媒体管理设置失败: $e');
      return false;
    }
  }

  /// 跳到系统设置页（权限被永久拒绝时唯一的出路）。
  Future<void> openSettings() async {
    try {
      await PhotoManager.openSetting();
    } catch (e) {
      debugPrint('打开系统设置失败: $e');
    }
  }

  /// 获取所有相册/文件夹
  Future<List<AssetPathEntity>> getAlbums({
    RequestType type = RequestType.image,
  }) async {
    try {
      final List<AssetPathEntity> albums = await PhotoManager.getAssetPathList(
        type: type,
      );
      return albums;
    } catch (e) {
      debugPrint('获取相册失败: $e');
      return [];
    }
  }

  /// 获取指定相册中的图片
  Future<List<AssetEntity>> getAssets({
    required AssetPathEntity album,
    int page = 0,
    int pageSize = 60,
  }) async {
    try {
      final assets = await album.getAssetListRange(
        start: page * pageSize,
        end: (page + 1) * pageSize,
      );
      return assets;
    } catch (e) {
      debugPrint('获取图片失败: $e');
      return [];
    }
  }

  /// 取最新的 [limit] 张图片（全局相册，按创建时间倒序）。
  ///
  /// 之前用的是「`getAssetPathList()` 的第一个相册 + `getAssetListRange`」，
  /// 有两个坑：
  /// 1. 第一个相册不一定是「最近项目 / 相机胶卷」，某些机型会先返回
  ///    Screenshots 或某个自建相册，于是"最新 X 张"拿到的是一堆旧图；
  /// 2. 相册自身的排序取决于系统设置，不保证倒序。
  /// 现在显式用 `onlyAll: true` 拿全局相册，并显式下发 createDate 倒序的
  /// [FilterOptionGroup]，本地再排一次序兜底（某些 ROM 忽略 filterOption）。
  Future<List<AssetEntity>> getLatestImages({required int limit}) async {
    if (limit <= 0) return const [];
    try {
      final filter = FilterOptionGroup(
        orders: const [OrderOption(type: OrderOptionType.createDate, asc: false)],
      );
      var albums = await PhotoManager.getAssetPathList(
        type: RequestType.image,
        onlyAll: true,
        filterOption: filter,
      );
      if (albums.isEmpty) {
        // 极少数 ROM 不支持 onlyAll，退回完整列表（依旧靠下方 sort 兜底）
        albums = await PhotoManager.getAssetPathList(
          type: RequestType.image,
          filterOption: filter,
        );
      }
      if (albums.isEmpty) return const [];

      final latest = await albums.first.getAssetListPaged(page: 0, size: limit);
      final sorted = [...latest]
        ..sort((a, b) => b.createDateTime.compareTo(a.createDateTime));
      return sorted.length > limit ? sorted.sublist(0, limit) : sorted;
    } catch (e) {
      debugPrint('获取最新图片失败: $e');
      return [];
    }
  }

  /// 获取所有图片（跨相册，最新的在前）。
  ///
  /// 保留旧签名给既有调用方；[page] > 0 时才走分页向后取。
  Future<List<AssetEntity>> getAllAssets({
    int page = 0,
    int pageSize = 100,
  }) async {
    if (page == 0) return getLatestImages(limit: pageSize);
    try {
      final albums = await PhotoManager.getAssetPathList(
        type: RequestType.image,
        onlyAll: true,
        filterOption: FilterOptionGroup(
          orders: const [OrderOption(type: OrderOptionType.createDate, asc: false)],
        ),
      );
      if (albums.isEmpty) return [];
      return await albums.first.getAssetListPaged(page: page, size: pageSize);
    } catch (e) {
      debugPrint('获取所有图片失败: $e');
      return [];
    }
  }

  /// 获取图片缩略图数据
  Future<Uint8List?> getThumbnail(AssetEntity asset, {int size = 200}) async {
    try {
      final thumb = await asset.thumbnailDataWithSize(
        const ThumbnailSize(200, 200),
        quality: 80,
      );
      return thumb;
    } catch (e) {
      debugPrint('获取缩略图失败: $e');
      return null;
    }
  }

  /// 获取图片原始文件
  Future<File?> getImageFile(AssetEntity asset) async {
    try {
      final file = await asset.file;
      return file;
    } catch (e) {
      debugPrint('获取图片文件失败: $e');
      return null;
    }
  }

  /// 获取图片元数据
  Future<AssetEntity?> getAssetById(String id) async {
    try {
      final asset = await AssetEntity.fromId(id);
      return asset;
    } catch (e) {
      debugPrint('获取图片元数据失败: $e');
      return null;
    }
  }

  /// 获取指定相册的图片数量
  Future<int> getAssetCount(AssetPathEntity album) async {
    try {
      return await album.assetCountAsync;
    } catch (e) {
      debugPrint('获取图片数量失败: $e');
      return 0;
    }
  }

  /// 清除缓存
  Future<void> clearCache() async {
    try {
      await PhotoManager.clearFileCache();
    } catch (e) {
      debugPrint('清除缓存失败: $e');
    }
  }

  /// 复制图片到指定相册
  /// 通过读取原图数据后保存到目标相册实现
  Future<bool> copyImageToAlbum({
    required AssetEntity sourceImage,
    required AssetPathEntity targetAlbum,
  }) async {
    try {
      // 获取原图数据
      final bytes = await sourceImage.originBytes;
      if (bytes == null) {
        debugPrint('无法读取图片数据');
        return false;
      }

      // 获取原图标题
      final title =
          sourceImage.title ?? 'image_${DateTime.now().millisecondsSinceEpoch}';

      // 保存到目标相册
      final result = await PhotoManager.editor.saveImage(
        bytes,
        title: title,
        filename: title,
      );

      // 将图片添加到目标相册
      // ignore: unnecessary_null_comparison
      if (result != null) {
        // 检查是否需要将图片添加到指定相册
        // saveImage 默认保存到"最近添加"，需要额外处理
        await PhotoManager.editor.copyAssetToPath(
          asset: result,
          pathEntity: targetAlbum,
        );
      }

      // ignore: unnecessary_null_comparison
      return result != null;
    } catch (e) {
      debugPrint('复制图片失败: $e');
      return false;
    }
  }

  /// 移动图片到指定相册（复制后删除原图）
  Future<bool> moveImageToAlbum({
    required AssetEntity sourceImage,
    required AssetPathEntity targetAlbum,
  }) async {
    try {
      // 先复制到目标相册
      final copied = await copyImageToAlbum(
        sourceImage: sourceImage,
        targetAlbum: targetAlbum,
      );

      if (copied) {
        // 删除原图
        await deleteAsset(sourceImage);
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('移动图片失败: $e');
      return false;
    }
  }

  /// 删除图片
  Future<bool> deleteAsset(AssetEntity asset) async {
    final deleted = await deleteAssets([asset.id]);
    return deleted.contains(asset.id);
  }

  /// 批量删除图片，返回系统确认真正删掉的 id。
  ///
  /// Android 12+ 若已开启「媒体管理」（MANAGE_MEDIA）则不弹系统确认；未开启时
  /// 系统仍会弹一次确认，用户点取消时返回空列表 —— 调用方必须按返回值处理，
  /// 不能假定成功。Android 11 及以下 / iOS 的系统确认无法绕过。
  Future<List<String>> deleteAssets(List<String> ids) async {
    if (ids.isEmpty) return const [];
    try {
      return await PhotoManager.editor.deleteWithIds(ids);
    } catch (e) {
      debugPrint('删除图片失败: $e');
      return const [];
    }
  }

  /// 保存图片（从文件路径）
  Future<AssetEntity?> saveImage(String imagePath) async {
    try {
      final file = File(imagePath);
      if (!await file.exists()) return null;

      final bytes = await file.readAsBytes();
      final filename = imagePath.split('/').last;

      final entity = await PhotoManager.editor.saveImage(
        bytes,
        title: filename,
        filename: filename,
      );
      return entity;
    } catch (e) {
      debugPrint('保存图片失败: $e');
      return null;
    }
  }

  // ── 证件文件自动分组 ──────────────────────────────────────────────

  /// 判断 [album] 是否就是「证件文件」分组（跳过「全部照片」智能相册）。
  bool isDocsGroup(AssetPathEntity album) =>
      !album.isAll && album.name.trim() == docsGroupName;

  /// 在相册列表里找「证件文件」分组。
  AssetPathEntity? findDocsGroup(List<AssetPathEntity> albums) {
    for (final album in albums) {
      if (isDocsGroup(album)) return album;
    }
    return null;
  }

  /// 确保「证件文件」分组存在，并返回相册列表里的实例。
  ///
  /// - 已存在：直接返回；
  /// - iOS / macOS：系统相册能建空相册，这里立即 `createAlbum` 自动生成；
  /// - Android / 其它平台：MediaStore 没有「空相册」，等第一张图移入时目录
  ///   随图片一起生成（见 [moveToDocsGroup]），这里返回 null。
  Future<AssetPathEntity?> ensureDocsGroup({
    List<AssetPathEntity>? albums,
  }) async {
    if (kIsWeb) return null;
    final current = albums ?? await getAlbums();
    final existing = findDocsGroup(current);
    if (existing != null) return existing;
    if (!Platform.isIOS && !Platform.isMacOS) return null;
    try {
      final created = await PhotoManager.editor.darwin.createAlbum(
        docsGroupName,
      );
      if (created == null) return null;
      // 重新拉相册列表按 id 对齐：AssetPathEntity 没重写 ==，
      // 当前选中项 / 下拉框必须用列表里的同一个实例。
      final refreshed = await getAlbums();
      for (final album in refreshed) {
        if (album.id == created.id) return album;
      }
      return findDocsGroup(refreshed) ?? created;
    } catch (e) {
      debugPrint('自动创建「$docsGroupName」分组失败: $e');
      return null;
    }
  }

  /// 规范化 Android 相册相对目录：统一 `/`、合并重复 `/`、去掉首尾 `/`。
  String normalizeDocsRelativePath(String raw) {
    final unified = raw
        .trim()
        .replaceAll('\\', '/')
        .replaceAll(RegExp(r'/+'), '/');
    var start = 0;
    var end = unified.length;
    while (start < end && unified.codeUnitAt(start) == 0x2F) {
      start++;
    }
    while (end > start && unified.codeUnitAt(end - 1) == 0x2F) {
      end--;
    }
    if (start >= end) return docsGroupRelativePath;
    return unified.substring(start, end);
  }

  /// 计算 Android 上证件分组的相对目录：优先沿用已有分组自己的目录，
  /// 没有时用默认的 `Pictures/证件文件`。
  Future<String> docsTargetRelativePath(AssetPathEntity? album) async {
    if (album != null) {
      try {
        final path = await album.relativePathAsync;
        if (path != null && path.trim().isNotEmpty) {
          return normalizeDocsRelativePath(path);
        }
      } catch (e) {
        debugPrint('读取证件分组目录失败，使用默认目录: $e');
      }
    }
    return docsGroupRelativePath;
  }

  /// 把一批图片移入「证件文件」分组，返回逐项结果。
  ///
  /// 这是「移动 / 归组」而不是「复制」：
  /// - iOS / macOS：系统相册是逻辑分组，`copyAssetToPath` 把原图加入分组
  ///   （同一张资产的一份引用，不占额外空间、不删原图）；分组不存在时先建。
  /// - Android 11+（API 30+）：`moveAssetsToPath` 整批走一次系统授权，改
  ///   RELATIVE_PATH 把原文件挪进 `Pictures/证件文件`（目录不存在时 MediaStore
  ///   自动创建，bucket 随之出现），不复制、不删文件。
  /// - Android 10（API 29）：没有批量授权接口，退回 `saveImage(relativePath:
  ///   ...)` 写入分组目录 + 一次批量删原图。
  /// - Android 9 及以下：已有分组时 `moveAssetToAnother` 改名移动；否则提示
  ///   先在系统相册里手动建一个「证件文件」相册。
  ///
  /// [onProgress] 回调 (已完成, 总数)，用于进度提示。
  Future<DocsMoveResult> moveToDocsGroup(
    List<AssetEntity> images, {
    AssetPathEntity? album,
    void Function(int done, int total)? onProgress,
  }) async {
    if (images.isEmpty) {
      return DocsMoveResult(movedCount: 0, failedCount: 0, album: album);
    }
    if (kIsWeb) {
      return DocsMoveResult(
        movedCount: 0,
        failedCount: images.length,
        errors: const ['当前平台不支持移动图库图片'],
        album: album,
      );
    }
    if (Platform.isIOS || Platform.isMacOS) {
      return _moveToDocsGroupDarwin(images, album, onProgress);
    }
    if (Platform.isAndroid) {
      return _moveToDocsGroupAndroid(images, album, onProgress);
    }
    return DocsMoveResult(
      movedCount: 0,
      failedCount: images.length,
      errors: const ['当前平台不支持移动图库图片'],
      album: album,
    );
  }

  Future<DocsMoveResult> _moveToDocsGroupDarwin(
    List<AssetEntity> images,
    AssetPathEntity? album,
    void Function(int done, int total)? onProgress,
  ) async {
    var target = album;
    if (target == null) {
      try {
        target = await PhotoManager.editor.darwin.createAlbum(docsGroupName);
      } catch (e) {
        debugPrint('创建「$docsGroupName」相册失败: $e');
      }
    }
    if (target == null) {
      return DocsMoveResult(
        movedCount: 0,
        failedCount: images.length,
        errors: ['无法创建「$docsGroupName」相册'],
        album: album,
      );
    }
    final resolvedTarget = target;
    final errors = <String>[];
    var moved = 0;
    for (var i = 0; i < images.length; i++) {
      final image = images[i];
      try {
        // iOS 上这是把原图加入分组（同一张资产的引用），不复制文件、不删原图
        await PhotoManager.editor.copyAssetToPath(
          asset: image,
          pathEntity: resolvedTarget,
        );
        moved++;
      } catch (e) {
        debugPrint('移入证件分组失败(${image.id}): $e');
        errors.add('${image.title ?? image.id}: $e');
      }
      onProgress?.call(i + 1, images.length);
    }
    return DocsMoveResult(
      movedCount: moved,
      failedCount: errors.length,
      errors: errors,
      album: resolvedTarget,
    );
  }

  Future<int> _androidSdkInt() async {
    try {
      return int.tryParse(await PhotoManager.systemVersion()) ?? 0;
    } catch (e) {
      debugPrint('读取 Android SDK 版本失败: $e');
      return 0;
    }
  }

  Future<DocsMoveResult> _moveToDocsGroupAndroid(
    List<AssetEntity> images,
    AssetPathEntity? album,
    void Function(int done, int total)? onProgress,
  ) async {
    final targetPath = await docsTargetRelativePath(album);
    final normalizedTarget = normalizeDocsRelativePath(targetPath).toLowerCase();

    // 已在分组目录里的图片直接算完成（避免重复保存/复制）
    final pending = <AssetEntity>[];
    var alreadyInGroup = 0;
    for (final image in images) {
      final rel = image.relativePath;
      if (rel != null &&
          normalizeDocsRelativePath(rel).toLowerCase() == normalizedTarget) {
        alreadyInGroup++;
      } else {
        pending.add(image);
      }
    }
    if (pending.isEmpty) {
      onProgress?.call(images.length, images.length);
      return DocsMoveResult(
        movedCount: alreadyInGroup,
        failedCount: 0,
        album: album,
      );
    }

    final sdkInt = await _androidSdkInt();

    // Android 11+：批量真移动（一次系统授权，不复制、不删文件）
    if (sdkInt == 0 || sdkInt >= 30) {
      try {
        final ok = await PhotoManager.editor.android.moveAssetsToPath(
          entities: pending,
          targetPath: targetPath,
        );
        onProgress?.call(images.length, images.length);
        if (ok) {
          final resolved = await _resolveDocsAlbum(album);
          return DocsMoveResult(
            movedCount: alreadyInGroup + pending.length,
            failedCount: 0,
            album: resolved,
          );
        }
        // 用户取消系统授权（或 MediaStore 未接受任何一张）：保持原位，不自动重试
        return DocsMoveResult(
          movedCount: alreadyInGroup,
          failedCount: pending.length,
          errors: const ['系统未授权本次移动，图片仍在原位'],
          cancelled: true,
          album: album,
        );
      } catch (e) {
        debugPrint('Android 批量移入证件分组失败，尝试逐张兜底: $e');
      }
    }

    // Android 9 及以下：有既有分组时逐张改名移动（真移动）
    if (sdkInt > 0 && sdkInt < 29 && album != null) {
      return _moveToDocsGroupAndroidByRename(
        pending,
        album,
        alreadyInGroup: alreadyInGroup,
        totalCount: images.length,
        onProgress: onProgress,
      );
    }

    // Android 10（或批量接口异常 / 读不到系统版本）：写入分组目录 + 批量删原图兜底
    if (sdkInt == 0 || sdkInt >= 29 || album != null) {
      return _moveToDocsGroupAndroidBySaveDelete(
        pending,
        album,
        targetPath: targetPath,
        alreadyInGroup: alreadyInGroup,
        totalCount: images.length,
        onProgress: onProgress,
      );
    }

    return DocsMoveResult(
      movedCount: alreadyInGroup,
      failedCount: pending.length,
      errors: ['Android 9 及以下无法自动创建分组，请先在系统相册里创建「$docsGroupName」相册'],
      album: album,
    );
  }

  Future<DocsMoveResult> _moveToDocsGroupAndroidByRename(
    List<AssetEntity> images,
    AssetPathEntity album, {
    required int alreadyInGroup,
    required int totalCount,
    void Function(int done, int total)? onProgress,
  }) async {
    final errors = <String>[];
    var moved = 0;
    var done = alreadyInGroup;
    for (final image in images) {
      try {
        final ok = await PhotoManager.editor.android.moveAssetToAnother(
          entity: image,
          target: album,
        );
        if (ok) {
          moved++;
        } else {
          errors.add('${image.title ?? image.id}: 移动失败');
        }
      } catch (e) {
        debugPrint('改名移动图片到证件分组失败(${image.id}): $e');
        errors.add('${image.title ?? image.id}: $e');
      }
      done++;
      onProgress?.call(done, totalCount);
    }
    return DocsMoveResult(
      movedCount: alreadyInGroup + moved,
      failedCount: images.length - moved,
      errors: errors,
      album: album,
    );
  }

  Future<DocsMoveResult> _moveToDocsGroupAndroidBySaveDelete(
    List<AssetEntity> images,
    AssetPathEntity? album, {
    required String targetPath,
    required int alreadyInGroup,
    required int totalCount,
    void Function(int done, int total)? onProgress,
  }) async {
    final errors = <String>[];
    final savedPairs = <({AssetEntity source, AssetEntity saved})>[];
    var done = alreadyInGroup;
    for (final image in images) {
      try {
        final bytes = await image.originBytes;
        if (bytes == null) {
          errors.add('${image.title ?? image.id}: 无法读取图片数据');
        } else {
          final title =
              image.title ?? 'image_${DateTime.now().millisecondsSinceEpoch}';
          final saved = await PhotoManager.editor.saveImage(
            bytes,
            title: title,
            filename: title,
            relativePath: targetPath,
            creationDate: image.createDateTime,
          );
          savedPairs.add((source: image, saved: saved));
        }
      } catch (e) {
        debugPrint('保存到证件分组失败(${image.id}): $e');
        errors.add('${image.title ?? image.id}: $e');
      }
      done++;
      onProgress?.call(done, totalCount);
    }

    var moved = 0;
    if (savedPairs.isNotEmpty) {
      var deleted = const <String>[];
      try {
        // 一次批量删除原图（系统只弹一次确认），代替逐张删
        deleted = await PhotoManager.editor.deleteWithIds(
          savedPairs.map((pair) => pair.source.id).toList(growable: false),
        );
      } catch (e) {
        debugPrint('删除原图失败: $e');
      }
      final deletedIds = deleted.toSet();
      for (final pair in savedPairs) {
        if (deletedIds.contains(pair.source.id)) {
          moved++;
        } else {
          errors.add('${pair.source.title ?? pair.source.id}: 原图未删除（分组内已保存副本）');
        }
      }
    }
    final movedTotal = alreadyInGroup + moved;
    final resolved = movedTotal > 0 ? await _resolveDocsAlbum(album) : album;
    return DocsMoveResult(
      movedCount: movedTotal,
      failedCount: totalCount - movedTotal,
      errors: errors,
      album: resolved,
    );
  }

  /// 移动完成后重新拉相册列表，按名字或 id 找到分组的新实例。
  Future<AssetPathEntity?> _resolveDocsAlbum(AssetPathEntity? album) async {
    final albums = await getAlbums();
    final found = findDocsGroup(albums);
    if (found != null) return found;
    if (album != null) {
      for (final item in albums) {
        if (item.id == album.id) return item;
      }
    }
    return album;
  }
}
