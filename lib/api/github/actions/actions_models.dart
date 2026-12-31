/// Actions 的 run 状态筛选（GitHub `status` 查询参数）。
///
/// 只保留首页真正会用的四档；GitHub 还接受 queued / requested / waiting /
/// pending 等细粒度值，这里不需要。
enum WorkflowRunFilter {
  all('', '全部'),
  success('success', '成功'),
  failure('failure', '失败'),
  inProgress('in_progress', '进行中');

  const WorkflowRunFilter(this.query, this.label);

  /// 传给 `?status=` 的值；空 = 不筛。
  final String query;
  final String label;
}

class WorkflowRunModel {
  const WorkflowRunModel({
    required this.id,
    required this.name,
    required this.status,
    this.conclusion,
    this.displayTitle = '',
    this.branch = '',
    this.event = '',
    this.runNumber = 0,
    this.headSha = '',
    this.actorLogin,
    this.createdAt,
    this.updatedAt,
    this.htmlUrl,
  });

  final int id;

  /// workflow 名称（yml 里的 name）。
  final String name;

  /// run 展示标题，通常是触发它的提交信息首行。
  final String displayTitle;
  final String status;
  final String? conclusion;
  final String branch;
  final String event;
  final int runNumber;
  final String headSha;
  final String? actorLogin;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? htmlUrl;

  bool get isCompleted => status == 'completed';
  bool get isSuccess => conclusion == 'success';
  bool get isFailure =>
      conclusion == 'failure' ||
      conclusion == 'timed_out' ||
      conclusion == 'cancelled' ||
      conclusion == 'action_required';

  String get shortSha =>
      headSha.length <= 7 ? headSha : headSha.substring(0, 7);

  factory WorkflowRunModel.fromJson(Map<String, dynamic> json) =>
      WorkflowRunModel(
        id: json['id'] as int? ?? 0,
        name: json['name'] as String? ?? '',
        displayTitle: json['display_title'] as String? ?? '',
        status: json['status'] as String? ?? 'unknown',
        conclusion: json['conclusion'] as String?,
        branch: json['head_branch'] as String? ?? '',
        event: json['event'] as String? ?? '',
        runNumber: json['run_number'] as int? ?? 0,
        headSha: json['head_sha'] as String? ?? '',
        actorLogin:
            (json['actor'] as Map<String, dynamic>?)?['login'] as String?,
        createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
        updatedAt: DateTime.tryParse(json['updated_at'] as String? ?? ''),
        htmlUrl: json['html_url'] as String?,
      );
}

class WorkflowJobModel {
  const WorkflowJobModel({
    required this.id,
    required this.name,
    required this.status,
    this.conclusion,
    this.startedAt,
    this.completedAt,
    this.htmlUrl,
  });

  final int id;
  final String name;
  final String status;
  final String? conclusion;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final String? htmlUrl;

  bool get isSuccess => conclusion == 'success';

  factory WorkflowJobModel.fromJson(Map<String, dynamic> json) =>
      WorkflowJobModel(
        id: json['id'] as int? ?? 0,
        name: json['name'] as String? ?? '',
        status: json['status'] as String? ?? 'unknown',
        conclusion: json['conclusion'] as String?,
        startedAt: DateTime.tryParse(json['started_at'] as String? ?? ''),
        completedAt: DateTime.tryParse(json['completed_at'] as String? ?? ''),
        htmlUrl: json['html_url'] as String?,
      );
}
