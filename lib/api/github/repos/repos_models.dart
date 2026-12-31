/// 仓库列表项 / 详情。
///
/// 同时接受两个来源：
/// - GraphQL（仓库列表，带 [latestCommit] 的最新提交时间与内容，一次请求拿一页）；
/// - REST `GET /repos/{owner}/{repo}`（详情页补全，单仓库一次请求）。
class GithubRepo {
  const GithubRepo({
    required this.id,
    required this.name,
    required this.fullName,
    required this.ownerLogin,
    this.description,
    this.private = false,
    this.fork = false,
    this.archived = false,
    this.defaultBranch = 'main',
    this.language,
    this.stars = 0,
    this.forks = 0,
    this.pushedAt,
    this.updatedAt,
    this.htmlUrl,
    this.latestCommit,
  });

  /// 仓库 id。REST 返回 int、GraphQL 返回全局节点 ID（字符串），统一成字符串。
  final String id;
  final String name;
  final String fullName;
  final String ownerLogin;
  final String? description;
  final bool private;
  final bool fork;
  final bool archived;
  final String defaultBranch;
  final String? language;
  final int stars;
  final int forks;

  /// 最近一次 push 时间（GitHub 的排序依据，也是没有提交数据时的兜底）。
  final DateTime? pushedAt;
  final DateTime? updatedAt;
  final String? htmlUrl;

  /// 默认分支上最新一条提交（GraphQL 列表随仓库一起返回）。
  /// 空仓库 / 数据源不提供时为 null。
  final GithubCommit? latestCommit;

  DateTime? get lastActivityAt => latestCommit?.date ?? pushedAt ?? updatedAt;

  factory GithubRepo.fromJson(Map<String, dynamic> json) => GithubRepo(
    id: '${json['id'] ?? ''}',
    name: json['name'] as String? ?? '',
    fullName: json['full_name'] as String? ?? '',
    ownerLogin:
        (json['owner'] as Map<String, dynamic>?)?['login'] as String? ?? '',
    description: json['description'] as String?,
    private: json['private'] as bool? ?? false,
    fork: json['fork'] as bool? ?? false,
    archived: json['archived'] as bool? ?? false,
    defaultBranch: json['default_branch'] as String? ?? 'main',
    language: json['language'] as String?,
    stars: json['stargazers_count'] as int? ?? 0,
    forks: json['forks_count'] as int? ?? 0,
    pushedAt: DateTime.tryParse(json['pushed_at'] as String? ?? ''),
    updatedAt: DateTime.tryParse(json['updated_at'] as String? ?? ''),
    htmlUrl: json['html_url'] as String?,
  );

  /// GraphQL `Repository` 节点 → 模型。
  factory GithubRepo.fromGraphql(Map<String, dynamic> json) {
    final defaultBranchRef = json['defaultBranchRef'] as Map<String, dynamic>?;
    final target = defaultBranchRef?['target'] as Map<String, dynamic>?;

    return GithubRepo(
      id: '${json['id'] ?? ''}',
      name: json['name'] as String? ?? '',
      fullName: json['nameWithOwner'] as String? ?? '',
      ownerLogin:
          (json['owner'] as Map<String, dynamic>?)?['login'] as String? ?? '',
      description: json['description'] as String?,
      private: json['isPrivate'] as bool? ?? false,
      fork: json['isFork'] as bool? ?? false,
      archived: json['isArchived'] as bool? ?? false,
      defaultBranch: defaultBranchRef?['name'] as String? ?? 'main',
      language:
          (json['primaryLanguage'] as Map<String, dynamic>?)?['name']
              as String?,
      stars: json['stargazerCount'] as int? ?? 0,
      forks: json['forkCount'] as int? ?? 0,
      pushedAt: DateTime.tryParse(json['pushedAt'] as String? ?? ''),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
      htmlUrl: json['url'] as String?,
      latestCommit: target == null ? null : GithubCommit.fromGraphql(target),
    );
  }
}

/// 一条提交（REST 列表的 `commit` 子对象，或 GraphQL 的 Commit 节点）。
class GithubCommit {
  const GithubCommit({
    required this.sha,
    required this.message,
    this.authorName,
    this.authorLogin,
    this.date,
    this.htmlUrl,
  });

  final String sha;
  final String message;
  final String? authorName;
  final String? authorLogin;
  final DateTime? date;
  final String? htmlUrl;

  String get shortSha => sha.length <= 7 ? sha : sha.substring(0, 7);

  /// 提交信息首行（GitHub 原始 message 含 body，列表只展示首行）。
  String get summary {
    final line = message.split('\n').first.trim();
    return line.isEmpty ? '(无提交信息)' : line;
  }

  factory GithubCommit.fromJson(Map<String, dynamic> json) {
    final commit = json['commit'] as Map<String, dynamic>? ?? const {};
    final author = commit['author'] as Map<String, dynamic>? ?? const {};
    return GithubCommit(
      sha: json['sha'] as String? ?? '',
      message: commit['message'] as String? ?? '',
      authorName: author['name'] as String?,
      authorLogin:
          (json['author'] as Map<String, dynamic>?)?['login'] as String?,
      date: DateTime.tryParse(author['date'] as String? ?? ''),
      htmlUrl: json['html_url'] as String?,
    );
  }

  /// GraphQL `Commit` 节点（`history.nodes` / `defaultBranchRef.target`）→ 模型。
  factory GithubCommit.fromGraphql(Map<String, dynamic> json) {
    final author = json['author'] as Map<String, dynamic>?;
    return GithubCommit(
      sha: json['oid'] as String? ?? '',
      message: json['messageHeadline'] as String? ?? '',
      authorName: author?['name'] as String?,
      authorLogin:
          (author?['user'] as Map<String, dynamic>?)?['login'] as String?,
      date: DateTime.tryParse(json['committedDate'] as String? ?? ''),
      htmlUrl: json['url'] as String?,
    );
  }
}
