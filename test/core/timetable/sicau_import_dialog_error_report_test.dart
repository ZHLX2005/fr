// SICAU 导入对话框的报错显示与文案分型（fr #184）——本地 mock，不连网、无凭据。
//
// 主人反馈：正确填完验证码点提交显示报错，但报错内容被红色背景遮挡看不清。
// 复现与修复口径：
//   1. 显示：改前报错容器背景与文字同为 colorScheme.error（红底红字，对比度 1:1，
//      物理不可读）；改后用既有 M3 token 组合 errorContainer + onErrorContainer
//      （浅红底深红字，与 realtime_call_page 报错条同款 token 组合），
//      本测试实测 WCAG 对比度 ≥ 4.5。
//   2. 文案：后端路径把 401 硬编码为「学号或密码错误」，盖掉后端真实 detail
//      （#182 实测：47.110.80.47:81 的 401 body 形如
//      {"detail":"登录失败：用户不存在或未激活"}，且静默忽略验证码字段）；
//      改后如实转述「状态码 + 后端返回信息摘要」。非 JSON body 保持 #180 原文案不动。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xiaodouzi_fr/core/timetable/service/config/sicau_import_dialog.dart';
import 'package:xiaodouzi_fr/core/timetable/service/config/sicau_sso.dart';

final String _fixtureDir =
    '${Directory.current.path}/test/core/timetable/fixtures';

/// 真实站点捕获的验证码响应（AES 密文，与 sicau_sso_test 同源 fixture）。
final Map<String, dynamic> _captchaResp = jsonDecode(
  File('$_fixtureDir/sicau_captcha_response.json').readAsStringSync(),
) as Map<String, dynamic>;

http.Response _json(Map<String, dynamic> obj) => http.Response.bytes(
      utf8.encode(jsonEncode(obj)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Future<void> _pumpDialog(
  WidgetTester tester,
  SicauTimetablePoster poster, {
  SicauSsoClientFactory? ssoFactory,
}) async {
  tester.view.physicalSize = const Size(420, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: SicauImportDialog(poster: poster, ssoFactory: ssoFactory),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 从渲染树读报错容器与文字色，返回 WCAG 对比度（实测值打印进证据）。
double _errorContrast(WidgetTester tester) {
  final box = tester.widget<Container>(
    find.byKey(const Key('sicau-import-error-box')),
  );
  final bg = (box.decoration! as BoxDecoration).color!;
  final text = tester.widget<Text>(
    find.byKey(const Key('sicau-import-error-text')),
  );
  final fg = text.style!.color!;
  final la = fg.computeLuminance();
  final lb = bg.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  // ignore: avoid_print
  print('报错文字色=$fg 底色=$bg 对比度=${(hi + 0.05) / (lo + 0.05)}');
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const {
      'sicau_user_id': '202400000',
      'sicau_password': 'PLACEHOLDER_PASSWORD',
      'sicau_semester': '2026-2027-1',
    });
  });

  testWidgets('报错显示：红底容器上文字对比度实测 ≥ 4.5 且完整换行不截断',
      (tester) async {
    await _pumpDialog(tester, (_) async => http.Response('unauthorized', 401));
    await tester.tap(find.text('从教务系统导入'));
    await tester.pumpAndSettle();

    final text = tester.widget<Text>(
      find.byKey(const Key('sicau-import-error-text')),
    );
    // 完整可读：不 ellipsis、不限行数，长文案换行完整展开
    expect(text.maxLines, isNull);
    expect(text.overflow, isNull);
    expect(text.softWrap, isNot(false));

    expect(_errorContrast(tester), greaterThanOrEqualTo(4.5));
  });

  testWidgets('文案分型：后端 401 带 JSON detail 时如实转述状态码与后端信息',
      (tester) async {
    // 形状来自 #182 实测（47.110.80.47:81 的 401 body），信息为脱敏占位
    await _pumpDialog(
      tester,
      (_) async => http.Response(
        jsonEncode({'detail': '登录失败：用户不存在或未激活'}),
        401,
        headers: {'content-type': 'application/json'},
      ),
    );
    await tester.tap(find.text('从教务系统导入'));
    await tester.pumpAndSettle();

    expect(find.textContaining('401'), findsOneWidget,
        reason: '报错文案应带真实状态码');
    expect(find.textContaining('用户不存在或未激活'), findsOneWidget,
        reason: '报错文案应转述后端真实 detail，不得盖掉');
    expect(_errorContrast(tester), greaterThanOrEqualTo(4.5));
  });

  testWidgets('文案分型：后端其它状态码带 message 时转述后端信息', (tester) async {
    await _pumpDialog(
      tester,
      (_) async => http.Response(
        jsonEncode({'message': 'Target crashed'}),
        500,
        headers: {'content-type': 'application/json'},
      ),
    );
    await tester.tap(find.text('从教务系统导入'));
    await tester.pumpAndSettle();

    expect(find.textContaining('500'), findsOneWidget);
    expect(find.textContaining('Target crashed'), findsOneWidget);
  });

  testWidgets('文案分型：后端 401 非 JSON body 保持 #180 原文案（回归保护）',
      (tester) async {
    await _pumpDialog(tester, (_) async => http.Response('unauthorized', 401));
    await tester.tap(find.text('从教务系统导入'));
    await tester.pumpAndSettle();

    expect(find.text('学号或密码错误'), findsOneWidget);
  });

  testWidgets('文案分型：本地直连验证码正确登录通过后，如实显示回流受限原因且可读',
      (tester) async {
    // fake SSO：captcha 用真实信封 fixture（取图成功），login 回 code=200+st
    // —— 模拟主人场景「验证码填对了、登录通过了」，默认 dslFetcher 如实抛回流受限。
    final sso = SicauSsoClient(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/api/v1/captcha')) {
          return _json(_captchaResp);
        }
        return _json({
          'code': 200,
          'msg': 'ok',
          'data': {'st': 'ST-ticket', 'uuid': 'u1'},
        });
      }),
    );
    await _pumpDialog(
      tester,
      (_) async => http.Response('unused', 500),
      ssoFactory: () => sso,
    );

    await tester.tap(find.byKey(const Key('sicau-import-local-fetch-btn')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('sicau-import-captcha-field')), '1234');
    await tester.tap(find.text('提交验证码登录'));
    await tester.pumpAndSettle();

    // 登录已通过 → 默认回流抛 SicauDslReturnUnavailable，文案如实显示
    expect(
      find.textContaining('登录已通过'),
      findsOneWidget,
      reason: '真实原因（登录通过但课表需后端/桌面回流）必须可见',
    );
    expect(find.textContaining('HTTP'), findsNothing,
        reason: '这不是网络错误，不得误标为网络错误');
    expect(_errorContrast(tester), greaterThanOrEqualTo(4.5));
  });
}
