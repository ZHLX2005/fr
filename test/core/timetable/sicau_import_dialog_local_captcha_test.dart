// SicauImportDialog 本地直连路径（fr #181）——本地 fake，不连真认证站、不含凭据。
//
// 根因回顾：后端 47.110.80.47:81 实测从不返回 HTTP 428（坏凭据直接 401），
// 所以 fr #180 的验证码面板（只在 428 分支赋值 _captchaImage）永远不出现，
// 用户「更新后看不到验证码图片」。本轮新增本地直连路径：对话框直接向
// auth.sicau.edu.cn 取真实验证码图并解密渲染。
//
// 本文件用真实捕获的统一认证站验证码响应（AES-CBC 密文 fixture）喂 fake http，
// 断言对话框渲染出**真实尺寸（240x80）的验证码图**——不是 1x1 占位。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xiaodouzi_fr/core/timetable/data/timetable_repository.dart';
import 'package:xiaodouzi_fr/core/timetable/domain/models.dart';
import 'package:xiaodouzi_fr/core/timetable/presentation/timetable_store.dart';
import 'package:xiaodouzi_fr/core/timetable/service/config/anime_dsl_generator.dart';
import 'package:xiaodouzi_fr/core/timetable/service/config/sicau_import_dialog.dart';
import 'package:xiaodouzi_fr/core/timetable/service/config/sicau_sso.dart';
import 'package:xiaodouzi_fr/native/home_widget/timetable_widget_syncer.dart';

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

/// 本地直连 fake 的仓库：只记录 upsert，其余空实现。
class _FakeRepo implements TimetableRepository {
  final Map<String, List<CourseItem>> upserted = {};

  @override
  String get activeSpaceId => TimetableRepository.defaultSpaceId;

  @override
  Future<TimetableConfig> loadConfig() async => TimetableConfig.defaultConfig;

  @override
  Future<void> saveConfig(TimetableConfig config) async {}

  @override
  Future<Map<String, List<CourseItem>>> loadItems() async => {};

  @override
  Future<void> saveItems(List<CourseItem> items) async {}

  @override
  Future<void> upsertItems(String cellKey, List<CourseItem> items) async {
    upserted[cellKey] = items;
  }

  @override
  Future<void> deleteItem(String cellKey) async {}

  @override
  Future<void> clearItems() async {}

  @override
  Future<List<AnimeSeriesDraft>> loadAnimeSeries() async => [];

  @override
  Future<void> saveAnimeSeries(List<AnimeSeriesDraft> series) async {}

  @override
  Future<List<TimetableSpaceInfo>> listSpaces() async => const [
        TimetableSpaceInfo(id: TimetableRepository.defaultSpaceId, name: '默认'),
      ];

  @override
  Future<void> setActiveSpace(String spaceId) async {}

  @override
  Future<String> createSpace(String name) async =>
      TimetableRepository.defaultSpaceId;

  @override
  Future<void> renameSpace(String spaceId, String name) async {}

  @override
  Future<void> deleteSpace(String spaceId) async {}
}

/// 可编程的 fake SSO 后端：按 URL 路由 captcha/login；默认验证码错。
class FakeSsoBackend {
  FakeSsoBackend({this.captchaBody, this.loginResponder});

  Map<String, dynamic>? captchaBody;
  Map<String, dynamic> Function(int callIndex)? loginResponder;

  final List<Uri> requestUrls = [];
  final List<String> loginBodies = [];

  int get captchaCalls =>
      requestUrls.where((u) => u.path.endsWith('/api/v1/captcha')).length;
  int get loginCalls =>
      requestUrls.where((u) => u.path.endsWith('/api/v1/cas/login')).length;

  SicauSsoClient client() => SicauSsoClient(
        client: MockClient((req) async {
          requestUrls.add(req.url);
          if (req.url.path.endsWith('/api/v1/captcha')) {
            return _json(captchaBody ?? _captchaResp);
          }
          if (req.url.path.endsWith('/api/v1/cas/login')) {
            loginBodies.add(req.body);
            final responder = loginResponder;
            if (responder == null) {
              return _json({'code': 500, 'msg': '验证码错误'});
            }
            return _json(responder(loginBodies.length - 1));
          }
          return http.Response('not found', 404);
        }),
      );
}

/// 以生产同构方式打开对话框（showDialog 独立路由），返回 fake 仓库与容器。
Future<({ProviderContainer container, _FakeRepo repo})> _pumpDialog(
  WidgetTester tester, {
  required FakeSsoBackend sso,
  SicauDslFetcher? dslFetcher,
  SicauTimetablePoster? poster,
}) async {
  tester.view.physicalSize = const Size(420, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final repo = _FakeRepo();
  final container = ProviderContainer(overrides: [
    TimetableStore.repoProvider.overrideWithValue(repo),
    // store 构造要求注入 syncer（默认 provider 抛 UnimplementedError），测试用 Noop。
    TimetableStore.syncerProvider
        .overrideWithValue(const NoopTimetableWidgetSyncer()),
  ]);
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              child: const Text('open'),
              onPressed: () => showDialog<int>(
                context: ctx,
                builder: (_) => SicauImportDialog(
                  poster: poster ?? (_) async => http.Response('unused', 500),
                  ssoFactory: sso.client,
                  dslFetcher: dslFetcher,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return (container: container, repo: repo);
}

/// 用真实 codec 解码一个 ImageProvider，返回解码图像的宽高。
/// 必须在 tester.runAsync 里调用（FakeAsync 下 codec 解码会挂死，仓内既有教训）。
Future<({int width, int height})> resolveImageSize(ImageProvider provider) {
  final completer = Completer<({int width, int height})>();
  final stream = provider.resolve(const ImageConfiguration());
  late ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      stream.removeListener(listener);
      completer.complete((width: info.image.width, height: info.image.height));
    },
    onError: (e, s) {
      stream.removeListener(listener);
      completer.completeError(e, s);
    },
  );
  stream.addListener(listener);
  return completer.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const {
      'sicau_user_id': '202400000',
      'sicau_password': 'pw',
      'sicau_semester': '2026-2027-1',
    });
  });

  testWidgets('本地直连：点「教务直连取验证码」渲染真实 240x80 验证码图', (tester) async {
    final sso = FakeSsoBackend();
    await _pumpDialog(tester, sso: sso);

    // 初始无面板、无验证码字段
    expect(find.byKey(const Key('sicau-import-captcha-panel')), findsNothing);

    await tester.tap(find.byKey(const Key('sicau-import-local-fetch-btn')));
    await tester.pumpAndSettle();

    // 面板出现：图片 + 输入框 + 来源行
    expect(find.byKey(const Key('sicau-import-captcha-panel')), findsOneWidget);
    final imageFinder = find.byKey(const Key('sicau-import-captcha-image'));
    expect(imageFinder, findsOneWidget);
    expect(find.byKey(const Key('sicau-import-captcha-field')), findsOneWidget);
    expect(find.text('验证码来源：统一认证站直连'), findsOneWidget);

    // 真实渲染证明：Image.memory 走真实 codec 解出 240x80（1x1 占位会解成 1x1）。
    final image = tester.widget<Image>(imageFinder);
    final size = await tester.runAsync(() => resolveImageSize(image.image));
    expect(size, isNotNull);
    expect(size!.width, 240);
    expect(size.height, 80);

    // fake 后端确实收到 captcha 请求（带 appid）
    expect(sso.captchaCalls, 1);
    expect(sso.requestUrls.first.queryParameters['appid'], isNotNull);
  });

  testWidgets('本地直连：输入验证码提交走 login；验证码错自动换图并保留提示',
      (tester) async {
    final sso = FakeSsoBackend(); // login 默认回 验证码错误
    await _pumpDialog(tester, sso: sso);

    await tester.tap(find.byKey(const Key('sicau-import-local-fetch-btn')));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.byKey(const Key('sicau-import-captcha-field')), '9999');
    await tester.tap(find.text('提交验证码登录'));
    await tester.pumpAndSettle();

    expect(sso.loginCalls, 1);
    final body = jsonDecode(sso.loginBodies.first) as Map<String, dynamic>;
    expect(body['uuid'], _captchaResp['id']);
    expect(body['code'], '9999');
    expect(body['number'], '202400000');
    expect(body['password'], 'pw');

    // 验证码错 → 提示保留，面板仍在，且自动又取了一张新图
    expect(find.text('验证码错误'), findsWidgets);
    expect(find.byKey(const Key('sicau-import-captcha-image')), findsOneWidget);
    expect(sso.captchaCalls, 2);
  });

  testWidgets('本地直连：登录成功 → dslFetcher 回流 → 落库并关闭对话框', (tester) async {
    final sso = FakeSsoBackend(
      loginResponder: (_) => {
        'code': 200,
        'msg': 'ok',
        'data': {'st': 'ST-real-ticket', 'uuid': 'u1'}
      },
    );
    const dsl = '高等数学 @ 1 1 w1,2 10-A309 张老师\n';
    final fetched = <String>[];
    final h = await _pumpDialog(
      tester,
      sso: sso,
      dslFetcher: (st, semester) async {
        fetched.add('$st|$semester');
        return dsl;
      },
    );

    await tester.tap(find.byKey(const Key('sicau-import-local-fetch-btn')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('sicau-import-captcha-field')), '1234');
    await tester.tap(find.text('提交验证码登录'));
    await tester.pumpAndSettle();

    // dslFetcher 收到 st + 学期
    expect(fetched, ['ST-real-ticket|2026-2027-1']);
    // 对话框已 pop（回到 open 页），课程已落进仓库
    expect(find.byType(SicauImportDialog), findsNothing);
    expect(h.repo.upserted.values.expand((l) => l).length, 1); // 1 行 DSL = 1 条课程（w1,2 是周期列表）
  });

  testWidgets('未走本地时主按钮仍是后端路径；428 缺字段可读报错（#180 行为不变）',
      (tester) async {
    final sso = FakeSsoBackend();
    final bodies = <String>[];
    await _pumpDialog(
      tester,
      sso: sso,
      poster: (body) async {
        bodies.add(body);
        return http.Response.bytes(
          utf8.encode(jsonEncode({'error': 'captcha_required'})),
          428,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      },
    );

    await tester.tap(find.text('从教务系统导入'));
    await tester.pumpAndSettle();

    expect(find.text('验证码挑战响应缺少图片或 id 字段'), findsOneWidget);
    expect(bodies, hasLength(1));
    expect(find.byKey(const Key('sicau-import-captcha-image')), findsNothing);
    // 没有打任何本地直连请求
    expect(sso.requestUrls, isEmpty);
  });
}
