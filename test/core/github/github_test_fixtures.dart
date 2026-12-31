// GitHub 测试夹具：一个按路由分发的 MockClient + 固定数据。
//
// 路由分两类：
// - POST /graphql —— 账号快照、仓库列表、提交列表（游标分页，记录 operation 与变量）；
// - REST —— 仓库详情、Actions runs / jobs（页码分页，Link 头模拟真实行为）。
//
// 所有时间都相对「测试开始的 testNow」构造，保证相对时间文案稳定。

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final DateTime testNow = DateTime.now().toUtc();

String iso(DateTime time) => time.toIso8601String();

/// GraphQL 调用记录（operation 名 + variables）。
class GqlCall {
  const GqlCall(this.operation, this.variables);

  final String operation;
  final Map<String, dynamic> variables;

  @override
  String toString() => '$operation($variables)';
}

Map<String, dynamic> commitNodeJson({
  required String sha,
  required String message,
  String author = 'zhlx',
  Duration ago = const Duration(hours: 2, minutes: 30),
}) => {
  'oid': sha,
  'messageHeadline': message,
  'committedDate': iso(testNow.subtract(ago)),
  'url': 'https://github.com/zhlx/alpha/commit/$sha',
  'author': {
    'name': author,
    'user': {'login': author},
  },
};

/// GraphQL `Repository` 节点。
Map<String, dynamic> repoNodeJson({
  required int id,
  required String owner,
  required String name,
  String? description,
  bool private = false,
  bool fork = false,
  bool archived = false,
  bool hasBranch = true,
  String branch = 'main',
  String? language = 'Dart',
  int stars = 0,
  int forks = 0,
  Duration pushedAgo = const Duration(hours: 3),
  Map<String, dynamic>? latestCommit,
}) => {
  'id': 'R_kgDO$id',
  'name': name,
  'nameWithOwner': '$owner/$name',
  'owner': {'login': owner},
  'description': description,
  'isPrivate': private,
  'isFork': fork,
  'isArchived': archived,
  'defaultBranchRef': hasBranch
      ? {'name': branch, 'target': latestCommit}
      : null,
  'primaryLanguage': language == null ? null : {'name': language},
  'stargazerCount': stars,
  'forkCount': forks,
  'pushedAt': iso(testNow.subtract(pushedAgo)),
  'updatedAt': iso(testNow.subtract(pushedAgo)),
  'url': 'https://github.com/$owner/$name',
};

Map<String, dynamic> runJson({
  required int id,
  required String name,
  String status = 'completed',
  String? conclusion = 'success',
  String branch = 'main',
  String event = 'push',
  int runNumber = 1,
  String sha = 'abcdef1234567890',
  String? actor = 'zhlx',
  Duration ago = const Duration(minutes: 40),
}) => {
  'id': id,
  'name': name,
  'display_title': 'feat: run $runNumber',
  'status': status,
  'conclusion': conclusion,
  'head_branch': branch,
  'event': event,
  'run_number': runNumber,
  'head_sha': sha,
  'actor': actor == null ? null : {'login': actor},
  'created_at': iso(testNow.subtract(ago)),
  'updated_at': iso(testNow.subtract(ago)),
  'html_url': 'https://github.com/zhlx/alpha/actions/runs/$id',
};

Map<String, dynamic> jobJson({
  required int id,
  required String name,
  String status = 'completed',
  String? conclusion = 'success',
}) => {
  'id': id,
  'name': name,
  'status': status,
  'conclusion': conclusion,
  'started_at': iso(testNow.subtract(const Duration(minutes: 3))),
  'completed_at': iso(testNow.subtract(const Duration(minutes: 1))),
  'html_url': 'https://github.com/zhlx/alpha/actions/runs/1/job/$id',
};

/// 个人仓库第一页（alpha / beta）与游标页（gamma）；组织 acme / beta-lab。
class GithubMock {
  GithubMock();

  /// 所有请求（REST + GraphQL），按到达顺序。
  final List<http.Request> requests = [];

  /// GraphQL 调用记录（operation 名 + 变量），用于断言游标 / 筛选参数。
  final List<GqlCall> graphqlOps = [];

  /// 这些仓库的节点返回 `defaultBranchRef: null`（空仓库：没有提交）。
  final Set<String> noBranchRepos = {};

  /// viewer 查询失败（模拟 401）。
  bool failViewer = false;

  /// 个人仓库第二页（带 after 的请求）返回 403（校验「加载更多」失败保留列表）。
  bool failViewerReposAfterCursor = false;

  /// 设置后，OrgRepos 请求挂起直到 complete（模拟慢请求，校验竞态丢弃）。
  Completer<void>? orgReposGate;

  /// 下一次 run 11 的 jobs 请求返回 500，之后恢复正常（校验展开失败可重试）。
  bool failJobsOnce = false;

  /// 这些组织的仓库查询返回 GraphQL errors（校验组织失败可切回个人恢复）。
  final Set<String> failOrgRepos = {};

  /// 下一次仓库提交历史查询返回 500（校验仓库页提交区行内错误可重试）。
  bool failCommitsOnce = false;

  /// 下一次 Actions 第二页请求返回 500（校验 Actions 加载更多失败可重试）。
  bool failRunsPage2Once = false;

  late final http.Client client = MockClient((request) async {
    requests.add(request);
    return _handle(request);
  });

  List<Uri> get calls => requests.map((r) => r.url).toList();

  List<GqlCall> ops(String operation) =>
      graphqlOps.where((c) => c.operation == operation).toList();

  http.Response _json(Object payload, {Map<String, String>? headers}) =>
      http.Response(
        jsonEncode(payload),
        200,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          ...?headers,
        },
      );

  http.Response _graphql(Map<String, dynamic> data) => _json({'data': data});

  Future<http.Response> _handle(http.Request request) async {
    if (request.url.path == '/graphql') {
      return _handleGraphql(request);
    }
    return _handleRest(request);
  }

  Future<http.Response> _handleGraphql(http.Request request) async {
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final query = body['query'] as String? ?? '';
    final variables = (body['variables'] as Map<String, dynamic>? ?? const {});

    if (query.contains('organizations(first')) {
      graphqlOps.add(GqlCall('Viewer', variables));
      if (failViewer) {
        return http.Response(
          jsonEncode({'message': 'Bad credentials'}),
          401,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return _graphql({
        'viewer': {
          'login': 'zhlx',
          'name': 'Zhao Liuxue',
          'avatarUrl': null,
          'url': 'https://github.com/zhlx',
          'organizations': {
            'nodes': [
              {'login': 'acme', 'description': 'Acme org', 'url': null},
              {'login': 'beta-lab', 'description': 'Beta lab', 'url': null},
            ],
          },
        },
      });
    }

    if (query.contains('query ViewerRepos')) {
      graphqlOps.add(GqlCall('ViewerRepos', variables));
      final after = variables['after'] as String?;
      if (after != null && failViewerReposAfterCursor) {
        return http.Response(
          jsonEncode({'message': 'Resource not accessible'}),
          403,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (after == null) {
        return _graphql({
          'viewer': {
            'repositories': {
              'pageInfo': {
                'hasNextPage': true,
                'endCursor': 'cursor-personal-2',
              },
              'nodes': [
                repoNodeJson(
                  id: 1,
                  owner: 'zhlx',
                  name: 'alpha',
                  description: 'Alpha project',
                  stars: 3,
                  forks: 1,
                  pushedAgo: const Duration(hours: 3),
                  latestCommit: commitNodeJson(
                    sha: 'abcdef1234567890',
                    message: 'fix: 最新提交',
                  ),
                ),
                repoNodeJson(
                  id: 2,
                  owner: 'zhlx',
                  name: 'beta',
                  description: 'Beta project',
                  private: true,
                  pushedAgo: const Duration(hours: 6),
                  hasBranch: !noBranchRepos.contains('beta'),
                  latestCommit: commitNodeJson(
                    sha: 'fedcba9876543210',
                    message: 'chore: beta 更新',
                    ago: const Duration(hours: 5, minutes: 30),
                  ),
                ),
              ],
            },
          },
        });
      }
      return _graphql({
        'viewer': {
          'repositories': {
            'pageInfo': {'hasNextPage': false, 'endCursor': null},
            'nodes': [
              repoNodeJson(
                id: 3,
                owner: 'zhlx',
                name: 'gamma',
                description: 'Gamma project',
                fork: true,
                pushedAgo: const Duration(hours: 26),
                latestCommit: commitNodeJson(
                  sha: '0123456789abcdef',
                  message: 'chore: gamma 更新',
                  ago: const Duration(days: 1, hours: 2),
                ),
              ),
            ],
          },
        },
      });
    }

    if (query.contains('query OrgRepos')) {
      graphqlOps.add(GqlCall('OrgRepos', variables));
      final gate = orgReposGate;
      if (gate != null) await gate.future;
      final login = variables['login'] as String?;
      if (failOrgRepos.contains(login)) {
        return http.Response(
          jsonEncode({
            'data': null,
            'errors': [
              {'message': 'Could not resolve to an Organization'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      final nodes = switch (login) {
        'acme' => [
          repoNodeJson(
            id: 10,
            owner: 'acme',
            name: 'org-service',
            description: 'Acme service',
            pushedAgo: const Duration(hours: 4),
            latestCommit: commitNodeJson(
              sha: 'aaaaaaa1111111',
              message: 'chore: org-service 更新',
              ago: const Duration(hours: 3, minutes: 30),
            ),
          ),
        ],
        'beta-lab' => [
          repoNodeJson(
            id: 11,
            owner: 'beta-lab',
            name: 'lab-tool',
            description: 'Lab tool',
            pushedAgo: const Duration(days: 2),
            latestCommit: commitNodeJson(
              sha: 'bbbbbbb2222222',
              message: 'chore: lab-tool 更新',
              ago: const Duration(days: 2, hours: 1),
            ),
          ),
        ],
        _ => <Map<String, dynamic>>[],
      };
      return _graphql({
        'organization': {
          'repositories': {
            'pageInfo': {'hasNextPage': false, 'endCursor': null},
            'nodes': nodes,
          },
        },
      });
    }

    if (query.contains('query RepoCommits')) {
      graphqlOps.add(GqlCall('RepoCommits', variables));
      final name = variables['name'] as String?;
      final after = variables['after'] as String?;
      if (noBranchRepos.contains(name)) {
        return _graphql({
          'repository': {'defaultBranchRef': null},
        });
      }
      if (failCommitsOnce) {
        failCommitsOnce = false;
        return http.Response(
          jsonEncode({'message': 'Server Error'}),
          500,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (name == 'alpha') {
        if (after == null) {
          return _graphql({
            'repository': {
              'defaultBranchRef': {
                'target': {
                  'history': {
                    'pageInfo': {
                      'hasNextPage': true,
                      'endCursor': 'commit-cursor-2',
                    },
                    'nodes': [
                      commitNodeJson(
                        sha: 'abcdef1234567890',
                        message: 'fix: 最新提交',
                      ),
                      commitNodeJson(
                        sha: '1234567890abcdef',
                        message: 'feat: 上一条提交',
                        ago: const Duration(days: 1, hours: 2),
                      ),
                    ],
                  },
                },
              },
            },
          });
        }
        return _graphql({
          'repository': {
            'defaultBranchRef': {
              'target': {
                'history': {
                  'pageInfo': {'hasNextPage': false, 'endCursor': null},
                  'nodes': [
                    commitNodeJson(
                      sha: '9999999999999999',
                      message: 'chore: 第二页提交',
                      ago: const Duration(days: 3),
                    ),
                  ],
                },
              },
            },
          },
        });
      }
      return _graphql({
        'repository': {
          'defaultBranchRef': {
            'target': {
              'history': {
                'pageInfo': {'hasNextPage': false, 'endCursor': null},
                'nodes': [
                  commitNodeJson(
                    sha: 'fedcba9876543210',
                    message: 'chore: $name 更新',
                    ago: const Duration(hours: 5, minutes: 30),
                  ),
                ],
              },
            },
          },
        },
      });
    }

    return http.Response(
      jsonEncode({'message': 'unknown graphql operation'}),
      400,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  Future<http.Response> _handleRest(http.Request request) async {
    final path = request.url.path;
    final query = request.url.queryParameters;

    if (path == '/repos/zhlx/alpha') {
      return _json({
        'id': 1,
        'name': 'alpha',
        'full_name': 'zhlx/alpha',
        'owner': {'login': 'zhlx'},
        'description': 'Alpha project',
        'private': false,
        'default_branch': 'main',
        'language': 'Dart',
        'stargazers_count': 7,
        'forks_count': 2,
        'pushed_at': iso(testNow.subtract(const Duration(hours: 3))),
        'updated_at': iso(testNow.subtract(const Duration(hours: 3))),
        'html_url': 'https://github.com/zhlx/alpha',
      });
    }

    if (path == '/repos/zhlx/alpha/actions/runs') {
      final page = int.tryParse(query['page'] ?? '1') ?? 1;
      if (query['status'] == 'failure') {
        return _json({
          'total_count': 1,
          'workflow_runs': [
            runJson(
              id: 22,
              name: 'Release',
              conclusion: 'failure',
              runNumber: 22,
            ),
          ],
        });
      }
      if (page == 2) {
        if (failRunsPage2Once) {
          failRunsPage2Once = false;
          return http.Response(
            jsonEncode({'message': 'Server Error'}),
            500,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return _json({
          'total_count': 3,
          'workflow_runs': [
            runJson(id: 13, name: 'Docs', conclusion: 'skipped', runNumber: 13),
          ],
        });
      }
      return _json(
        {
          'total_count': 3,
          'workflow_runs': [
            runJson(id: 11, name: 'CI'),
            runJson(
              id: 12,
              name: 'Release',
              status: 'in_progress',
              conclusion: null,
              runNumber: 12,
            ),
          ],
        },
        headers: {
          'link':
              '<https://api.github.com/repos/zhlx/alpha/actions/runs?page=2>; '
              'rel="next"',
        },
      );
    }

    if (path == '/repos/zhlx/alpha/actions/runs/22/jobs') {
      return _json({
        'total_count': 1,
        'jobs': [jobJson(id: 3, name: 'deploy', conclusion: 'failure')],
      });
    }
    if (path == '/repos/zhlx/alpha/actions/runs/11/jobs') {
      if (failJobsOnce) {
        failJobsOnce = false;
        return http.Response(
          jsonEncode({'message': 'Server Error'}),
          500,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return _json({
        'total_count': 2,
        'jobs': [
          jobJson(id: 1, name: 'analyze'),
          jobJson(id: 2, name: 'test', conclusion: 'failure'),
        ],
      });
    }

    final runMatch = RegExp(
      r'^/repos/[^/]+/[^/]+/actions/runs$',
    ).firstMatch(path);
    if (runMatch != null) {
      return _json({'total_count': 0, 'workflow_runs': []});
    }

    return http.Response(
      jsonEncode({'message': 'Not Found'}),
      404,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}
