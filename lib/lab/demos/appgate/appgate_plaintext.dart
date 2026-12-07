// APPGate 明文块解析（与 Kotlin AppGateHttpStream.toPlainText 约定对齐）。
//
// 约定格式：
//   请求/状态行
//   header-key: header-value
//   …
//   <空行>
//   正文…
// 尾部可能带截断标记（正文 64KB 截断 / 导出 32K 字符截断）。

import 'dart:convert';

/// 正文截断标记（Kotlin TRUNCATED_BODY_MARKER 去掉前导换行）。
const String kTruncatedBodyMarker = '…（正文超过 64KB 已截断）';

/// 导出截断标记（Kotlin TRUNCATED_EXPORT_MARKER 去掉前导换行）。
const String kTruncatedExportMarker = '…（超出部分已截断）';

/// 解密明文的分区结果。
class AppGatePlaintext {
  /// 请求行（`GET /path HTTP/1.1`）或状态行（`HTTP/1.1 200 OK`）。
  final String startLine;

  /// 头部键值对（保持原生顺序；键已由原生侧小写化）。
  final List<MapEntry<String, String>> headers;

  /// 正文（未做 JSON 格式化，展示层可用 [prettyBody] 再加工）。
  final String body;

  /// 正文在捕获阶段被截断（原生 64KB 上限）。
  final bool bodyTruncated;

  /// 明文块在导出阶段被截断（原生 32K 字符上限，极端超长头部才触发）。
  final bool exportTruncated;

  const AppGatePlaintext({
    required this.startLine,
    required this.headers,
    required this.body,
    required this.bodyTruncated,
    required this.exportTruncated,
  });

  /// 解析明文块。容忍格式残缺：解析不出头部时退化为「整块正文」。
  factory AppGatePlaintext.parse(String raw) {
    var text = raw.replaceAll('\r\n', '\n');
    // 先在整块尾部剥离截断标记：导出截断可能落在头部区（超长头部 >32K 字符时
    // `\n\n` 分隔符被切掉），此时不能依赖 split 后的 body 尾部去检测。
    var bodyTruncated = false;
    var exportTruncated = false;
    if (text.endsWith(kTruncatedBodyMarker)) {
      bodyTruncated = true;
      text = text.substring(0, text.length - kTruncatedBodyMarker.length);
    } else if (text.endsWith(kTruncatedExportMarker)) {
      exportTruncated = true;
      text = text.substring(0, text.length - kTruncatedExportMarker.length);
    }

    final splitIdx = text.indexOf('\n\n');
    final head = splitIdx >= 0 ? text.substring(0, splitIdx) : text;
    final body = splitIdx >= 0 ? text.substring(splitIdx + 2) : '';

    final lines = head.split('\n');
    final startLine = lines.isEmpty ? '' : lines.first;
    final headers = <MapEntry<String, String>>[];
    for (final line in lines.skip(1)) {
      final colon = line.indexOf(': ');
      if (colon <= 0) continue; // 残缺行跳过，不猜
      headers.add(
        MapEntry(line.substring(0, colon), line.substring(colon + 2)),
      );
    }
    return AppGatePlaintext(
      startLine: startLine,
      headers: headers,
      body: body,
      bodyTruncated: bodyTruncated,
      exportTruncated: exportTruncated,
    );
  }

  /// 正文尝试 JSON 美化：仅当整体可解析且确实是对象/数组时。
  /// 失败返回 null（展示原样文本），绝不抛异常。
  String? prettyJsonBody() {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return null;
    final first = trimmed[0];
    if (first != '{' && first != '[') return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map || decoded is List) {
        return const JsonEncoder.withIndent('  ').convert(decoded);
      }
      return null;
    } on FormatException {
      return null;
    }
  }

  /// 正文疑似二进制（UTF-8 解码产生大量替换符/控制字符）：
  /// 提示用户切到 Hex 视图看原始字节。
  bool get bodyLooksBinary {
    if (body.isEmpty) return false;
    var bad = 0;
    final sample = body.length > 2048 ? body.substring(0, 2048) : body;
    for (final ch in sample.codeUnits) {
      if (ch == 0xFFFD || (ch < 0x09 || (ch > 0x0D && ch < 0x20))) bad++;
    }
    return bad / sample.length > 0.05;
  }
}
