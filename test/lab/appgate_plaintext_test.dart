// APPGate 明文块解析测试：分区解析 / 截断标记 / JSON 美化 / 二进制识别。
// 对应 Kotlin 侧 AppGateHttpStream.toPlainText 的输出约定（反馈第 3 轮）。
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/demos/appgate/appgate_plaintext.dart';

void main() {
  group('AppGatePlaintext.parse', () {
    test('完整块：请求行 / 头部 / 正文三分区', () {
      const raw =
          'POST /api/login HTTP/1.1\n'
          'host: example.com\n'
          'content-type: application/json\n'
          '\n'
          '{"user":"a"}';
      final p = AppGatePlaintext.parse(raw);
      expect(p.startLine, 'POST /api/login HTTP/1.1');
      expect(p.headers, hasLength(2));
      expect(p.headers[0].key, 'host');
      expect(p.headers[0].value, 'example.com');
      expect(p.body, '{"user":"a"}');
      expect(p.bodyTruncated, isFalse);
      expect(p.exportTruncated, isFalse);
    });

    test('CRLF 统一为 LF 再解析', () {
      const raw = 'HTTP/1.1 200 OK\r\ncontent-length: 2\r\n\r\nhi';
      final p = AppGatePlaintext.parse(raw);
      expect(p.startLine, 'HTTP/1.1 200 OK');
      expect(p.body, 'hi');
    });

    test('正文截断标记被剥离且置位', () {
      final raw =
          'GET / HTTP/1.1\nhost: a.com\n\nBIG'
          '$kTruncatedBodyMarker';
      final p = AppGatePlaintext.parse(raw);
      expect(p.bodyTruncated, isTrue);
      expect(p.body, 'BIG');
    });

    test('导出截断标记被剥离且置位（不误报 bodyTruncated）', () {
      final raw =
          'GET / HTTP/1.1\nhost: a.com\n\nBIG'
          '$kTruncatedExportMarker';
      final p = AppGatePlaintext.parse(raw);
      expect(p.exportTruncated, isTrue);
      expect(p.bodyTruncated, isFalse);
      expect(p.body, 'BIG');
    });

    test('无头区块（解析残缺）退化为整块正文', () {
      const raw = 'garbage without separator';
      final p = AppGatePlaintext.parse(raw);
      expect(p.startLine, 'garbage without separator');
      expect(p.headers, isEmpty);
      expect(p.body, isEmpty);
    });

    test('残缺头行（无冒号）跳过不猜', () {
      const raw = 'GET / HTTP/1.1\nbroken-header\nhost: a.com\n\nbody';
      final p = AppGatePlaintext.parse(raw);
      expect(p.headers, hasLength(1));
      expect(p.headers.first.key, 'host');
    });

    test('导出截断落在头部区（分隔空行被切掉）仍能识别标记', () {
      // 超长头部 >32K 字符时 Kotlin 截断发生在 `\n\n` 之前：标记在整块尾部，
      // 此时 body 为空，标记检测必须基于整块文本而不是 body。
      final raw =
          'GET / HTTP/1.1\nhost: a.com\nset-cookie: ${'x' * 100}'
          '$kTruncatedExportMarker';
      final p = AppGatePlaintext.parse(raw);
      expect(p.exportTruncated, isTrue);
      expect(p.bodyTruncated, isFalse);
      expect(p.body, isEmpty);
      expect(p.headers.last.key, 'set-cookie');
    });
  });

  group('跨端约定固化（防漂移）', () {
    // Kotlin AppGateHttpStream.toPlainText 的真实输出字面量（硬编码，不经 Dart
    // 常量拼接）：任何一侧单改格式 / 标记字符串，这里立刻失败。
    const kotlinFixture =
        'POST /api HTTP/1.1\nhost: example.com\ncontent-type: application/json\n\n{"ok":true}';

    test('Kotlin 真实输出字面量按约定分区', () {
      final p = AppGatePlaintext.parse(kotlinFixture);
      expect(p.startLine, 'POST /api HTTP/1.1');
      expect(p.headers.map((e) => '${e.key}=${e.value}').toList(), [
        'host=example.com',
        'content-type=application/json',
      ]);
      expect(p.body, '{"ok":true}');
    });

    test('截断标记字符串与 Kotlin 字面量逐字符一致', () {
      expect(kTruncatedBodyMarker, '…（正文超过 64KB 已截断）');
      expect(kTruncatedExportMarker, '…（超出部分已截断）');
    });
  });

  group('prettyJsonBody', () {
    test('JSON 对象美化', () {
      const body = '{"a":1,"b":[2,3]}';
      final p = AppGatePlaintext.parse('GET / HTTP/1.1\nhost: a.com\n\n$body');
      expect(
        p.prettyJsonBody(),
        '{\n  "a": 1,\n  "b": [\n    2,\n    3\n  ]\n}',
      );
    });

    test('非法 JSON 返回 null 不抛异常', () {
      final p = AppGatePlaintext.parse('GET / HTTP/1.1\nhost: a.com\n\n{"a":');
      expect(p.prettyJsonBody(), isNull);
    });

    test('非 JSON 文本返回 null', () {
      final p = AppGatePlaintext.parse(
        'GET / HTTP/1.1\nhost: a.com\n\nplain text',
      );
      expect(p.prettyJsonBody(), isNull);
    });

    test('空正文返回 null', () {
      final p = AppGatePlaintext.parse('GET / HTTP/1.1\nhost: a.com\n\n');
      expect(p.prettyJsonBody(), isNull);
    });
  });

  group('bodyLooksBinary', () {
    test('大量替换符判为二进制', () {
      final binary = '\u{FFFD}' * 10 + 'ab';
      final p = AppGatePlaintext.parse(
        'GET / HTTP/1.1\nhost: a.com\n\n$binary',
      );
      expect(p.bodyLooksBinary, isTrue);
    });

    test('普通文本与含换行文本不误判', () {
      final p = AppGatePlaintext.parse(
        'GET / HTTP/1.1\nhost: a.com\n\nline1\nline2\ttab\r\nend',
      );
      expect(p.bodyLooksBinary, isFalse);
    });

    test('空正文不判二进制', () {
      final p = AppGatePlaintext.parse('GET / HTTP/1.1\nhost: a.com\n\n');
      expect(p.bodyLooksBinary, isFalse);
    });
  });
}
