import 'dart:convert';

import 'package:http/http.dart' as http;

import '../github_config.dart';
import '../github_page.dart';
import 'actions_models.dart';

/// GitHub Actions 端点。
class GithubActionsEndpoint {
  GithubActionsEndpoint({required this.token, http.Client? client})
    : _client = client ?? http.Client();

  final String token;
  final http.Client _client;

  Map<String, String> get _headers => GithubConfig.headers(token);

  /// 列出 workflow runs（按创建时间倒序，GitHub 默认）。
  Future<GithubPage<WorkflowRunModel>> listRuns({
    required String owner,
    required String repo,
    int page = 1,
    int perPage = 10,
    WorkflowRunFilter filter = WorkflowRunFilter.all,
  }) {
    final uri =
        Uri.parse(
          '${GithubConfig.baseUrl}/repos/$owner/$repo/actions/runs',
        ).replace(
          queryParameters: {
            'per_page': '$perPage',
            'page': '$page',
            if (filter.query.isNotEmpty) 'status': filter.query,
          },
        );
    return _list(uri);
  }

  /// 某次 run 的 jobs（点开 run 时才请求，避免首页 N+1）。
  Future<List<WorkflowJobModel>> listJobs({
    required String owner,
    required String repo,
    required int runId,
  }) async {
    final response = await sendGithubRequest(
      _client.get(
        Uri.parse(
          '${GithubConfig.baseUrl}/repos/$owner/$repo/actions/runs/$runId/jobs',
        ).replace(queryParameters: {'per_page': '100'}),
        headers: _headers,
      ),
    );
    checkGithubResponse(response);
    final payload = json.decode(response.body) as Map<String, dynamic>;
    return (payload['jobs'] as List<dynamic>? ?? const [])
        .map((e) => WorkflowJobModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<GithubPage<WorkflowRunModel>> _list(Uri uri) async {
    final response = await sendGithubRequest(
      _client.get(uri, headers: _headers),
    );
    return parseWrappedPage<WorkflowRunModel>(
      response,
      'workflow_runs',
      WorkflowRunModel.fromJson,
    );
  }
}
