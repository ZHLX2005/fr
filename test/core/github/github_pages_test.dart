// GitHub 模块的端到端 widget 流程：
//
//   首页（个人 / 组织切换、筛选、分页、最新提交时间）
//   → 仓库页（提交列表、Actions 概览）
//   → Actions 页（状态筛选、展开 jobs）
//   → 设置页（保存 / 清除 token）
//
// MockClient 按真实 GitHub 路由返回固定数据，断言用户看到的信息与发出的请求。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/api/github/github.dart';
import 'package:xiaodouzi_fr/core/github/github.dart';

import 'github_test_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<GithubMock> pumpDashboard(
    WidgetTester tester, {
    VoidCallback? onOpenSettings,
  }) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final mock = GithubMock();
    final api = GithubApi(token: 'tok', client: mock.client);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: GithubDashboardPage(
          api: api,
          onOpenSettings: onOpenSettings ?? () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    return mock;
  }

  testWidgets('首页：个人 / 组织切换条 + 仓库行显示最新提交相对时间', (tester) async {
    final mock = await pumpDashboard(tester);

    expect(find.text('个人 · zhlx'), findsOneWidget);
    expect(find.text('acme'), findsOneWidget);
    expect(find.text('beta-lab'), findsOneWidget);
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);
    expect(find.text('2 个仓库'), findsOneWidget);

    // 仓库行的主时间是「最新提交时间」，不是 pushed_at（3 小时前）。
    expect(find.text('2 小时前'), findsOneWidget);
    expect(find.text('3 小时前'), findsNothing);
    // 提交首行作为副标题。
    expect(find.text('fix: 最新提交'), findsOneWidget);
    // 私有仓库有锁徽标（另有一颗「私有」筛选片，共两处）。
    expect(find.text('私有'), findsNWidgets(2));

    // 请求预算：账号 + 组织 1 个请求，仓库页 1 个请求；没有任何逐仓库的
    // /commits 补请求（最新提交随仓库节点一起返回）。
    expect(mock.graphqlOps.map((c) => c.operation).toList(), [
      'Viewer',
      'ViewerRepos',
    ]);
    expect(mock.requests.length, 2);
    expect(mock.ops('ViewerRepos').single.variables['first'], 20);
    expect(
      mock.ops('ViewerRepos').single.variables.containsKey('after'),
      isFalse,
    );
  });

  testWidgets('空仓库：没有最新提交时退回推送时间，tooltip 说明原因', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final mock = GithubMock()..noBranchRepos.add('beta');
    final api = GithubApi(token: 'tok', client: mock.client);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: GithubDashboardPage(api: api, onOpenSettings: () {}),
      ),
    );
    await tester.pumpAndSettle();

    // beta 没有提交（defaultBranchRef=null）→ 用 pushed_at（6 小时前），
    // 副标题退回仓库描述，而不是显示「刚刚」。
    expect(find.text('6 小时前'), findsOneWidget);
    expect(find.text('Beta project'), findsOneWidget);
    final tooltips = tester
        .widgetList<Tooltip>(find.byType(Tooltip))
        .map((t) => t.message ?? '')
        .toList();
    expect(tooltips.join(' | '), contains('暂无提交记录'));
  });

  testWidgets('切换组织：列表换成组织仓库，并走 organization(login) 查询', (tester) async {
    final mock = await pumpDashboard(tester);

    await tester.tap(find.byKey(const ValueKey('github-account-acme')));
    await tester.pumpAndSettle();

    expect(find.text('org-service'), findsOneWidget);
    expect(find.text('alpha'), findsNothing);
    expect(mock.ops('OrgRepos').single.variables['login'], 'acme');

    // 切回个人
    await tester.tap(find.byKey(const ValueKey('github-account-zhlx')));
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('org-service'), findsNothing);
  });

  testWidgets('筛选：搜索 + 可见性', (tester) async {
    await pumpDashboard(tester);

    await tester.enterText(find.byType(TextField), 'beta');
    await tester.pumpAndSettle();
    expect(find.text('chore: beta 更新'), findsOneWidget);
    expect(find.text('alpha'), findsNothing);
    expect(find.text('1 个仓库'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的仓库'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('github-visibility-private')));
    await tester.pumpAndSettle();
    expect(find.text('chore: beta 更新'), findsOneWidget);
    expect(find.text('alpha'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('github-visibility-public')));
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('chore: beta 更新'), findsNothing);
  });

  testWidgets('分页：加载更多追加下一页并显示到底文案', (tester) async {
    final mock = await pumpDashboard(tester);

    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();

    expect(find.text('gamma'), findsOneWidget);
    expect(find.text('已到最后一页 · 共 3 项'), findsOneWidget);
    final viewerReposCalls = mock.ops('ViewerRepos');
    expect(viewerReposCalls.length, 2);
    expect(viewerReposCalls.last.variables['after'], 'cursor-personal-2');
  });

  testWidgets('仓库页 → Actions 页：提交、run 筛选、展开 jobs', (tester) async {
    final mock = await pumpDashboard(tester);

    await tester.tap(find.text('alpha'));
    await tester.pumpAndSettle();

    expect(find.text('zhlx/alpha'), findsOneWidget);
    expect(find.text('最近提交'), findsOneWidget);
    expect(find.text('fix: 最新提交'), findsOneWidget);
    expect(find.text('main'), findsWidgets);
    expect(find.text('7'), findsWidgets);
    expect(find.text('CI'), findsOneWidget);
    expect(find.text('成功'), findsWidgets);

    // 提交列表游标分页：加载更多带上一页 endCursor
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(find.text('chore: 第二页提交'), findsOneWidget);
    expect(find.text('已到最后一页 · 共 3 项'), findsOneWidget);
    expect(mock.ops('RepoCommits').last.variables['after'], 'commit-cursor-2');

    // 查看全部 Actions
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('Actions · alpha'), findsOneWidget);
    expect(find.text('CI'), findsOneWidget);
    expect(find.text('Release'), findsOneWidget);
    expect(find.text('进行中'), findsNWidgets(2)); // 筛选片 + run 状态

    // 分页：加载更多追加第二页
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(find.text('Docs'), findsOneWidget);
    expect(find.text('已到最后一页 · 共 3 项'), findsOneWidget);

    // 状态筛选：请求带 status=failure
    await tester.tap(find.byKey(const ValueKey('github-run-filter-failure')));
    await tester.pumpAndSettle();
    expect(
      mock.calls
          .where((u) => u.path == '/repos/zhlx/alpha/actions/runs')
          .last
          .queryParameters['status'],
      'failure',
    );
    expect(find.text('Release'), findsOneWidget);

    // 展开 run → 懒加载 jobs
    await tester.tap(find.text('Release'));
    await tester.pumpAndSettle();
    expect(find.text('deploy'), findsOneWidget);
    expect(
      mock.calls.any((u) => u.path == '/repos/zhlx/alpha/actions/runs/22/jobs'),
      isTrue,
    );
  });

  testWidgets('无效 Token：首页给出错误并提供「检查 Token」入口', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var openedSettings = false;
    final mock = GithubMock()..failViewer = true;
    final api = GithubApi(token: 'bad', client: mock.client);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: GithubDashboardPage(
          api: api,
          onOpenSettings: () => openedSettings = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bad credentials'), findsOneWidget);
    await tester.tap(find.text('检查 Token'));
    expect(openedSettings, isTrue);
  });

  testWidgets('设置页：保存 Token 写入本机并回调', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    String? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: GithubSettingsPage(
          initialToken: '',
          onTokenChanged: (token) => saved = token,
          showBack: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('连接 GitHub'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '  ghp_newtoken  ');
    await tester.tap(find.text('保存并进入'));
    await tester.pumpAndSettle();

    expect(saved, 'ghp_newtoken');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(GithubTokenStore.prefKey), 'ghp_newtoken');
  });

  testWidgets('设置页：已有 Token 时可清除', (tester) async {
    SharedPreferences.setMockInitialValues({
      GithubTokenStore.prefKey: 'ghp_old',
    });
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    String? saved = 'ghp_old';
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: GithubSettingsPage(
          initialToken: 'ghp_old',
          onTokenChanged: (token) => saved = token,
          showBack: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('GitHub 设置'), findsOneWidget);
    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();

    expect(saved, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(GithubTokenStore.prefKey), isFalse);
  });
}
