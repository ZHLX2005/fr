import 'package:flutter/material.dart';

import '../../api/github/github.dart';
import '../../design_tokens/spacing.dart';
import '../theme/context/colors.dart';
import '../ui/global/nav/main.dart';
import 'github_format.dart';
import 'github_icons.dart';
import 'github_launcher.dart';
import 'github_run_status.dart';
import 'github_widgets.dart';

/// 仓库的 Actions 列表：状态筛选 + 分页 + 按需展开 jobs。
///
/// jobs 只在点开某个 run 时才请求（GitHub 的 runs 列表不带 job 明细），
/// 不展开就只花一次列表请求。
class GithubActionsPage extends StatefulWidget {
  const GithubActionsPage({
    super.key,
    required this.api,
    required this.owner,
    required this.repo,
  });

  final GithubApi api;
  final String owner;
  final String repo;

  @override
  State<GithubActionsPage> createState() => _GithubActionsPageState();
}

class _GithubActionsPageState extends State<GithubActionsPage> {
  WorkflowRunFilter _filter = WorkflowRunFilter.all;
  List<WorkflowRunModel> _runs = const [];
  int? _nextPage;
  bool _loading = true;
  bool _loadingMore = false;
  String _error = '';

  /// 「加载更多」失败的原文：保留已加载的 runs，只在页脚显示原因 + 重试。
  String _loadMoreError = '';

  int? _expandedRunId;
  final Map<int, List<WorkflowJobModel>> _jobs = {};
  final Map<int, String> _jobErrors = {};
  final Set<int> _jobsLoading = {};

  int _reloadId = 0;

  @override
  void initState() {
    super.initState();
    _loadRuns();
  }

  Future<void> _loadRuns({bool reset = true}) async {
    final reloadId = reset ? ++_reloadId : _reloadId;
    final page = reset ? 1 : (_nextPage ?? 1);

    setState(() {
      if (reset) {
        _loading = true;
        _error = '';
        _loadMoreError = '';
        _runs = const [];
        _nextPage = null;
        _expandedRunId = null;
      } else {
        _loadingMore = true;
        _loadMoreError = '';
      }
    });

    try {
      final result = await widget.api.actions.listRuns(
        owner: widget.owner,
        repo: widget.repo,
        page: page,
        filter: _filter,
      );
      if (!mounted || reloadId != _reloadId) return;
      setState(() {
        _runs = reset ? result.items : [..._runs, ...result.items];
        _nextPage = result.nextPage;
        _loading = false;
        _loadingMore = false;
      });
    } on GithubApiException catch (e) {
      if (!mounted || reloadId != _reloadId) return;
      setState(() {
        if (reset) {
          _error = e.message;
          _loading = false;
        } else {
          _loadMoreError = e.message;
        }
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || reloadId != _reloadId) return;
      setState(() {
        if (reset) {
          _error = '读取 Actions 失败：$e';
          _loading = false;
        } else {
          _loadMoreError = '读取下一页失败：$e';
        }
        _loadingMore = false;
      });
    }
  }

  Future<void> _toggleRun(WorkflowRunModel run) async {
    if (_expandedRunId == run.id) {
      setState(() => _expandedRunId = null);
      return;
    }
    setState(() => _expandedRunId = run.id);
    if (_jobs.containsKey(run.id) || _jobsLoading.contains(run.id)) return;

    setState(() => _jobsLoading.add(run.id));
    try {
      final jobs = await widget.api.actions.listJobs(
        owner: widget.owner,
        repo: widget.repo,
        runId: run.id,
      );
      if (!mounted) return;
      setState(() {
        _jobs[run.id] = jobs;
        // 重试成功要清掉上一次的失败原因，否则 _buildJobs 仍优先显示旧错误。
        _jobErrors.remove(run.id);
        _jobsLoading.remove(run.id);
      });
    } on GithubApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _jobErrors[run.id] = e.message;
        _jobsLoading.remove(run.id);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _jobErrors[run.id] = '读取 jobs 失败：$e';
        _jobsLoading.remove(run.id);
      });
    }
  }

  void _changeFilter(WorkflowRunFilter filter) {
    if (_filter == filter) return;
    setState(() {
      _filter = filter;
      _jobs.clear();
      _jobErrors.clear();
    });
    _loadRuns();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      appBar: AppNavBar.standard(
        title: 'Actions · ${widget.repo}',
        actions: [
          GithubIconButton(
            icon: GithubIconName.refresh,
            tooltip: '刷新',
            onPressed: _loading ? null : () => _loadRuns(),
          ),
          GithubIconButton(
            icon: GithubIconName.external,
            tooltip: '在 GitHub 打开 Actions',
            onPressed: () => openGithubUrl(
              context,
              'https://github.com/${widget.owner}/${widget.repo}/actions',
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.sm,
              AppSpacing.xs,
              AppSpacing.sm,
              AppSpacing.xs,
            ),
            child: Row(
              children: [
                for (final filter in WorkflowRunFilter.values) ...[
                  GithubFilterChip(
                    key: ValueKey('github-run-filter-${filter.name}'),
                    label: filter.label,
                    selected: _filter == filter,
                    onTap: () => _changeFilter(filter),
                  ),
                  if (filter != WorkflowRunFilter.values.last)
                    const SizedBox(width: 6),
                ],
                const Spacer(),
                Text(
                  '${_runs.length} 个 run',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: c.textMuted),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(child: _buildList()),
        ],
      ),
    );
  }

  Widget _buildList() {
    if (_loading) {
      return const GithubLoadingView(label: '正在读取 Actions…');
    }
    if (_error.isNotEmpty) {
      return GithubErrorView(message: _error, onRetry: () => _loadRuns());
    }
    if (_runs.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(AppSpacing.sm),
        children: [
          GithubEmptyView(
            icon: GithubIconName.actions,
            message: _filter == WorkflowRunFilter.all
                ? '这个仓库还没有 workflow run'
                : '没有「${_filter.label}」状态的 run',
          ),
        ],
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadRuns(),
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.sm,
          AppSpacing.xs,
          AppSpacing.sm,
          AppSpacing.lg,
        ),
        itemCount: _runs.length + 1,
        itemBuilder: (context, index) {
          if (index == _runs.length) {
            return GithubPageFooter(
              hasMore: _nextPage != null,
              loading: _loadingMore,
              itemCount: _runs.length,
              error: _loadMoreError.isEmpty ? null : _loadMoreError,
              onLoadMore: () => _loadRuns(reset: false),
            );
          }
          final run = _runs[index];
          return _RunCard(
            run: run,
            expanded: _expandedRunId == run.id,
            jobs: _jobs[run.id],
            jobError: _jobErrors[run.id],
            jobsLoading: _jobsLoading.contains(run.id),
            onToggle: () => _toggleRun(run),
            onOpenOnGithub: () => openGithubUrl(context, run.htmlUrl),
          );
        },
      ),
    );
  }
}

class _RunCard extends StatelessWidget {
  const _RunCard({
    required this.run,
    required this.expanded,
    required this.jobs,
    required this.jobError,
    required this.jobsLoading,
    required this.onToggle,
    required this.onOpenOnGithub,
  });

  final WorkflowRunModel run;
  final bool expanded;
  final List<WorkflowJobModel>? jobs;
  final String? jobError;
  final bool jobsLoading;
  final VoidCallback onToggle;
  final VoidCallback onOpenOnGithub;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = githubRunColor(context, run.status, run.conclusion);

    return GithubOutlinePanel(
      onTap: onToggle,
      margin: const EdgeInsets.only(bottom: AppSpacing.xs),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.xs + 2,
        4,
        AppSpacing.xs + 2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GithubIcon(
                githubRunIcon(run.status, run.conclusion),
                size: 16,
                color: color,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      run.name.isEmpty ? '(未命名 workflow)' : run.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: c.text,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      run.displayTitle.isEmpty
                          ? run.shortSha
                          : run.displayTitle,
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
              AnimatedRotation(
                turns: expanded ? 0.25 : 0,
                duration: const Duration(milliseconds: 160),
                child: GithubIcon(
                  GithubIconName.chevronRight,
                  size: 15,
                  color: c.textMuted,
                ),
              ),
              const SizedBox(width: 4),
            ],
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs),
            child: Text(
              [
                if (run.branch.isNotEmpty) run.branch,
                if (run.event.isNotEmpty) run.event,
                '#${run.runNumber}',
                run.shortSha,
                if (run.actorLogin != null) run.actorLogin!,
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: c.textMuted),
            ),
          ),
          if (expanded) ...[
            const SizedBox(height: AppSpacing.xs),
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs),
              child: _buildJobs(context),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildJobs(BuildContext context) {
    final c = context.colors;
    if (jobsLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: SizedBox(
          height: 20,
          width: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (jobError != null) {
      return Row(
        children: [
          Expanded(
            child: Text(
              jobError!,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: c.textMuted),
            ),
          ),
          GithubIconButton(
            icon: GithubIconName.external,
            tooltip: '在 GitHub 打开 run',
            onPressed: onOpenOnGithub,
          ),
        ],
      );
    }

    final list = jobs ?? const <WorkflowJobModel>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 1),
        const SizedBox(height: AppSpacing.xs),
        if (list.isEmpty)
          Text(
            '这个 run 没有 job 明细',
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: c.textMuted),
          )
        else
          for (final job in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  GithubIcon(
                    githubRunIcon(job.status, job.conclusion),
                    size: 13,
                    color: githubRunColor(context, job.status, job.conclusion),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      job.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.labelSmall?.copyWith(color: c.text),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    [
                      githubRunLabel(job.status, job.conclusion),
                      if (job.startedAt != null && job.completedAt != null)
                        _durationLabel(job.startedAt!, job.completedAt!),
                    ].join(' · '),
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: c.textMuted),
                  ),
                ],
              ),
            ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: onOpenOnGithub,
            icon: GithubIcon(
              GithubIconName.external,
              size: 13,
              color: c.textMuted,
            ),
            label: const Text(
              '在 GitHub 打开 run',
              style: TextStyle(fontSize: 12),
            ),
            style: TextButton.styleFrom(
              foregroundColor: c.textMuted,
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
      ],
    );
  }

  static String _durationLabel(DateTime start, DateTime end) {
    final d = end.difference(start);
    if (d.inMinutes < 1) return '${d.inSeconds}s';
    if (d.inHours < 1) return '${d.inMinutes}m ${d.inSeconds % 60}s';
    return '${d.inHours}h ${d.inMinutes % 60}m';
  }
}
