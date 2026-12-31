import 'package:flutter/material.dart';

import '../../api/github/github.dart';
import '../../design_tokens/spacing.dart';
import '../theme/context/colors.dart';
import '../ui/global/button/main.dart';
import '../ui/global/nav/main.dart';
import 'github_actions_page.dart';
import 'github_format.dart';
import 'github_icons.dart';
import 'github_launcher.dart';
import 'github_run_status.dart';
import 'github_widgets.dart';

/// 单个仓库的查看页：仓库信息 + 最近提交 + Actions 概览。
///
/// 三块都是「内容优先」的裸列表：仓库头一块描边区，提交 / Actions 各一根
/// 外框 + 行间发丝线，没有卡片堆叠。
class GithubRepoPage extends StatefulWidget {
  const GithubRepoPage({super.key, required this.api, required this.repo});

  final GithubApi api;

  /// 列表页已有的摘要，先渲染，随后用详情接口补全（stars / forks / 分支）。
  final GithubRepo repo;

  @override
  State<GithubRepoPage> createState() => _GithubRepoPageState();
}

class _GithubRepoPageState extends State<GithubRepoPage> {
  late GithubRepo _repo = widget.repo;

  final _commitFilterController = TextEditingController();

  List<GithubCommit> _commits = const [];
  String? _commitCursor;
  String _commitQuery = '';
  bool _loadingCommits = true;
  bool _loadingMoreCommits = false;
  String _commitsError = '';

  List<WorkflowRunModel> _runs = const [];
  bool _loadingRuns = true;
  String _runsError = '';

  int _reloadId = 0;

  String get _owner => _repo.ownerLogin;
  String get _name => _repo.name;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _commitFilterController.dispose();
    super.dispose();
  }

  /// 已加载提交里按「信息 / sha / 作者」筛选（服务端没有提交搜索接口，
  /// 历史本身就按时间倒序加载，本地筛当前已加载页即可）。
  List<GithubCommit> get _visibleCommits {
    final query = _commitQuery.trim().toLowerCase();
    if (query.isEmpty) return _commits;
    return _commits.where((commit) {
      return commit.sha.toLowerCase().contains(query) ||
          commit.message.toLowerCase().contains(query) ||
          (commit.authorLogin ?? commit.authorName ?? '')
              .toLowerCase()
              .contains(query);
    }).toList();
  }

  Future<void> _reload() async {
    final reloadId = ++_reloadId;
    setState(() {
      _loadingCommits = true;
      _loadingRuns = true;
      _commitsError = '';
      _runsError = '';
      _commits = const [];
      _runs = const [];
      _commitCursor = null;
    });
    await Future.wait([
      _loadDetail(reloadId),
      _loadCommits(reloadId: reloadId),
      _loadRuns(reloadId),
    ]);
  }

  Future<void> _loadDetail(int reloadId) async {
    try {
      final repo = await widget.api.repos.get(owner: _owner, repo: _name);
      if (!mounted || reloadId != _reloadId) return;
      setState(() => _repo = repo);
    } on GithubApiException {
      // 详情失败不下沉成整页错误：列表页带来的摘要仍可读。
    }
  }

  Future<void> _loadCommits({
    required int reloadId,
    String? after,
    bool append = false,
  }) async {
    setState(() {
      if (append) {
        _loadingMoreCommits = true;
      } else {
        _loadingCommits = true;
        _commitsError = '';
      }
    });
    try {
      // 提交历史走 GraphQL 游标分页：after = 上一页 endCursor。
      final result = await widget.api.graphql.repoCommits(
        owner: _owner,
        repo: _name,
        first: GithubGraphqlEndpoint.defaultFirst,
        after: after,
      );
      if (!mounted || reloadId != _reloadId) return;
      setState(() {
        _commits = append ? [..._commits, ...result.items] : result.items;
        _commitCursor = result.nextCursor;
        _loadingCommits = false;
        _loadingMoreCommits = false;
      });
    } on GithubApiException catch (e) {
      if (!mounted || reloadId != _reloadId) return;
      setState(() {
        _commitsError = e.message;
        _loadingCommits = false;
        _loadingMoreCommits = false;
      });
    } catch (e) {
      if (!mounted || reloadId != _reloadId) return;
      setState(() {
        _commitsError = '读取提交失败：$e';
        _loadingCommits = false;
        _loadingMoreCommits = false;
      });
    }
  }

  Future<void> _loadRuns(int reloadId) async {
    try {
      final result = await widget.api.actions.listRuns(
        owner: _owner,
        repo: _name,
        perPage: 3,
      );
      if (!mounted || reloadId != _reloadId) return;
      setState(() {
        _runs = result.items;
        _loadingRuns = false;
      });
    } on GithubApiException catch (e) {
      if (!mounted || reloadId != _reloadId) return;
      setState(() {
        _runsError = e.message;
        _loadingRuns = false;
      });
    } catch (e) {
      if (!mounted || reloadId != _reloadId) return;
      setState(() {
        _runsError = '读取 Actions 失败：$e';
        _loadingRuns = false;
      });
    }
  }

  void _openActionsPage() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            GithubActionsPage(api: widget.api, owner: _owner, repo: _name),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      appBar: AppNavBar.standard(
        title: _repo.name,
        actions: [
          GithubIconButton(
            icon: GithubIconName.external,
            tooltip: '在 GitHub 打开仓库',
            onPressed: () => openGithubUrl(context, _repo.htmlUrl),
          ),
          GithubIconButton(
            icon: GithubIconName.actions,
            tooltip: '查看 Actions',
            onPressed: _openActionsPage,
          ),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.sm,
            AppSpacing.sm,
            AppSpacing.sm,
            AppSpacing.lg,
          ),
          children: [
            _RepoHeader(
              repo: _repo,
              onOpenRepo: () => openGithubUrl(context, _repo.htmlUrl),
              onOpenActions: _openActionsPage,
            ),
            GithubSectionHeader(
              title: '最近提交',
              trailing: Text(
                _repo.defaultBranch,
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: c.textMuted),
              ),
            ),
            _buildCommits(),
            GithubSectionHeader(
              title: 'Actions',
              trailing: TextButton(
                onPressed: _openActionsPage,
                style: TextButton.styleFrom(
                  foregroundColor: c.textMuted,
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('查看全部', style: TextStyle(fontSize: 12)),
              ),
            ),
            _buildRuns(),
          ],
        ),
      ),
    );
  }

  Widget _buildCommits() {
    if (_loadingCommits) {
      return const SizedBox(height: 90, child: GithubLoadingView());
    }
    if (_commitsError.isNotEmpty) {
      return _InlineError(
        message: _commitsError,
        onRetry: () => _loadCommits(reloadId: _reloadId),
      );
    }
    if (_commits.isEmpty) {
      return const GithubEmptyView(
        icon: GithubIconName.commit,
        message: '默认分支上还没有提交',
      );
    }

    final visible = _visibleCommits;
    final footer = GithubPageFooter(
      hasMore: _commitCursor != null,
      loading: _loadingMoreCommits,
      itemCount: _commits.length,
      onLoadMore: () =>
          _loadCommits(reloadId: _reloadId, after: _commitCursor, append: true),
    );

    return Column(
      children: [
        GithubSearchField(
          controller: _commitFilterController,
          hintText: '筛选提交（信息 / sha / 作者）',
          onChanged: (value) => setState(() => _commitQuery = value),
        ),
        const SizedBox(height: AppSpacing.xs),
        if (visible.isEmpty) ...[
          const GithubEmptyView(
            icon: GithubIconName.commit,
            message: '没有匹配的提交',
          ),
          // 筛选只作用于已加载的页：还有下一页时保留「加载更多」。
          if (_commitCursor != null) footer,
        ] else ...[
          _BorderedList(
            children: [
              for (var i = 0; i < visible.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                _CommitRow(
                  commit: visible[i],
                  onOpen: () => openGithubUrl(context, visible[i].htmlUrl),
                ),
              ],
            ],
          ),
          footer,
        ],
      ],
    );
  }

  Widget _buildRuns() {
    if (_loadingRuns) {
      return const SizedBox(height: 90, child: GithubLoadingView());
    }
    if (_runsError.isNotEmpty) {
      return _InlineError(
        message: _runsError,
        onRetry: () => _loadRuns(_reloadId),
      );
    }
    if (_runs.isEmpty) {
      return const GithubEmptyView(
        icon: GithubIconName.actions,
        message: '这个仓库还没有 workflow run',
      );
    }

    return _BorderedList(
      children: [
        for (var i = 0; i < _runs.length; i++) ...[
          if (i > 0) const Divider(height: 1),
          _RunSummaryRow(
            run: _runs[i],
            onOpen: _openActionsPage,
            onOpenOnGithub: () => openGithubUrl(context, _runs[i].htmlUrl),
          ),
        ],
      ],
    );
  }
}

class _RepoHeader extends StatelessWidget {
  const _RepoHeader({
    required this.repo,
    required this.onOpenRepo,
    required this.onOpenActions,
  });

  final GithubRepo repo;
  final VoidCallback onOpenRepo;
  final VoidCallback onOpenActions;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final muted = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(color: c.textMuted);

    return GithubOutlinePanel(
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GithubIcon(GithubIconName.repo, size: 18, color: c.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  repo.fullName,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: c.text,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (repo.private)
                const GithubBadge(label: '私有', icon: GithubIconName.lock),
              if (repo.fork) ...[
                const SizedBox(width: 4),
                const GithubBadge(label: 'fork', icon: GithubIconName.fork),
              ],
              if (repo.archived) ...[
                const SizedBox(width: 4),
                const GithubBadge(label: '归档'),
              ],
            ],
          ),
          if (repo.description != null && repo.description!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              repo.description!,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: c.textMuted, height: 1.45),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _Meta(icon: GithubIconName.branch, text: repo.defaultBranch),
              _Meta(icon: GithubIconName.star, text: '${repo.stars}'),
              _Meta(icon: GithubIconName.fork, text: '${repo.forks}'),
              if (repo.language != null && repo.language!.isNotEmpty)
                Text(repo.language!, style: muted),
              if (repo.lastActivityAt != null)
                Tooltip(
                  message: '最近推送 ${formatAbsoluteTime(repo.pushedAt)}',
                  child: Text(
                    '更新于 ${formatRelativeTime(repo.lastActivityAt)}',
                    style: muted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              OutlinedButton.icon(
                onPressed: onOpenRepo,
                icon: GithubIcon(
                  GithubIconName.external,
                  size: 14,
                  color: c.text,
                ),
                label: const Text('打开仓库'),
                style: githubLineButtonStyle(context),
              ),
              OutlinedButton.icon(
                onPressed: onOpenActions,
                icon: GithubIcon(
                  GithubIconName.actions,
                  size: 14,
                  color: c.text,
                ),
                label: const Text('Actions'),
                style: githubLineButtonStyle(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.icon, required this.text});

  final String icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GithubIcon(icon, size: 13, color: c.textMuted),
        const SizedBox(width: 4),
        Text(
          text,
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: c.textMuted),
        ),
      ],
    );
  }
}

class _CommitRow extends StatelessWidget {
  const _CommitRow({required this.commit, required this.onOpen});

  final GithubCommit commit;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.sm, 8, 4, 8),
        child: Row(
          children: [
            GithubIcon(GithubIconName.commit, size: 15, color: c.textMuted),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    commit.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: c.text,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${commit.shortSha} · ${commit.authorLogin ?? commit.authorName ?? '未知作者'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: c.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Tooltip(
              message: formatAbsoluteTime(commit.date),
              child: Text(
                formatRelativeTime(commit.date),
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: c.textMuted),
              ),
            ),
            GithubIconButton(
              icon: GithubIconName.external,
              tooltip: '在 GitHub 打开提交',
              onPressed: onOpen,
            ),
          ],
        ),
      ),
    );
  }
}

class _RunSummaryRow extends StatelessWidget {
  const _RunSummaryRow({
    required this.run,
    required this.onOpen,
    required this.onOpenOnGithub,
  });

  final WorkflowRunModel run;
  final VoidCallback onOpen;
  final VoidCallback onOpenOnGithub;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = githubRunColor(context, run.status, run.conclusion);
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.sm, 8, 4, 8),
        child: Row(
          children: [
            GithubIcon(
              githubRunIcon(run.status, run.conclusion),
              size: 15,
              color: color,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    run.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: c.text,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (run.branch.isNotEmpty) run.branch,
                      if (run.event.isNotEmpty) run.event,
                      '#${run.runNumber}',
                      run.shortSha,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: c.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  githubRunLabel(run.status, run.conclusion),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Tooltip(
                  message: formatAbsoluteTime(run.updatedAt ?? run.createdAt),
                  child: Text(
                    formatRelativeTime(run.updatedAt ?? run.createdAt),
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: c.textMuted),
                  ),
                ),
              ],
            ),
            GithubIconButton(
              icon: GithubIconName.external,
              tooltip: '在 GitHub 打开 run',
              onPressed: onOpenOnGithub,
            ),
          ],
        ),
      ),
    );
  }
}

/// 一根外框 + 行间发丝线的列表容器（透明底）。
class _BorderedList extends StatelessWidget {
  const _BorderedList({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.colors.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.outline),
      ),
      child: Row(
        children: [
          GithubIcon(GithubIconName.info, size: 15, color: c.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: c.textMuted),
            ),
          ),
          const SizedBox(width: 8),
          BaseButton(label: '重试', onPressed: onRetry),
        ],
      ),
    );
  }
}
