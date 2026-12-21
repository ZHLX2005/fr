import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_manager/photo_manager.dart';
import 'package:xiaodouzi_fr/services/gallery_service.dart';

/// 1x1 透明 PNG：给 widget 测试当缩略图，避免 `Image.memory` 走占位转圈。
final Uint8List kTestTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==',
);

AssetEntity makeTestAsset(String id, DateTime created, {String? title}) {
  return AssetEntity(
    id: id,
    typeInt: 0,
    width: 100,
    height: 100,
    title: title ?? '$id.jpg',
    createDateSecond: created.millisecondsSinceEpoch ~/ 1000,
  );
}

/// 可注入的测试图库服务：不走平台通道，在内存里模拟相册与图片。
class FakeGalleryService extends GalleryService {
  FakeGalleryService({
    List<AssetEntity>? allAssets,
    List<AssetPathEntity>? albums,
  }) : allAssets = allAssets ?? <AssetEntity>[],
       albums = albums ?? <AssetPathEntity>[];

  List<AssetEntity> allAssets;
  List<AssetPathEntity> albums;

  int getAlbumsCalls = 0;
  int moveCalls = 0;
  List<AssetEntity>? lastMoved;
  AssetPathEntity? lastMoveAlbum;
  DocsMoveResult Function(List<AssetEntity> images, AssetPathEntity? album)?
  moveHandler;

  @override
  Future<bool> checkPermission() async => true;

  @override
  Future<List<AssetPathEntity>> getAlbums({
    RequestType type = RequestType.image,
  }) async {
    getAlbumsCalls++;
    return List<AssetPathEntity>.of(albums);
  }

  @override
  Future<AssetPathEntity?> ensureDocsGroup({
    List<AssetPathEntity>? albums,
  }) async {
    return findDocsGroup(albums ?? this.albums);
  }

  @override
  Future<List<AssetEntity>> getAssets({
    required AssetPathEntity album,
    int page = 0,
    int pageSize = 60,
  }) async {
    if (page > 0) return const <AssetEntity>[];
    return allAssets.take(pageSize).toList();
  }

  @override
  Future<List<AssetEntity>> getAllAssets({
    int page = 0,
    int pageSize = 100,
  }) async {
    if (page > 0) return const <AssetEntity>[];
    return allAssets.take(pageSize).toList();
  }

  @override
  Future<Uint8List?> getThumbnail(AssetEntity asset, {int size = 200}) async =>
      kTestTinyPng;

  @override
  Future<int> getAssetCount(AssetPathEntity album) async => allAssets.length;

  @override
  Future<DocsMoveResult> moveToDocsGroup(
    List<AssetEntity> images, {
    AssetPathEntity? album,
    void Function(int done, int total)? onProgress,
  }) async {
    moveCalls++;
    lastMoved = List<AssetEntity>.of(images);
    lastMoveAlbum = album;
    onProgress?.call(images.length, images.length);
    final handler = moveHandler;
    if (handler != null) return handler(images, album);
    var docs = findDocsGroup(albums);
    if (docs == null) {
      docs = AssetPathEntity(
        id: 'docs-group',
        name: GalleryService.docsGroupName,
      );
      albums = <AssetPathEntity>[...albums, docs];
    }
    return DocsMoveResult(
      movedCount: images.length,
      failedCount: 0,
      album: docs,
    );
  }
}
