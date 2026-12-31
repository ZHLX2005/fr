import 'package:shared_preferences/shared_preferences.dart';

/// GitHub PAT 的本地存取。
///
/// 只存 token 本身，不缓存任何接口数据——仓库/提交列表每次进页面重新拉，
/// 避免「昨天的时间」被当成今天的最新提交。
class GithubTokenStore {
  static const String prefKey = 'github_pat_token';

  const GithubTokenStore();

  Future<String?> read() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(prefKey);
    return (token == null || token.isEmpty) ? null : token;
  }

  Future<void> save(String token) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      await prefs.remove(prefKey);
    } else {
      await prefs.setString(prefKey, trimmed);
    }
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefKey);
  }
}
