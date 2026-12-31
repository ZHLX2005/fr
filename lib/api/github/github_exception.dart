import 'dart:convert';

import 'package:http/http.dart' as http;

/// GitHub API 异常。
///
/// 从旧 `lib/core/github/github_api_exception.dart` 迁移，语义一致；
/// 新增 [isRateLimited] / [rateLimitResetAt]，因为 GitHub 的 403 经常是
/// 「配额用完」而不是「没权限」，UI 需要给出不同的下一步。
class GithubApiException implements Exception {
  final int statusCode;
  final String message;

  /// 是否为速率限制（403/429 且剩余配额为 0）。
  final bool isRateLimited;

  /// 配额重置时间（UTC）。
  final DateTime? rateLimitResetAt;

  const GithubApiException(
    this.statusCode,
    this.message, {
    this.isRateLimited = false,
    this.rateLimitResetAt,
  });

  @override
  String toString() => 'GithubApiException($statusCode): $message';

  /// 把非 2xx 响应转成异常；保留 GitHub 返回的 message。
  ///
  /// 速率限制的判定依据是响应头 `x-ratelimit-remaining: 0`，而不是只看
  /// 状态码——403 也可能来自权限不足或组织 SSO 未授权。
  factory GithubApiException.fromResponse(http.Response response) {
    String message = 'HTTP ${response.statusCode}';
    try {
      // body 按 UTF-8 解码：GitHub 的 message 不保证是 ASCII。
      final body =
          json.decode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      message = body['message'] as String? ?? message;
    } catch (_) {}

    final remaining = response.headers['x-ratelimit-remaining'];
    final reset = int.tryParse(response.headers['x-ratelimit-reset'] ?? '');
    final rateLimited =
        remaining == '0' &&
        (response.statusCode == 403 || response.statusCode == 429);

    if (rateLimited) {
      final resetAt = reset == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(reset * 1000, isUtc: true);
      final suffix = resetAt == null
          ? ''
          : '，配额将在 ${resetAt.toLocal().hour.toString().padLeft(2, '0')}:'
                '${resetAt.toLocal().minute.toString().padLeft(2, '0')} 重置';
      message = 'API 速率限制已用完$suffix';
      return GithubApiException(
        response.statusCode,
        message,
        isRateLimited: true,
        rateLimitResetAt: resetAt,
      );
    }
    return GithubApiException(response.statusCode, message);
  }
}
