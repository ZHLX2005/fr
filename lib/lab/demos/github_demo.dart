import 'package:flutter/material.dart';

import '../../api/github/github.dart';
import '../../core/github/github_dashboard_page.dart';
import '../../core/github/github_settings_page.dart';
import '../../core/github/github_token_store.dart';
import '../lab_container.dart';

/// 由 token 造出 [GithubApi]；测试注入 MockClient，默认走真实网络。
typedef GithubApiFactory = GithubApi Function(String token);

/// GitHub 演示入口：首次进入先要 PAT，之后是「账号/组织 → 仓库 → 提交 / Actions」。
class GithubDemo extends DemoPage {
  GithubDemo({this.apiFactory});

  final GithubApiFactory? apiFactory;

  @override
  String get title => 'GitHub';

  @override
  String get slug => 'github';

  @override
  String get iconAsset => '23-github';

  @override
  String get description => '仓库、最新提交与 Actions';

  @override
  bool get preferFullScreen => true;

  @override
  Widget buildPage(BuildContext context) {
    return _GithubShell(apiFactory: apiFactory);
  }
}

class _GithubShell extends StatefulWidget {
  const _GithubShell({this.apiFactory});

  final GithubApiFactory? apiFactory;

  @override
  State<_GithubShell> createState() => _GithubShellState();
}

class _GithubShellState extends State<_GithubShell> {
  static const _store = GithubTokenStore();

  bool _loading = true;
  String? _token;
  GithubApi? _api;

  @override
  void initState() {
    super.initState();
    _restoreToken();
  }

  GithubApi _createApi(String token) {
    final factory = widget.apiFactory;
    return factory != null ? factory(token) : GithubApi(token: token);
  }

  Future<void> _restoreToken() async {
    final token = await _store.read();
    if (!mounted) return;
    setState(() {
      _token = token;
      _api = token == null ? null : _createApi(token);
      _loading = false;
    });
  }

  /// token 变化后整条链路重建：旧 client 关掉，首页用新的 token 重新拉数据。
  void _applyToken(String? token) {
    final previous = _api;
    if (previous != null) previous.dispose();
    setState(() {
      _token = token;
      _api = token == null ? null : _createApi(token);
    });
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GithubSettingsPage(
          initialToken: _token ?? '',
          onTokenChanged: _applyToken,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _api?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final api = _api;
    if (api == null) {
      return GithubSettingsPage(
        initialToken: '',
        onTokenChanged: _applyToken,
        showBack: false,
      );
    }

    return GithubDashboardPage(
      // token 变更时强制重建首页，避免沿用旧账号的缓存状态。
      key: ValueKey(_token),
      api: api,
      onOpenSettings: _openSettings,
    );
  }
}

void registerGithubDemo() {
  demoRegistry.register(GithubDemo());
}
