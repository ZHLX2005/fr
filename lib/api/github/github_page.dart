import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'github_exception.dart';

/// GitHub 列表分页结果。
///
/// 两种分页形态并存：
/// - **游标**（[nextCursor]）：GraphQL 列表（仓库 / 提交），首页与提交页都走这条；
/// - **页码**（[nextPage]）：REST 分页（Actions runs / jobs），GitHub 的
///   Actions 只有 REST 接口，没有 GraphQL 字段，只能用 Link 头的页码分页。
///
/// REST 的「有没有下一页」从 `Link: rel="next"` 解析——不能靠「本页条数 == perPage」
/// 猜（最后一页刚好填满时会多请求一次）。
class GithubPage<T> {
  const GithubPage({required this.items, this.nextPage, this.nextCursor});

  final List<T> items;

  /// REST 下一页页码；null = 没有更多（或本页来自游标分页）。
  final int? nextPage;

  /// GraphQL 下一页游标；null = 没有更多（或本页来自页码分页）。
  final String? nextCursor;

  bool get hasMore => nextPage != null || nextCursor != null;
}

/// 解析 `Link` 头里 `rel="next"` 的页码。
///
/// 形如 `<https://api.github.com/user/repos?page=2&per_page=20>; rel="next"`。
int? parseNextPage(String? linkHeader) {
  if (linkHeader == null || linkHeader.isEmpty) return null;
  for (final part in linkHeader.split(',')) {
    if (!part.contains('rel="next"')) continue;
    final match = RegExp(r'[?&]page=(\d+)').firstMatch(part);
    return match == null ? null : int.tryParse(match.group(1)!);
  }
  return null;
}

/// 把 `{ "workflow_runs": [...] }` 这类包装列表解析成分页结果。
///
/// [listKey] 为 null 时按裸数组解析。
GithubPage<T> parseWrappedPage<T>(
  http.Response response,
  String? listKey,
  T Function(Map<String, dynamic> json) parse,
) {
  checkGithubResponse(response);
  final payload = json.decode(utf8.decode(response.bodyBytes));
  final rawList = payload is Map<String, dynamic> && listKey != null
      ? payload[listKey]
      : payload;
  final items = (rawList as List<dynamic>? ?? const [])
      .map((e) => parse(e as Map<String, dynamic>))
      .toList();
  return GithubPage(
    items: items,
    nextPage: parseNextPage(response.headers['link']),
  );
}

/// 单个 GitHub 请求的超时上限：网络挂起时让页面尽快落到错误态 + 重试，
/// 而不是永远转圈。
const Duration kGithubRequestTimeout = Duration(seconds: 20);

/// 发请求的统一出口：超时 / 连不上都转成 [GithubApiException]。
Future<http.Response> sendGithubRequest(
  Future<http.Response> request, {
  Duration timeout = kGithubRequestTimeout,
}) async {
  try {
    return await request.timeout(timeout);
  } on TimeoutException {
    throw const GithubApiException(408, '请求 GitHub 超时，请检查网络后重试');
  } on http.ClientException catch (e) {
    throw GithubApiException(0, '无法连接 GitHub：${e.message}');
  }
}

/// 非 2xx 统一转 [GithubApiException]。
void checkGithubResponse(http.Response response) {
  if (response.statusCode >= 400) {
    throw GithubApiException.fromResponse(response);
  }
}
