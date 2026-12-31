// APK 下载请求的 416（Range Not Satisfiable）处理：
//
//   本地续传游标（临时文件长度）失效时，必须重置游标缓存并从 0 重新下载，
//   而不是带着失效的 Range 反复 416。这里覆盖请求层的重试状态机。

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaodouzi_fr/api/goframe/download/apk_download_request.dart';

void main() {
  final uri = Uri.parse('http://example.test/files/by-key/fr_latest_apk');

  String? rangeOf(http.BaseRequest request) =>
      request.headers['Range'] ?? request.headers['range'];

  test('cursor=0：不带 Range，也不触发重置', () async {
    final seen = <String?>[];
    final resetCount = <int>[];
    final client = MockClient((request) async {
      seen.add(rangeOf(request));
      return http.Response('fresh', 200);
    });

    final response = await sendApkDownloadRequest(
      client: client,
      uri: uri,
      cursor: 0,
      resetCursor: () async => resetCount.add(1),
    );

    expect(response.statusCode, 200);
    expect(await response.stream.bytesToString(), 'fresh');
    expect(seen, [null]);
    expect(resetCount, isEmpty);
  });

  test('cursor>0 且服务器回 206：带 Range 续传，不重置', () async {
    final seen = <String?>[];
    final resetCount = <int>[];
    final client = MockClient((request) async {
      seen.add(rangeOf(request));
      return http.Response(
        'rest',
        206,
        headers: {'content-range': 'bytes 100-103/104'},
      );
    });

    final response = await sendApkDownloadRequest(
      client: client,
      uri: uri,
      cursor: 100,
      resetCursor: () async => resetCount.add(1),
    );

    expect(response.statusCode, 206);
    expect(seen, ['bytes=100-']);
    expect(resetCount, isEmpty);
  });

  test('cursor>0 且服务器回 416：重置游标后不带 Range 从 0 重发一次', () async {
    final seen = <String?>[];
    var resetCount = 0;
    var cursorInCallback = -1;
    final client = MockClient((request) async {
      seen.add(rangeOf(request));
      // 第一次带 Range 的请求（游标 100 超过服务器 64 字节）→ 416。
      if (seen.length == 1) {
        return http.Response('', 416, headers: {'content-range': 'bytes */64'});
      }
      return http.Response('whole-file', 200);
    });

    var cursor = 100;
    final response = await sendApkDownloadRequest(
      client: client,
      uri: uri,
      cursor: cursor,
      resetCursor: () async {
        resetCount++;
        cursor = 0;
        cursorInCallback = cursor;
      },
    );

    expect(response.statusCode, 200);
    expect(await response.stream.bytesToString(), 'whole-file');
    expect(seen, ['bytes=100-', null]);
    expect(resetCount, 1);
    expect(cursorInCallback, 0);
    expect(cursor, 0);
  });

  test('重试后仍 416：只重置/重试一次，不进入死循环', () async {
    final seen = <String?>[];
    var resetCount = 0;
    final client = MockClient((request) async {
      seen.add(rangeOf(request));
      return http.Response('', 416);
    });

    final response = await sendApkDownloadRequest(
      client: client,
      uri: uri,
      cursor: 100,
      resetCursor: () async => resetCount++,
    );

    expect(response.statusCode, 416);
    expect(seen, ['bytes=100-', null]);
    expect(resetCount, 1);
  });

  test('cursor=0 时服务器回 416：没有游标可重置，原样返回', () async {
    final seen = <String?>[];
    var resetCount = 0;
    final client = MockClient((request) async {
      seen.add(rangeOf(request));
      return http.Response('', 416);
    });

    final response = await sendApkDownloadRequest(
      client: client,
      uri: uri,
      cursor: 0,
      resetCursor: () async => resetCount++,
    );

    expect(response.statusCode, 416);
    expect(seen, [null]);
    expect(resetCount, 0);
  });
}
