import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/github/github.dart';
import '../../design_tokens/spacing.dart';
import '../theme/context/colors.dart';
import '../ui/global/nav/main.dart';
import 'github_actions_page.dart';
import 'github_format.dart';
import 'github_icons.dart';
import 'github_repo_page.dart';
import 'github_widgets.dart';

/// 仓库列表排序方式。
enum GithubRepoSort { recent, name }

/// 可见性筛选。
enum GithubVisibilityFilter { all, publicOnly, privateOnly }

/// GitHub 首页：账号 / 组织切换 + 仓库列表（按最新提交时间排）。
///
/// 信息架构克制到只剩三层：身份切换条 → 筛选工具条 → 仓库行。没有 banner、
/// 没有模块介绍文字；说明一律走 tooltip。
///
/// 请求预算：账号 + 组织 1 个 GraphQL 请求；每页仓库 1 个 GraphQL 请求
/// （游标 `endCursor`，仓库节点自带默认分支最新提交的 sha / 标题 / 时间）。
/// 全程不按仓库逐个补请求。
class GithubDashboardPage extends StatefulWidget {
  const GithubDashboardPage({
    super.key,
    required this.api,
    required this.onOpenSettings,
  });

  final GithubApi api;

  /// 首页右上角「设置」与错误态「检查 Token」都跳到同一个页面。
  final VoidCallback onOpenSettings;

  @override
  State<GithubDashboardPage> createState() => _GithubDashboardPageState();
}

class _GithubDashboardPageState extends State<GithubDashboardPage> {
  static const int _pageSize = GithubGraphqlEndpoint.defaultFirst;

  final _searchController = TextEditingController();

  List<GithubAccount> _accounts = const [];
  GithubAccount? _account;

  List<GithubRepo> _repos = const [];

  /// 下一页游标（GraphQL `endCursor`）；null = 没有更多。
  String? _nextCursor;

  bool _loadingAccounts = true;
  bool _loadingRepos = false;
  bool _loadingMore = false;
  String _error = '';

  /// 「加载更多」失败的原文：保留已加载的仓库，只在页脚显示原因 + 重试。
  String _loadMoreError = '';

  String _query = '';
  GithubRepoSort _sort = GithubRepoSort.recent;
  GithubVisibilityFilter _visibility = GithubVisibilityFilter.all;

  /// 账号切换 / 刷新时递增，迟到的旧响应直接丢弃。
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    setState(() {
      _loadingAccounts = true;
      _error = '';
    });

    try {
      final snapshot = await widget.api.graphql.viewer();
      if (!mounted) return;
      final accounts = <GithubAccount>[
        GithubAccount.personal(snapshot.user),
        ...snapshot.orgs.map(GithubAccount.organization),
      ];
      setState(() {
        _accounts = accounts;
        _account = accounts.first;
        _loadingAccounts = false;
      });
      await _loadRepos(reset: true);
    } on GithubApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loadingAccounts = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '读取账号失败：$e';
        _loadingAccounts = false;
      });
    }
  }

  Future<void> _loadRepos({required bool reset}) async {
    final account = _account;
    if (account == null) return;

    final requestId = reset ? ++_requestId : _requestId;
    final cursor = reset ? null : _nextCursor;

    setState(() {
      if (reset) {
        _loadingRepos = true;
        _error = '';
        _loadMoreError = '';
        _repos = const [];
        _nextCursor = null;
      } else {
        _loadingMore = true;
        _loadMoreError = '';
      }
    });

    try {
      final result = account.isPersonal
          ? await widget.api.graphql.viewerRepos(
              first: _pageSize,
              after: cursor,
            )
          : await widget.api.graphql.orgRepos(
              account.login,
              first: _pageSize,
              after: cursor,
            );
      if (!mounted || requestId != _requestId) return;

      setState(() {
        _repos = reset ? result.items : [..._repos, ...result.items];
        _nextCursor = result.nextCursor;
        _loadingRepos = false;
        _loadingMore = false;
      });
    } on GithubApiException catch (e) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        if (reset) {
          _error = e.message;
          _loadingRepos = false;
        } else {
          _loadMoreError = e.message;
        }
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        if (reset) {
          _error = '读取仓库失败：$e';
          _loadingRepos = false;
        } else {
          _loadMoreError = '读取下一页失败：$e';
        }
        _loadingMore = false;
      });
    }
  }

  void _selectAccount(GithubAccount account) {
    if (_account == account) return;
    setState(() => _account = account);
    unawaited(_loadRepos(reset: true));
  }

  Future<void> _refresh() async {
    if (_account == null) {
      await _bootstrap();
    } else {
      await _loadRepos(reset: true);
    }
  }

  List<GithubRepo> get _visibleRepos {
    final query = _query.trim().toLowerCase();
    final filtered = _repos.where((repo) {
      if (query.isNotEmpty) {
        final hitName = repo.name.toLowerCase().contains(query);
        final hitDesc =
            repo.description?.toLowerCase().contains(query) ?? false;
        if (!hitName && !hitDesc) return false;
      }
      if (_visibility == GithubVisibilityFilter.publicOnly && repo.private) {
        return false;
      }
      if (_visibility == GithubVisibilityFilter.privateOnly && !repo.private) {
        return false;
      }
      return true;
    }).toList();

    switch (_sort) {
      case GithubRepoSort.recent:
        filtered.sort((a, b) {
          final da = a.lastActivityAt;
          final db = b.lastActivityAt;
          if (da == null && db == null) return a.name.compareTo(b.name);
          if (da == null) return 1;
          if (db == null) return -1;
          return db.compareTo(da);
        });
      case GithubRepoSort.name:
        filtered.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
    }
    return filtered;
  }

  void _openRepo(GithubRepo repo) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GithubRepoPage(api: widget.api, repo: repo),
      ),
    );
  }

  void _openActions(GithubRepo repo) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GithubActionsPage(
          api: widget.api,
          owner: repo.ownerLogin,
          repo: repo.name,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppNavBar.standard(
        title: 'GitHub',
        actions: [
          GithubIconButton(
            icon: GithubIconName.refresh,
            tooltip: '刷新',
            onPressed: _loadingRepos ? null : _refresh,
          ),
          GithubIconButton(
            icon: GithubIconName.settings,
            tooltip: 'Token 设置',
            onPressed: widget.onOpenSettings,
          ),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      body: SafeArea(top: false, child: _buildBody()),
    );
  }

  Widget _buildBody() {
    if (_loadingAccounts) {
      return const GithubLoadingView(label: '正在读取账号…');
    }
    if (_error.isNotEmpty && _accounts.isEmpty) {
      return GithubErrorView(
        message: _error,
        onRetry: _bootstrap,
        actionLabel: '检查 Token',
        onAction: widget.onOpenSettings,
      );
    }

    final repos = _visibleRepos;
    return Column(
      children: [
        _buildAccountBar(),
        _buildToolbar(repos.length),
        const Divider(height: 1),
        Expanded(child: _buildRepoList(repos)),
      ],
    );
  }

  Widget _buildAccountBar() {
    final accounts = _accounts;
    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 8,
        ),
        itemCount: accounts.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final account = accounts[index];
          return GithubFilterChip(
            key: ValueKey('github-account-${account.login}'),
            label: account.isPersonal ? '个人 · ${account.login}' : account.login,
            icon: account.isPersonal ? GithubIconName.user : GithubIconName.org,
            selected: _account == account,
            onTap: () => _selectAccount(account),
          );
        },
      ),
    );
  }

  Widget _buildToolbar(int visibleCount) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        0,
        AppSpacing.sm,
        AppSpacing.xs,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: TextField(
                    controller: _searchController,
                    onChanged: (value) => setState(() => _query = value),
                    style: Theme.of(context).textTheme.bodySmall,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '筛选仓库',
                      hintStyle: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: c.textMuted),
                      prefixIcon: Padding(
                        padding: const EdgeInsets.only(left: 10, right: 6),
                        child: GithubIcon(
                          GithubIconName.search,
                          size: 15,
                          color: c.textMuted,
                        ),
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 30,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 8,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: c.outline),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: c.accent),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GithubFilterChip(
                key: const ValueKey('github-sort'),
                label: _sort == GithubRepoSort.recent ? '最近提交' : '名称',
                icon: _sort == GithubRepoSort.recent
                    ? GithubIconName.commit
                    : GithubIconName.filter,
                selected: false,
                onTap: () => setState(() {
                  _sort = _sort == GithubRepoSort.recent
                      ? GithubRepoSort.name
                      : GithubRepoSort.recent;
                }),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              GithubFilterChip(
                key: const ValueKey('github-visibility-all'),
                label: '全部',
                selected: _visibility == GithubVisibilityFilter.all,
                onTap: () =>
                    setState(() => _visibility = GithubVisibilityFilter.all),
              ),
              const SizedBox(width: 6),
              GithubFilterChip(
                key: const ValueKey('github-visibility-public'),
                label: '公开',
                selected: _visibility == GithubVisibilityFilter.publicOnly,
                onTap: () => setState(
                  () => _visibility = GithubVisibilityFilter.publicOnly,
                ),
              ),
              const SizedBox(width: 6),
              GithubFilterChip(
                key: const ValueKey('github-visibility-private'),
                label: '私有',
                selected: _visibility == GithubVisibilityFilter.privateOnly,
                onTap: () => setState(
                  () => _visibility = GithubVisibilityFilter.privateOnly,
                ),
              ),
              const Spacer(),
              Text(
                '$visibleCount 个仓库',
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: c.textMuted),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRepoList(List<GithubRepo> repos) {
    if (_loadingRepos) {
      return const GithubLoadingView(label: '正在读取仓库…');
    }
    if (_error.isNotEmpty) {
      return GithubErrorView(message: _error, onRetry: () => _refresh());
    }
    if (repos.isEmpty) {
      final filtered =
          _query.isNotEmpty || _visibility != GithubVisibilityFilter.all;
      return ListView(
        padding: const EdgeInsets.all(AppSpacing.sm),
        children: [
          GithubEmptyView(
            icon: GithubIconName.repo,
            message: filtered ? '没有匹配的仓库' : '这个账号下还没有仓库',
          ),
          // 筛选只作用于已加载的页：还有下一页时保留「加载更多」，
          // 让用户能继续往后翻找匹配项。
          if (filtered && _nextCursor != null)
            GithubPageFooter(
              hasMore: true,
              loading: _loadingMore,
              itemCount: 0,
              error: _loadMoreError.isEmpty ? null : _loadMoreError,
              onLoadMore: () => _loadRepos(reset: false),
            ),
        ],
      );
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.sm,
          AppSpacing.xs,
          AppSpacing.sm,
          AppSpacing.lg,
        ),
        itemCount: repos.length + 1,
        itemBuilder: (context, index) {
          if (index == repos.length) {
            return GithubPageFooter(
              hasMore: _nextCursor != null,
              loading: _loadingMore,
              itemCount: repos.length,
              error: _loadMoreError.isEmpty ? null : _loadMoreError,
              onLoadMore: () => _loadRepos(reset: false),
            );
          }
          final repo = repos[index];
          return _RepoRow(
            repo: repo,
            onOpen: () => _openRepo(repo),
            onOpenActions: () => _openActions(repo),
          );
        },
      ),
    );
  }
}

class _RepoRow extends StatelessWidget {
  const _RepoRow({
    required this.repo,
    required this.onOpen,
    required this.onOpenActions,
  });

  final GithubRepo repo;
  final VoidCallback onOpen;
  final VoidCallback onOpenActions;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final commit = repo.latestCommit;
    final time = commit?.date ?? repo.pushedAt ?? repo.updatedAt;
    final tooltipLines = <String>[
      if (commit != null) ...[
        '最新提交 ${formatAbsoluteTime(commit.date)}',
        '${commit.shortSha} · ${commit.summary}',
      ] else if (repo.pushedAt != null)
        '暂无提交记录（空仓库或默认分支无提交）'
            '，当前显示推送时间 ${formatAbsoluteTime(repo.pushedAt)}'
      else
        '暂无提交记录',
      if (repo.description != null && repo.description!.isNotEmpty)
        repo.description!,
    ];

    return GithubOutlinePanel(
      onTap: onOpen,
      margin: const EdgeInsets.only(bottom: AppSpacing.xs),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.xs + 2,
        AppSpacing.xs,
        AppSpacing.xs + 2,
      ),
      child: Row(
        children: [
          GithubIcon(GithubIconName.repo, size: 18, color: c.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        repo.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: c.text,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (repo.private) ...[
                      const SizedBox(width: 5),
                      const GithubBadge(label: '私有', icon: GithubIconName.lock),
                    ],
                    if (repo.fork) ...[
                      const SizedBox(width: 5),
                      const GithubBadge(
                        label: 'fork',
                        icon: GithubIconName.fork,
                      ),
                    ],
                    if (repo.archived) ...[
                      const SizedBox(width: 5),
                      const GithubBadge(label: '归档'),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  commit?.summary ?? repo.description ?? '暂无提交记录',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: c.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: tooltipLines.join('\n'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GithubIcon(
                      GithubIconName.commit,
                      size: 11,
                      color: c.textMuted,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      formatRelativeTime(time),
                      style: Theme.of(
                        context,
                      ).textTheme.labelSmall?.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  commit?.shortSha ?? repo.defaultBranch,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: c.outline,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 2),
          GithubIconButton(
            icon: GithubIconName.actions,
            tooltip: 'Actions',
            onPressed: onOpenActions,
          ),
          GithubIconButton(
            icon: GithubIconName.chevronRight,
            tooltip: '查看仓库',
            onPressed: onOpen,
          ),
        ],
      ),
    );
  }
}
