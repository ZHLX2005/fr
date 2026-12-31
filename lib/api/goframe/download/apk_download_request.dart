import 'dart:async';

import 'package:http/http.dart' as http;

/// 带「续传游标失效（HTTP 416）自动重置」的 APK 下载请求。
///
/// 续传游标 [cursor] = 本地临时文件长度（0 = 从头下载）：游标 > 0 时带
/// `Range: bytes=<cursor>-`。
///
/// 416 Range Not Satisfiable 表示本地游标已经超过服务器当前文件——常见于
/// 服务端 APK 被替换 / 变小，或旧临时文件过期。此时旧的续传游标缓存已失效，
/// 继续带着它重试只会永远 416。这里统一处理：
///   1. 把 416 响应流排空，释放连接；
///   2. 调用 [resetCursor] 让调用方重置本地游标缓存（删临时文件 + 归零状态）；
///   3. 不带 Range 从 0 重新发一次请求（只重试一次，避免服务器持续 416 时死循环）。
///
/// 返回值仍可能是非 2xx（如重试后还是 416 / 其他错误），由调用方按原逻辑处理。
Future<http.StreamedResponse> sendApkDownloadRequest({
  required http.Client client,
  required Uri uri,
  required int cursor,
  required Future<void> Function() resetCursor,
}) async {
  var currentCursor = cursor;
  var resetRetried = false;

  while (true) {
    final request = http.Request('GET', uri);
    if (currentCursor > 0) {
      request.headers['Range'] = 'bytes=$currentCursor-';
    }
    final response = await client.send(request);

    if (response.statusCode == 416 && currentCursor > 0 && !resetRetried) {
      await response.stream.drain<void>();
      await resetCursor();
      currentCursor = 0;
      resetRetried = true;
      continue;
    }
    return response;
  }
}
