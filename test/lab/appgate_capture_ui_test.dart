// APPGate 抓包 UI 契约测试（反馈第 3 轮）：
// - 明文记录详情落「明文」视图，原始记录落「Hex」视图，两态互斥且无切换控件；
// - 列表行明文记录带「明文」徽章，原始记录不带。
// 反馈第 4 轮追加：明文 Tab 只收明文记录、行内直接可见正文、空态排查指引。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/demos/appgate/appgate_capture_detail.dart';
import 'package:xiaodouzi_fr/lab/demos/appgate/appgate_capture_tile.dart';
import 'package:xiaodouzi_fr/lab/demos/appgate/appgate_models.dart';
import 'package:xiaodouzi_fr/lab/demos/appgate/appgate_plain_tab.dart';

CaptureRecord _rec({
  int id = 1,
  String protocol = 'HTTPS',
  String summary = 'HTTP RESP 200 https://api.example.com/v1/data',
  String plaintext = '',
  String rawHex = '',
}) => CaptureRecord(
  id: id,
  tsMillis: 1765149600000,
  protocol: protocol,
  srcIp: 'local',
  dstIp: 'api.example.com',
  srcPort: 0,
  dstPort: 443,
  uid: 10234,
  packageName: 'com.example.app',
  appName: '示例应用',
  bytes: 2048,
  flags: 0x18,
  summary: summary,
  rawHex: rawHex,
  blocked: false,
  plaintext: plaintext,
);

const _plainBody =
    'HTTP/1.1 200 OK\n'
    'content-type: application/json\n'
    '\n'
    '{"code":0,"data":{"total":42}}';

Widget _host(Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  home: Scaffold(body: SizedBox(height: 1600, child: child)),
);

/// 详情页内部是 DraggableScrollableSheet（初始 72%）+ ListView（惰性构建）：
/// 测试视口拉高到 1600px 让全部分区一次构建，断言不必滚动。
Future<void> _pumpSheet(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(400, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_host(child));
  await tester.pumpAndSettle();
}

void main() {
  group('详情页形态', () {
    testWidgets('明文记录：明文视图分区 + 无切换控件 + 无密文提示', (tester) async {
      await _pumpSheet(
        tester,
        AppGateCaptureDetailSheet(record: _rec(plaintext: _plainBody)),
      );

      expect(find.text('明文 · 已解密（不含原始密文）'), findsOneWidget);
      expect(find.text('请求 / 状态行'), findsOneWidget);
      expect(find.text('HTTP/1.1 200 OK'), findsOneWidget);
      expect(find.text('头部（1）'), findsOneWidget);
      expect(find.text('content-type'), findsOneWidget);
      // JSON 正文自动格式化
      expect(find.text('正文（JSON 已格式化）'), findsOneWidget);
      expect(find.textContaining('"total": 42'), findsOneWidget);
      // 不出现切换控件，也不出现 Hex 视图（按谓词匹配整个类，而非按类型参数的弱断言）
      expect(find.byWidgetPredicate((w) => w is SegmentedButton), findsNothing);
      expect(find.text('原始二进制（Hex）'), findsNothing);
    });

    testWidgets('原始记录：Hex 视图 + 无明文视图', (tester) async {
      await _pumpSheet(
        tester,
        AppGateCaptureDetailSheet(
          record: _rec(
            protocol: 'TCP',
            summary: 'PSH ACK',
            rawHex: '4500 009c 1c46',
          ),
        ),
      );

      expect(find.text('原始报文 · Hex（未解密）'), findsOneWidget);
      expect(find.text('原始二进制（Hex）'), findsOneWidget);
      expect(find.text('4500 009c 1c46'), findsOneWidget);
      expect(find.text('请求 / 状态行'), findsNothing);
      expect(find.byWidgetPredicate((w) => w is SegmentedButton), findsNothing);
    });

    testWidgets('TLS 失败说明记录：空 Hex 提示不误导为开关问题', (tester) async {
      await _pumpSheet(
        tester,
        AppGateCaptureDetailSheet(
          record: _rec(
            protocol: 'TLS',
            summary: 'TLS 握手被拒绝（客户端固定证书/未信任 CA），已回退透传',
          ),
        ),
      );
      expect(find.text('TLS 失败说明记录不保存原始报文（该连接已回退透传）'), findsOneWidget);
      expect(find.text('未记录（当前已关闭 Hex 记录开关）'), findsNothing);
    });

    testWidgets('无正文明文记录：显示占位', (tester) async {
      await _pumpSheet(
        tester,
        AppGateCaptureDetailSheet(
          record: _rec(plaintext: 'GET / HTTP/1.1\nhost: a.com\n\n'),
        ),
      );
      expect(find.text('（无正文）'), findsOneWidget);
    });

    testWidgets('截断明文记录：给出截断说明', (tester) async {
      await _pumpSheet(
        tester,
        AppGateCaptureDetailSheet(
          record: _rec(
            plaintext:
                'GET / HTTP/1.1\nhost: a.com\n\nBIG'
                '…（正文超过 64KB 已截断）',
          ),
        ),
      );
      expect(find.textContaining('内容过长，超出部分未捕获'), findsOneWidget);
    });

    testWidgets('记录原始 hex 关闭时：提示未记录', (tester) async {
      await _pumpSheet(
        tester,
        AppGateCaptureDetailSheet(
          record: _rec(protocol: 'UDP', summary: 'DNS 查询'),
        ),
      );
      expect(find.text('未记录（当前已关闭 Hex 记录开关）'), findsOneWidget);
    });
  });

  group('列表行区分', () {
    testWidgets('明文行带徽章，原始行不带', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Column(
              children: [
                AppGateCaptureTile(record: _rec(plaintext: _plainBody)),
                AppGateCaptureTile(
                  record: _rec(
                    protocol: 'TCP',
                    summary: 'PSH ACK',
                    rawHex: '4500',
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('明文'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsNWidgets(2));
    });
  });

  group('明文 Tab（反馈第 4 轮）', () {
    testWidgets('只收明文记录，行内直接可见请求行与正文预览', (tester) async {
      final controller = StreamController<CaptureRecord>();
      addTearDown(controller.close);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: AppGatePlainTab(captureStream: controller.stream),
          ),
        ),
      );
      controller.add(_rec(plaintext: _plainBody));
      controller.add(_rec(protocol: 'TCP', summary: 'PSH ACK', rawHex: '4500'));
      controller.add(_rec(protocol: 'TLS', summary: 'TLS 握手被拒绝，已回退透传'));
      await tester.pump();

      expect(find.text('HTTP/1.1 200 OK'), findsOneWidget); // 请求/状态行直接可见
      expect(find.textContaining('"total":42'), findsOneWidget); // 正文预览（原样，非美化）
      expect(find.text('PSH ACK'), findsNothing); // 原始记录不进本 tab
      expect(find.textContaining('TLS 握手被拒绝'), findsNothing);
    });

    testWidgets('空态给出「为什么没有明文」排查指引', (tester) async {
      final controller = StreamController<CaptureRecord>();
      addTearDown(controller.close);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: AppGatePlainTab(captureStream: controller.stream),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('暂无明文记录'), findsOneWidget);
      expect(find.textContaining('HTTPS 解密'), findsOneWidget);
      expect(find.textContaining('Root CA'), findsOneWidget);
    });

    testWidgets('不同 id 的明文记录不互吞（id 碰撞丢行回归）', (tester) async {
      final controller = StreamController<CaptureRecord>();
      addTearDown(controller.close);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: AppGatePlainTab(captureStream: controller.stream),
          ),
        ),
      );
      // Kotlin AppGateBus.emit 已把同毫秒事件重编为唯一 id；Dart 侧按 id 去重
      // 只应吞掉「同一记录」（缓存补拉与流事件重复），不同 id 必须都显示。
      controller.add(
        _rec(
          id: 100,
          summary: 'HTTP REQ GET https://a.example.com/one',
          plaintext: 'GET /one HTTP/1.1\nhost: a\n\n{"which":1}',
        ),
      );
      controller.add(
        _rec(
          id: 101,
          summary: 'HTTP REQ GET https://a.example.com/two',
          plaintext: 'GET /two HTTP/1.1\nhost: a\n\n{"which":2}',
        ),
      );
      await tester.pump();

      expect(find.textContaining('GET /one HTTP/1.1'), findsOneWidget);
      expect(find.textContaining('GET /two HTTP/1.1'), findsOneWidget);
    });

    testWidgets('有记录但过滤无匹配：说无匹配而非排查指引', (tester) async {
      final controller = StreamController<CaptureRecord>();
      addTearDown(controller.close);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: AppGatePlainTab(captureStream: controller.stream),
          ),
        ),
      );
      controller.add(_rec(plaintext: _plainBody));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'zzz-不存在');
      await tester.pump();

      expect(find.textContaining('没有匹配'), findsOneWidget);
      expect(find.text('暂无明文记录'), findsNothing);
    });
  });
}
