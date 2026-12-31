// GitHub API 层：GraphQL 游标 / 查询参数 / REST 页码分页 / 错误语义。
//
// 这层是唯一允许发 HTTP 的地方，参数写错不会在 UI 上立刻暴露（只是列表空或
// 多打请求），所以逐条断言请求形状。

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaodouzi_fr/api/github/github.dart';

import 'github_test_fixtures.dart';

void main() {
  group('parseNextPage', () {
    test('取 rel="next" 的页码', () {
      const link =
          '<https://api.github.com/user/repos?page=2&per_page=20>; rel="next", '
          '<https://api.github.com/user/repos?page=5&per_page=20>; rel="last"';
      expect(parseNextPage(link), 2);
    });

    test('没有 next 或没有头 → null', () {
      expect(parseNextPage(null), isNull);
      expect(parseNextPage(''), isNull);
      expect(
        parseNextPage('<https://api.github.com/user/repos?page=1>; rel="prev"'),
        isNull,
      );
    });
  });

  group('GraphQL 账号快照', () {
    test('viewer 一次请求拿到用户 + 组织，带 Bearer 与 JSON body', () async {
      String? authHeader;
      String? contentType;
      late Map<String, dynamic> body;
      final api = GithubApi(
        token: 'tok',
        client: MockClient((request) async {
          authHeader = request.headers['Authorization'];
          contentType = request.headers['Content-Type'];
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'data': {
                'viewer': {
                  'login': 'zhlx',
                  'name': 'Zhao',
                  'organizations': {
                    'nodes': [
                      {'login': 'acme', 'description': 'Acme org'},
                    ],
                  },
                },
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final snapshot = await api.graphql.viewer();
      expect(snapshot.user.login, 'zhlx');
      expect(snapshot.user.name, 'Zhao');
      expect(snapshot.orgs.single.login, 'acme');
      expect(authHeader, 'Bearer tok');
      expect(contentType, contains('application/json'));
      expect((body['query'] as String), contains('organizations(first'));
    });

    test('viewer 401 → GithubApiException', () async {
      final mock = GithubMock()..failViewer = true;
      final api = GithubApi(token: 'bad', client: mock.client);

      expect(
        () => api.graphql.viewer(),
        throwsA(
          isA<GithubApiException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.message, 'message', 'Bad credentials'),
        ),
      );
    });

    test('GraphQL 200 但带 errors → 抛出首条 message', () async {
      final api = GithubApi(
        token: 'tok',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'data': null,
              'errors': [
                {'message': 'Could not resolve to an Organization'},
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
      );

      expect(
        () => api.graphql.orgRepos('nope'),
        throwsA(
          isA<GithubApiException>().having(
            (e) => e.message,
            'message',
            'Could not resolve to an Organization',
          ),
        ),
      );
    });
  });

  group('GraphQL 仓库（游标分页）', () {
    test('viewerRepos：first=20、首页不带 after，仓库自带最新提交', () async {
      final mock = GithubMock();
      final api = GithubApi(token: 'tok', client: mock.client);

      final page = await api.graphql.viewerRepos();
      expect(page.items.length, 2);
      expect(page.nextCursor, 'cursor-personal-2');

      final alpha = page.items.first;
      expect(alpha.fullName, 'zhlx/alpha');
      expect(alpha.private, isFalse);
      expect(alpha.stars, 3);
      expect(alpha.latestCommit, isNotNull);
      expect(alpha.latestCommit!.shortSha, 'abcdef1');
      expect(alpha.latestCommit!.summary, 'fix: 最新提交');
      expect(alpha.latestCommit!.authorLogin, 'zhlx');
      expect(alpha.latestCommit!.date, isNotNull);
      expect(alpha.lastActivityAt, alpha.latestCommit!.date);

      final call = mock.ops('ViewerRepos').single;
      expect(call.variables['first'], 20);
      expect(call.variables.containsKey('after'), isFalse);
      // 全程只有这一个请求，没有逐仓库的 /commits。
      expect(mock.requests.length, 1);
    });

    test('viewerRepos：第二页带 after=endCursor，末页 nextCursor 为 null', () async {
      final mock = GithubMock();
      final api = GithubApi(token: 'tok', client: mock.client);

      final page = await api.graphql.viewerRepos(after: 'cursor-personal-2');
      expect(page.items.single.name, 'gamma');
      expect(page.nextCursor, isNull);
      expect(page.hasMore, isFalse);
      expect(
        mock.ops('ViewerRepos').single.variables['after'],
        'cursor-personal-2',
      );
    });

    test('orgRepos：走 organization(login) 查询并带 login 变量', () async {
      final mock = GithubMock();
      final api = GithubApi(token: 'tok', client: mock.client);

      final page = await api.graphql.orgRepos('acme');
      expect(page.items.single.fullName, 'acme/org-service');
      expect(page.items.single.latestCommit!.summary, 'chore: org-service 更新');
      expect(page.nextCursor, isNull);

      final call = mock.ops('OrgRepos').single;
      expect(call.variables['login'], 'acme');
      expect(call.variables['first'], 20);
    });

    test('空仓库（defaultBranchRef 为 null）→ latestCommit 为空', () async {
      final mock = GithubMock()..noBranchRepos.add('beta');
      final api = GithubApi(token: 'tok', client: mock.client);

      final page = await api.graphql.viewerRepos();
      final beta = page.items.firstWhere((r) => r.name == 'beta');
      expect(beta.latestCommit, isNull);
      // 时间兜底回 pushedAt。
      expect(beta.lastActivityAt, beta.pushedAt);
    });
  });

  group('GraphQL 提交（游标分页）', () {
    test('repoCommits：解析节点 + 返回 nextCursor', () async {
      final mock = GithubMock();
      final api = GithubApi(token: 'tok', client: mock.client);

      final page = await api.graphql.repoCommits(owner: 'zhlx', repo: 'alpha');
      expect(page.items.length, 2);
      expect(page.items.first.sha, 'abcdef1234567890');
      expect(page.items.first.summary, 'fix: 最新提交');
      expect(page.items.first.authorName, 'zhlx');
      expect(page.nextCursor, 'commit-cursor-2');

      final call = mock.ops('RepoCommits').single;
      expect(call.variables['owner'], 'zhlx');
      expect(call.variables['name'], 'alpha');
      expect(call.variables['first'], 20);
      expect(call.variables.containsKey('after'), isFalse);
    });

    test('repoCommits：第二页带 after，末页 nextCursor 为 null', () async {
      final mock = GithubMock();
      final api = GithubApi(token: 'tok', client: mock.client);

      final page = await api.graphql.repoCommits(
        owner: 'zhlx',
        repo: 'alpha',
        after: 'commit-cursor-2',
      );
      expect(page.items.single.summary, 'chore: 第二页提交');
      expect(page.nextCursor, isNull);
      expect(
        mock.ops('RepoCommits').single.variables['after'],
        'commit-cursor-2',
      );
    });

    test('空仓库：history 缺失 → 空页而不是报错', () async {
      final api = GithubApi(
        token: 'tok',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'data': {
                'repository': {'defaultBranchRef': null},
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
      );

      final page = await api.graphql.repoCommits(owner: 'zhlx', repo: 'empty');
      expect(page.items, isEmpty);
      expect(page.hasMore, isFalse);
    });
  });

  group('REST 仓库详情 / Actions', () {
    test('仓库详情解析 stars / forks / 分支', () async {
      final mock = GithubMock();
      final api = GithubApi(token: 'tok', client: mock.client);

      final repo = await api.repos.get(owner: 'zhlx', repo: 'alpha');
      expect(repo.stars, 7);
      expect(repo.forks, 2);
      expect(repo.defaultBranch, 'main');
      expect(repo.description, 'Alpha project');
      expect(mock.calls.single.path, '/repos/zhlx/alpha');
    });

    test('listRuns：解析 workflow_runs、Link 下一页，只在筛选时带 status', () async {
      final mock = GithubMock();
      final api = GithubApi(token: 'tok', client: mock.client);

      final all = await api.actions.listRuns(owner: 'zhlx', repo: 'alpha');
      expect(all.items.length, 2);
      expect(all.items.first.name, 'CI');
      expect(all.items.last.isCompleted, isFalse);
      expect(all.nextPage, 2);
      expect(mock.calls.single.queryParameters.containsKey('status'), isFalse);

      final second = await api.actions.listRuns(
        owner: 'zhlx',
        repo: 'alpha',
        page: 2,
      );
      expect(second.items.single.name, 'Docs');
      expect(second.hasMore, isFalse);

      final failed = await api.actions.listRuns(
        owner: 'zhlx',
        repo: 'alpha',
        filter: WorkflowRunFilter.failure,
      );
      expect(failed.items.single.conclusion, 'failure');
      expect(mock.calls.last.queryParameters['status'], 'failure');
    });

    test('listJobs 走 run 子路径并解析 job', () async {
      final mock = GithubMock();
      final api = GithubApi(token: 'tok', client: mock.client);

      final jobs = await api.actions.listJobs(
        owner: 'zhlx',
        repo: 'alpha',
        runId: 11,
      );
      expect(jobs.map((e) => e.name), ['analyze', 'test']);
      expect(jobs.last.conclusion, 'failure');
      expect(mock.calls.single.path, '/repos/zhlx/alpha/actions/runs/11/jobs');
    });
  });

  group('错误语义', () {
    test('REST 401 保留 GitHub 的 message', () async {
      final api = GithubApi(
        token: 'bad',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({'message': 'Bad credentials'}),
            401,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
      );

      expect(
        () => api.actions.listRuns(owner: 'zhlx', repo: 'alpha'),
        throwsA(
          isA<GithubApiException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.message, 'message', 'Bad credentials')
              .having((e) => e.isRateLimited, 'isRateLimited', isFalse),
        ),
      );
    });

    test('请求超时 → GithubApiException(408)，不会永远挂起', () async {
      expect(
        () => sendGithubRequest(
          Future.delayed(
            const Duration(milliseconds: 80),
            () => http.Response('', 200),
          ),
          timeout: const Duration(milliseconds: 5),
        ),
        throwsA(
          isA<GithubApiException>()
              .having((e) => e.statusCode, 'statusCode', 408)
              .having((e) => e.message, 'message', contains('超时')),
        ),
      );
    });

    test('连接失败（ClientException）→ 友好文案的 GithubApiException', () async {
      final api = GithubApi(
        token: 'tok',
        client: MockClient(
          (_) async => throw http.ClientException('Connection closed'),
        ),
      );

      expect(
        () => api.actions.listRuns(owner: 'zhlx', repo: 'alpha'),
        throwsA(
          isA<GithubApiException>()
              .having((e) => e.statusCode, 'statusCode', 0)
              .having((e) => e.message, 'message', contains('无法连接 GitHub')),
        ),
      );
    });

    test('非 ASCII 的 error message 按 UTF-8 解码，不出现乱码', () async {
      final api = GithubApi(
        token: 'tok',
        client: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(jsonEncode({'message': '仓库访问被拒绝'})),
            403,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
      );

      expect(
        () => api.actions.listRuns(owner: 'zhlx', repo: 'alpha'),
        throwsA(
          isA<GithubApiException>().having(
            (e) => e.message,
            'message',
            '仓库访问被拒绝',
          ),
        ),
      );
    });

    test('403 + 配额为 0 → 速率限制，并给出重置时间（GraphQL / REST 同规则）', () async {
      final resetSeconds =
          DateTime.now()
              .add(const Duration(minutes: 30))
              .millisecondsSinceEpoch ~/
          1000;
      final api = GithubApi(
        token: 'tok',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({'message': 'API rate limit exceeded'}),
            403,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'x-ratelimit-remaining': '0',
              'x-ratelimit-reset': '$resetSeconds',
            },
          ),
        ),
      );

      final matcher = isA<GithubApiException>()
          .having((e) => e.isRateLimited, 'isRateLimited', isTrue)
          .having((e) => e.message, 'message', contains('速率限制'))
          .having((e) => e.rateLimitResetAt, 'resetAt', isNotNull);
      expect(() => api.graphql.viewerRepos(), throwsA(matcher));
      expect(
        () => api.actions.listRuns(owner: 'zhlx', repo: 'alpha'),
        throwsA(matcher),
      );
    });

    test('403 但配额还在（权限不足）不算速率限制', () async {
      final api = GithubApi(
        token: 'tok',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({'message': 'Resource not accessible by integration'}),
            403,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'x-ratelimit-remaining': '4999',
            },
          ),
        ),
      );

      expect(
        () => api.actions.listRuns(owner: 'zhlx', repo: 'alpha'),
        throwsA(
          isA<GithubApiException>()
              .having((e) => e.isRateLimited, 'isRateLimited', isFalse)
              .having((e) => e.message, 'message', contains('not accessible')),
        ),
      );
    });
  });
}
