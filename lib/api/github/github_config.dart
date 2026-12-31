/// GitHub API 配置常量。
class GithubConfig {
  static const String baseUrl = 'https://api.github.com';
  static const String graphqlUrl = '$baseUrl/graphql';
  static const String version = '2022-11-28';
  static const String acceptHeader = 'application/vnd.github+json';

  /// 列表分页默认值与上限（GitHub 单页最多 100）。
  static const int defaultPerPage = 20;
  static const int maxPerPage = 100;

  /// GitHub 不走统一拦截器链（baseUrl / token 都不同），头由各端点自建。
  static Map<String, String> headers(String token) => {
    'Accept': acceptHeader,
    if (token.isNotEmpty) 'Authorization': 'Bearer $token',
    'X-GitHub-Api-Version': version,
  };

  GithubConfig._();
}
