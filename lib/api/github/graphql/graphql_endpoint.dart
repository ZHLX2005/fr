import 'dart:convert';

import 'package:http/http.dart' as http;

import '../github_config.dart';
import '../github_exception.dart';
import '../github_page.dart';
import '../repos/repos_models.dart';
import '../users/users_models.dart';

/// GitHub GraphQL 端点 —— 首页仓库列表、提交列表与账号快照。
///
/// 为什么仓库/提交走 GraphQL 而不是 REST：
/// - **游标分页**：`after: endCursor` 是真正的不透明游标，翻页不重扫前 N 条；
/// - **单请求拿齐**：仓库列表直接带 `defaultBranchRef.target`（最新提交的
///   sha / 标题 / 时间 / 作者），一页 1 个请求；REST 只能拿到 `pushed_at`，
///   要精确时间就得每个仓库再查一次 `/commits`（一页 20 个仓库 = 21 个请求）。
/// - 账号与组织合成 1 个 `viewer` 请求（REST 要 `/user` + `/user/orgs` 两个）。
///
/// Actions 不在这里：GitHub GraphQL schema 没有 workflow runs 字段，只能走 REST。
class GithubGraphqlEndpoint {
  GithubGraphqlEndpoint({required this.token, http.Client? client})
    : _client = client ?? http.Client();

  final String token;
  final http.Client _client;

  static const int defaultFirst = 20;

  static const String _repoFields = '''
fragment RepoFields on Repository {
  id
  name
  nameWithOwner
  owner { login }
  description
  isPrivate
  isFork
  isArchived
  defaultBranchRef {
    name
    target {
      ... on Commit {
        oid
        messageHeadline
        committedDate
        url
        author { name user { login } }
      }
    }
  }
  primaryLanguage { name }
  stargazerCount
  forkCount
  pushedAt
  updatedAt
  url
}
''';

  static const String _viewerQuery = '''
query Viewer {
  viewer {
    login
    name
    avatarUrl
    url
    organizations(first: 100) {
      nodes { login description avatarUrl url }
    }
  }
}
''';

  static const String _viewerReposQuery = '''
query ViewerRepos(\$first: Int!, \$after: String) {
  viewer {
    repositories(
      first: \$first
      after: \$after
      affiliations: [OWNER]
      ownerAffiliations: [OWNER]
      orderBy: {field: PUSHED_AT, direction: DESC}
    ) {
      pageInfo { hasNextPage endCursor }
      nodes { ...RepoFields }
    }
  }
}
$_repoFields''';

  static const String _orgReposQuery = '''
query OrgRepos(\$login: String!, \$first: Int!, \$after: String) {
  organization(login: \$login) {
    repositories(
      first: \$first
      after: \$after
      orderBy: {field: PUSHED_AT, direction: DESC}
    ) {
      pageInfo { hasNextPage endCursor }
      nodes { ...RepoFields }
    }
  }
}
$_repoFields''';

  static const String _repoCommitsQuery = '''
query RepoCommits(\$owner: String!, \$name: String!, \$first: Int!, \$after: String) {
  repository(owner: \$owner, name: \$name) {
    defaultBranchRef {
      target {
        ... on Commit {
          history(first: \$first, after: \$after) {
            pageInfo { hasNextPage endCursor }
            nodes {
              oid
              messageHeadline
              committedDate
              url
              author { name user { login } }
            }
          }
        }
      }
    }
  }
}
''';

  /// 当前 token 对应的用户 + 所属组织（1 个请求）。
  Future<GithubViewerSnapshot> viewer() async {
    final data = await _post(_viewerQuery, const {});
    final viewer = data['viewer'] as Map<String, dynamic>?;
    if (viewer == null) {
      throw const GithubApiException(401, '当前 Token 无法读取 GitHub 账号');
    }
    final nodes =
        ((viewer['organizations'] as Map<String, dynamic>?)?['nodes']
            as List<dynamic>?) ??
        const [];
    return GithubViewerSnapshot(
      user: GithubUser.fromJson(viewer),
      orgs: nodes
          .map((e) => GithubOrg.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  /// 自己拥有的仓库（游标分页，按最近 push 倒序，带最新提交）。
  Future<GithubPage<GithubRepo>> viewerRepos({
    int first = defaultFirst,
    String? after,
  }) async {
    final data = await _post(_viewerReposQuery, {
      'first': first,
      if (after != null) 'after': after,
    });
    final repos =
        (data['viewer'] as Map<String, dynamic>?)?['repositories']
            as Map<String, dynamic>?;
    return _parseRepoConnection(repos);
  }

  /// 某个组织的仓库（游标分页，按最近 push 倒序，带最新提交）。
  Future<GithubPage<GithubRepo>> orgRepos(
    String login, {
    int first = defaultFirst,
    String? after,
  }) async {
    final data = await _post(_orgReposQuery, {
      'login': login,
      'first': first,
      if (after != null) 'after': after,
    });
    final org = data['organization'] as Map<String, dynamic>?;
    if (org == null) {
      throw GithubApiException(404, '组织 $login 不存在或当前 Token 无权访问');
    }
    return _parseRepoConnection(org['repositories'] as Map<String, dynamic>?);
  }

  /// 默认分支的提交历史（游标分页）。
  Future<GithubPage<GithubCommit>> repoCommits({
    required String owner,
    required String repo,
    int first = defaultFirst,
    String? after,
  }) async {
    final data = await _post(_repoCommitsQuery, {
      'owner': owner,
      'name': repo,
      'first': first,
      if (after != null) 'after': after,
    });
    final repository = data['repository'] as Map<String, dynamic>?;
    final target =
        (repository?['defaultBranchRef'] as Map<String, dynamic>?)?['target']
            as Map<String, dynamic>?;
    final history = target?['history'] as Map<String, dynamic>?;
    if (history == null) {
      // 空仓库：没有默认分支 / 没有提交。
      return const GithubPage<GithubCommit>(items: []);
    }
    final pageInfo = history['pageInfo'] as Map<String, dynamic>? ?? const {};
    final nodes = (history['nodes'] as List<dynamic>? ?? const []);
    return GithubPage(
      items: nodes
          .map((e) => GithubCommit.fromGraphql(e as Map<String, dynamic>))
          .toList(),
      nextCursor: pageInfo['hasNextPage'] == true
          ? pageInfo['endCursor'] as String?
          : null,
    );
  }

  GithubPage<GithubRepo> _parseRepoConnection(
    Map<String, dynamic>? connection,
  ) {
    if (connection == null) {
      return const GithubPage<GithubRepo>(items: []);
    }
    final pageInfo =
        connection['pageInfo'] as Map<String, dynamic>? ?? const {};
    final nodes = connection['nodes'] as List<dynamic>? ?? const [];
    return GithubPage(
      items: nodes
          .whereType<Map<String, dynamic>>()
          .map(GithubRepo.fromGraphql)
          .toList(),
      nextCursor: pageInfo['hasNextPage'] == true
          ? pageInfo['endCursor'] as String?
          : null,
    );
  }

  Future<Map<String, dynamic>> _post(
    String query,
    Map<String, dynamic> variables,
  ) async {
    final response = await _client.post(
      Uri.parse(GithubConfig.graphqlUrl),
      headers: {
        ...GithubConfig.headers(token),
        'Content-Type': 'application/json',
      },
      body: json.encode({'query': query, 'variables': variables}),
    );
    if (response.statusCode >= 400) {
      throw GithubApiException.fromResponse(response);
    }
    final payload =
        json.decode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final errors = payload['errors'] as List<dynamic>?;
    if (errors != null && errors.isNotEmpty) {
      final first = errors.first;
      final message = first is Map<String, dynamic>
          ? first['message'] as String? ?? 'GitHub GraphQL 请求失败'
          : '$first';
      throw GithubApiException(response.statusCode, message);
    }
    return payload['data'] as Map<String, dynamic>? ?? const {};
  }
}
