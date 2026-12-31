import 'dart:convert';

import 'package:http/http.dart' as http;

import '../github_config.dart';
import '../github_page.dart';
import 'repos_models.dart';

/// GitHub 仓库详情的 REST 端点。
///
/// 列表 / 提交走 GraphQL 游标分页（见 `graphql/graphql_endpoint.dart`）；
/// 这里只保留单个仓库详情：详情页点开才需要，一次请求换一份完整元数据
/// （stars / forks / 默认分支 / 语言），不涉及分页。
class GithubReposEndpoint {
  GithubReposEndpoint({required this.token, http.Client? client})
    : _client = client ?? http.Client();

  final String token;
  final http.Client _client;

  Map<String, String> get _headers => GithubConfig.headers(token);

  /// 单个仓库详情。
  Future<GithubRepo> get({required String owner, required String repo}) async {
    final response = await sendGithubRequest(
      _client.get(
        Uri.parse('${GithubConfig.baseUrl}/repos/$owner/$repo'),
        headers: _headers,
      ),
    );
    checkGithubResponse(response);
    return GithubRepo.fromJson(
      json.decode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
    );
  }
}
