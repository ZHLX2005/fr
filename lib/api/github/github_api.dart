import 'package:http/http.dart' as http;

import 'actions/actions_endpoint.dart';
import 'graphql/graphql_endpoint.dart';
import 'repos/repos_endpoint.dart';

/// GitHub REST + GraphQL 组合入口。
///
/// 一个 token + 一条 `http.Client`，各端点共享同一个连接池与鉴权头；
/// 测试时注入 `MockClient` 即可把整条链路换成固定数据。
class GithubApi {
  GithubApi({required this.token, http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final String token;
  final http.Client _client;
  final bool _ownsClient;

  /// 账号 / 组织、仓库列表、提交列表（游标分页）。
  late final GithubGraphqlEndpoint graphql = GithubGraphqlEndpoint(
    token: token,
    client: _client,
  );

  /// 单个仓库详情。
  late final GithubReposEndpoint repos = GithubReposEndpoint(
    token: token,
    client: _client,
  );

  /// Actions runs / jobs（REST 页码分页）。
  late final GithubActionsEndpoint actions = GithubActionsEndpoint(
    token: token,
    client: _client,
  );

  /// 只关闭自己创建的 client；外部注入的由调用方管理。
  void dispose() {
    if (_ownsClient) _client.close();
  }
}
