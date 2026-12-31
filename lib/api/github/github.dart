/// GitHub REST（Actions / 仓库详情）+ GraphQL（账号、仓库、提交）API。
///
/// 使用方式：
/// ```dart
/// final gh = GithubApi(token: 'ghp_xxx');
/// final snapshot = await gh.graphql.viewer();
/// final repos = await gh.graphql.viewerRepos();
/// final runs = await gh.actions.listRuns(owner: '...', repo: '...');
/// ```
library;

export 'github_api.dart';
export 'github_config.dart';
export 'github_exception.dart';
export 'github_page.dart';
export 'actions/actions.dart';
export 'graphql/graphql.dart';
export 'repos/repos.dart';
export 'users/users.dart';
