// APPGate 通道契约测试：Kotlin CaptureEvent.toMap 的键名 / 类型形状
// 与 Dart CaptureRecord.fromMap 一一对应（反馈第 3 轮新增 plaintext 键）。
// 键名用字面量书写（对齐 Kotlin toMap 代码），任何一侧单改字段名即失败。
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/demos/appgate/appgate_models.dart';

void main() {
  group('CaptureRecord.fromMap 通道契约', () {
    test('明文记录：Kotlin toMap 字面量形状完整解析', () {
      // 对齐 AppGateBus.kt CaptureEvent.toMap 的键（逐字面量，防漂移）
      final rec = CaptureRecord.fromMap(<dynamic, dynamic>{
        'id': 1000,
        'tsMillis': 1765149600000,
        'protocol': 'HTTPS',
        'srcIp': 'local',
        'dstIp': 'api.example.com',
        'srcPort': 0,
        'dstPort': 443,
        'uid': 10234,
        'packageName': 'com.example.app',
        'appName': '示例应用',
        'bytes': 2048,
        'flags': 24,
        'summary': 'HTTP RESP 200 https://api.example.com/v1/data',
        'rawHex': '',
        'blocked': false,
        'plaintext':
            'HTTP/1.1 200 OK\ncontent-type: application/json\n\n{"ok":1}',
      });
      expect(rec.hasPlaintext, isTrue);
      expect(rec.protocol, 'HTTPS');
      expect(rec.dstIp, 'api.example.com');
      expect(rec.uid, 10234);
      expect(rec.blocked, isFalse);
      expect(rec.plaintext, contains('"ok":1'));
      expect(rec.rawHex, isEmpty);
    });

    test('原始记录：无 plaintext 键（旧事件）时退化为密文记录', () {
      final rec = CaptureRecord.fromMap(<dynamic, dynamic>{
        'id': 1001,
        'tsMillis': 1765149600001,
        'protocol': 'TCP',
        'srcIp': '192.168.1.2',
        'dstIp': '93.184.216.34',
        'srcPort': 45122,
        'dstPort': 443,
        'uid': -1,
        'packageName': '',
        'appName': '未知应用',
        'bytes': 1500,
        'flags': 24,
        'summary': 'PSH ACK',
        'rawHex': '4500 009c',
        'blocked': false,
      });
      expect(rec.hasPlaintext, isFalse);
      expect(rec.appName, '未知应用');
      expect(rec.rawHex, '4500 009c');
    });

    test('类型容错：num/字符串混合与缺省兜底', () {
      final rec = CaptureRecord.fromMap(<dynamic, dynamic>{
        'id': 1002.0, // StandardMethodCodec 可能给 double
        'tsMillis': 1765149600002.0,
        'protocol': null,
        'blocked': null,
        'plaintext': null,
      });
      expect(rec.id, 1002);
      expect(rec.protocol, 'IP');
      expect(rec.hasPlaintext, isFalse);
      expect(rec.blocked, isFalse);
    });
  });
}
