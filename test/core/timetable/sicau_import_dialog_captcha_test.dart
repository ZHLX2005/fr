// SICAU 导入对话框的验证码挑战流程（fr #180）——本地 mock 后端，不连真后端。
//
// 后端契约（见 lib/core/timetable/service/config/sicau_import_dialog.dart 类注释）：
//   POST /api/sicau/timetable 需要图形验证码时返回 HTTP 428 +
//   {"error":"captcha_required","captcha_id":"...","captcha_image_base64":"<png base64>"}
//   客户端显示图片让用户输入，重发请求时 body 附带 captcha_id/captcha_code。
// 本轮后端（47.110.80.47:81）未实现该契约（当前 500 Target crashed），
// 这里用本地 FakeBackend 证明客户端侧行为；端到端链路仍未打通。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xiaodouzi_fr/core/timetable/service/config/sicau_import_dialog.dart';

/// 合法 1x1 红色 PNG（验证码图片占位，无需真验证码图）
const String kTinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC';

http.Response captchaChallenge({String id = 'challenge-1'}) => http.Response(
      jsonEncode({
        'error': 'captcha_required',
        'captcha_id': id,
        'captcha_image_base64': kTinyPngBase64,
      }),
      428,
      headers: {'content-type': 'application/json'},
    );

/// 可编程的本地假后端：记录每次请求体，按脚本依次回响应。
class FakeBackend {
  final List<String> bodies = [];
  final List<http.Response Function(int callIndex)> script = [];

  SicauTimetablePoster poster() => (body) async {
        final callIndex = bodies.length;
        bodies.add(body);
        return script[callIndex](callIndex);
      };
}

Future<void> _pumpDialog(WidgetTester tester, SicauTimetablePoster poster) async {
  // fr #181：对话框内容变高（新增「教务直连取验证码」按钮 + 来源行），
  // 默认 800x600 测试窗口会把主按钮挤出滚动视口导致点不到；本 App 是手机应用，
  // 用竖屏手机尺寸（宽 420 逻辑像素）。断言逻辑全部保持不变。
  tester.view.physicalSize = const Size(420, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: SicauImportDialog(poster: poster),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // 预填学号/密码/学期，绕开手输
    SharedPreferences.setMockInitialValues(const {
      'sicau_user_id': '202400000',
      'sicau_password': 'pw',
      'sicau_semester': '2026-2027-1',
    });
  });

  testWidgets('首次请求不带验证码字段；428 挑战后显示图片与输入框', (tester) async {
    final backend = FakeBackend()..script.add((_) => captchaChallenge());
    await _pumpDialog(tester, backend.poster());

    await tester.tap(find.text('从教务系统导入'));
    await tester.pumpAndSettle();

    // 首次请求体：只有 user_id/password/semester，没有验证码字段
    expect(backend.bodies, hasLength(1));
    final first = jsonDecode(backend.bodies[0]) as Map<String, dynamic>;
    expect(first['user_id'], '202400000');
    expect(first.containsKey('captcha_id'), isFalse);
    expect(first.containsKey('captcha_code'), isFalse);

    // 挑战已呈现：图片 + 输入框
    expect(find.byKey(const Key('sicau-import-captcha-image')), findsOneWidget);
    expect(find.byKey(const Key('sicau-import-captcha-field')), findsOneWidget);
  });

  testWidgets('用户输入验证码后重发请求，携带 captcha_id/captcha_code', (tester) async {
    final backend = FakeBackend()
      ..script.addAll([(_) => captchaChallenge(), (_) => captchaChallenge()]);
    await _pumpDialog(tester, backend.poster());

    await tester.tap(find.text('从教务系统导入'));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.byKey(const Key('sicau-import-captcha-field')), '3937');
    await tester.tap(find.text('重新提交'));
    await tester.pumpAndSettle();

    expect(backend.bodies, hasLength(2));
    final second = jsonDecode(backend.bodies[1]) as Map<String, dynamic>;
    expect(second['captcha_id'], 'challenge-1');
    expect(second['captcha_code'], '3937');
    // 基础三项仍原样带上
    expect(second['user_id'], '202400000');
    expect(second['password'], 'pw');
    expect(second['semester'], '2026-2027-1');
  });

  testWidgets('收到挑战但未输入验证码时不再发请求', (tester) async {
    final backend = FakeBackend()..script.add((_) => captchaChallenge());
    await _pumpDialog(tester, backend.poster());

    await tester.tap(find.text('从教务系统导入'));
    await tester.pumpAndSettle();
    expect(backend.bodies, hasLength(1));

    await tester.tap(find.text('重新提交'));
    await tester.pumpAndSettle();

    // 没有第二次请求，且给出明确提示（提示文案与输入框 hint 同文，共 2 处）
    expect(backend.bodies, hasLength(1));
    expect(find.text('请输入图片中的验证码'), findsNWidgets(2));
  });

  testWidgets('既有分支保持原行为：401 仍是「学号或密码错误」', (tester) async {
    final backend = FakeBackend()
      ..script.add((_) => http.Response('unauthorized', 401));
    await _pumpDialog(tester, backend.poster());

    await tester.tap(find.text('从教务系统导入'));
    await tester.pumpAndSettle();

    expect(find.text('学号或密码错误'), findsOneWidget);
    expect(backend.bodies, hasLength(1));
    final body = jsonDecode(backend.bodies[0]) as Map<String, dynamic>;
    expect(body.containsKey('captcha_id'), isFalse);
  });

  testWidgets('挑战响应字段缺失时给出可读错误，不崩', (tester) async {
    final backend = FakeBackend()
      ..script.add(
          (_) => http.Response(jsonEncode({'error': 'captcha_required'}), 428));
    await _pumpDialog(tester, backend.poster());

    await tester.tap(find.text('从教务系统导入'));
    await tester.pumpAndSettle();

    expect(find.text('验证码挑战响应缺少图片或 id 字段'), findsOneWidget);
    expect(find.byKey(const Key('sicau-import-captcha-image')), findsNothing);
  });

  testWidgets('验证码图片不是合法 base64 时不崩并报错', (tester) async {
    final backend = FakeBackend()
      ..script.add((_) => http.Response(
            jsonEncode(
                {'captcha_id': 'x', 'captcha_image_base64': '!!not-base64!!'}),
            428,
          ));
    await _pumpDialog(tester, backend.poster());

    await tester.tap(find.text('从教务系统导入'));
    await tester.pumpAndSettle();

    expect(find.text('验证码图片数据不是合法 base64'), findsOneWidget);
  });
}
