/// GitHub 账号类型——决定仓库列表走哪条查询。
enum GithubAccountKind { user, organization }

/// 已登录用户。
class GithubUser {
  const GithubUser({
    required this.login,
    this.name,
    this.avatarUrl,
    this.htmlUrl,
    this.publicRepos = 0,
  });

  final String login;
  final String? name;
  final String? avatarUrl;
  final String? htmlUrl;
  final int publicRepos;

  factory GithubUser.fromJson(Map<String, dynamic> json) => GithubUser(
    login: json['login'] as String? ?? '',
    name: json['name'] as String?,
    avatarUrl: json['avatar_url'] as String?,
    htmlUrl: json['html_url'] as String?,
    publicRepos: json['public_repos'] as int? ?? 0,
  );
}

/// 用户所属组织。
class GithubOrg {
  const GithubOrg({
    required this.login,
    this.description,
    this.avatarUrl,
    this.htmlUrl,
  });

  final String login;
  final String? description;
  final String? avatarUrl;
  final String? htmlUrl;

  factory GithubOrg.fromJson(Map<String, dynamic> json) => GithubOrg(
    login: json['login'] as String? ?? '',
    description: json['description'] as String?,
    avatarUrl: json['avatar_url'] as String?,
    htmlUrl: json['url'] as String? ?? json['html_url'] as String?,
  );
}

/// `viewer` 一次查询拿到的快照：当前用户 + 所属组织（首页只需一次请求）。
class GithubViewerSnapshot {
  const GithubViewerSnapshot({required this.user, required this.orgs});

  final GithubUser user;
  final List<GithubOrg> orgs;
}

/// 仓库列表的「归属身份」：个人账号或某个组织。
///
/// 首页的切换器只认这个类型，页面不关心背后是 `viewer.repositories`
/// 还是 `organization.repositories`。
class GithubAccount {
  const GithubAccount({
    required this.login,
    required this.kind,
    this.description,
  });

  final String login;
  final GithubAccountKind kind;
  final String? description;

  bool get isPersonal => kind == GithubAccountKind.user;

  factory GithubAccount.personal(GithubUser user) => GithubAccount(
    login: user.login,
    kind: GithubAccountKind.user,
    description: user.name,
  );

  factory GithubAccount.organization(GithubOrg org) => GithubAccount(
    login: org.login,
    kind: GithubAccountKind.organization,
    description: org.description,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GithubAccount && other.login == login && other.kind == kind;

  @override
  int get hashCode => Object.hash(login, kind);
}
