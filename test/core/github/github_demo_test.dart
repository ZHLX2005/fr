// GitHub 入口壳（GithubDemo）的 token 门禁流程：
//
//   无 token → 凭据页 → 保存 → 首页（账号快照来自注入的 MockClient）
//   → 设置页 → 清除 → 回到凭据页
//
// 只验证 token 存取与 API 重建的接线，接口细节在 github_pages_test / github_api_test。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/api/github/github.dart';
import 'package:xiaodouzi_fr/core/github/github.dart';
import 'package:xiaodouzi_fr/lab/demos/github_demo.dart';

import 'github_test_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('无 token → 保存 → 首页；设置页清除 → 回凭据页', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final mock = GithubMock();
    final demo = GithubDemo(
      apiFactory: (token) => GithubApi(token: token, client: mock.client),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Builder(builder: (context) => demo.buildPage(context)),
      ),
    );
    await tester.pumpAndSettle();

    // 没有 token：先停在凭据页，不发任何 GitHub 请求。
    expect(find.text('连接 GitHub'), findsOneWidget);
    expect(mock.requests, isEmpty);

    await tester.enterText(find.byType(TextField), 'ghp_demo_token');
    await tester.tap(find.text('保存并进入'));
    await tester.pumpAndSettle();

    // token 已落盘，首页用新 token 拉账号并显示个人身份。
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(GithubTokenStore.prefKey), 'ghp_demo_token');
    expect(find.text('个人 · zhlx'), findsOneWidget);
    expect(find.text('alpha'), findsOneWidget);
    expect(mock.ops('Viewer').length, 1);

    // 右上角设置 → 设置页 → 清除 → 回到凭据页。
    await tester.tap(find.byTooltip('Token 设置'));
    await tester.pumpAndSettle();
    expect(find.text('GitHub 设置'), findsOneWidget);

    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    expect(find.text('连接 GitHub'), findsOneWidget);
    expect(prefs.containsKey(GithubTokenStore.prefKey), isFalse);
  });

  testWidgets('已有 token：直接进首页', (tester) async {
    SharedPreferences.setMockInitialValues({
      GithubTokenStore.prefKey: 'ghp_saved',
    });
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final mock = GithubMock();
    final demo = GithubDemo(
      apiFactory: (token) => GithubApi(token: token, client: mock.client),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Builder(builder: (context) => demo.buildPage(context)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('个人 · zhlx'), findsOneWidget);
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('连接 GitHub'), findsNothing);
  });
}
