// test/core/game_kit/emoji/emoji_bundle_test.dart
//
// EmojiBundle.forGame 的匿名公开读契约回归（任务 #158）。
//
// 背景：#158 的根因在 ve 管理后台——「表情包」tab 只走 RBAC 鉴权读，未登录时
// 面板显示「还没有表情」，被判定成「表情包未接入 ve 表情包系统」。fr 客户端侧
// 一直是匿名读 `/api/v1/kv/public/emoji_<scope>:index?groupId=190`（common + game
// 两个作用域，game 覆盖 common 同 id），本测试把这条契约钉死：
//   · 只打 public 端点、绝不带 Authorization 头；
//   · 12 个 draw-guess-lua 表情全部进 bundle.byId；
//   · game 作用域缺失（404）时静默回退 common，不抛。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:xiaodouzi_fr/core/game_kit/emoji/emoji_bundle.dart';
import 'package:xiaodouzi_fr/core/game_kit/skin/public_kv_reader.dart';

/// KV `emoji_draw-guess-lua:index` 线上 12 个 id（version=5）。
const List<String> kGameIds = [
  'douzi-angry',
  'douzi-cool',
  'douzi-cry',
  'douzi-fight',
  'douzi-hello',
  'douzi-hmm',
  'douzi-laugh',
  'douzi-shock',
  'douzi-shy',
  'douzi-sleep',
  'douzi-sweat',
  'douzi-xmas',
];

/// fileId 带作用域前缀：common 与 game 的同 id 表情必须能区分（验证覆盖语义）。
String fileIdFor(String scope, String id) => 'f-$scope-$id';

/// 管理后台 open-set 扁平格式（与线上 JSON 一致）。
String flatIndex(String scope, List<String> ids) => jsonEncode([
      for (final id in ids)
        {
          'id': id,
          'displayName': id,
          'file': {
            'fileId': fileIdFor(scope, id),
            'fileName': '$id.png',
            'sizeBytes': 1490,
            'contentType': 'image/png',
          },
          'version': 5,
        },
    ]);

http.Response okEnvelope(String key, String value) => http.Response(
      jsonEncode({
        'code': 0,
        'message': 'ok',
        'data': {'key': key, 'value': value, 'groupId': 190},
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

http.Response missingEnvelope() => http.Response(
      jsonEncode({'code': 50, 'message': 'key not found'}),
      404,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  late Directory tmpDir;
  late List<String> requested;

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('emoji_bundle_test');
    requested = <String>[];
  });

  tearDown(() {
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  /// 匿名 KV mock：common 2 条（含一个与 game 同 id 的 douzi-laugh），game 12 条。
  MockClient makeClient({bool gameScopePresent = true}) {
    return MockClient((req) async {
      requested.add('${req.method} ${req.url.path}?${req.url.query}');
      // 契约：公开读不带任何鉴权头。
      expect(req.headers.containsKey('authorization'), isFalse);
      expect(req.headers.containsKey('cookie'), isFalse);
      final key = Uri.decodeComponent(req.url.pathSegments.last);
      if (key == 'emoji_common:index') {
        return okEnvelope(key, flatIndex('common', ['happy', 'douzi-laugh']));
      }
      if (key == 'emoji_draw-guess-lua:index' && gameScopePresent) {
        return okEnvelope(key, flatIndex('draw-guess-lua', kGameIds));
      }
      return missingEnvelope();
    });
  }

  Future<EmojiBundle> loadBundle({bool gameScopePresent = true}) {
    final client = makeClient(gameScopePresent: gameScopePresent);
    return EmojiBundle.forGame(
      'draw-guess-lua',
      reader: PublicKvReader(
        baseUrl: 'http://kv.test',
        groupId: 190,
        client: client,
      ),
      dirProvider: () async => tmpDir,
    );
  }

  test('forGame 匿名读 common + draw-guess-lua，12 个表情全部进 bundle', () async {
    final bundle = await loadBundle();

    // common 2 条 + game 12 条，game 的 douzi-laugh 覆盖 common 的同 id → 13。
    expect(bundle.entries, hasLength(13));
    for (final id in kGameIds) {
      expect(bundle.byId.keys, contains(id));
    }
    expect(bundle.byId.keys, contains('happy'));

    // 只打 public 端点，groupId=190。
    expect(requested, containsAll(<String>[
      'GET /api/v1/kv/public/emoji_common:index?groupId=190',
      'GET /api/v1/kv/public/emoji_draw-guess-lua:index?groupId=190',
    ]));
    expect(requested, hasLength(2));
  });

  test('game 作用域覆盖 common 同 id（douzi-laugh 取 game 的 fileId）', () async {
    final bundle = await loadBundle();

    expect(
      bundle.byId['douzi-laugh']!.fileRef.fileId,
      fileIdFor('draw-guess-lua', 'douzi-laugh'),
    );
    expect(
      bundle.byId['douzi-laugh']!.fileRef.fileId,
      isNot(fileIdFor('common', 'douzi-laugh')),
    );
    expect(bundle.byId['douzi-laugh']!.fileRef.contentType, 'image/png');
    // 只有一份 douzi-laugh（去重）。
    expect(
      bundle.entries.where((e) => e.id == 'douzi-laugh'),
      hasLength(1),
    );
  });

  test('game 作用域索引缺失（404）时静默回退 common，不抛', () async {
    final bundle = await loadBundle(gameScopePresent: false);

    expect(bundle.entries, hasLength(2));
    expect(bundle.byId.keys.toSet(), {'happy', 'douzi-laugh'});
  });
}
