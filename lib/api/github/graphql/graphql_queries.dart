// GitHub GraphQL 查询文档（仓库 / 提交 / 账号快照）。
//
// 单独成文件：端点只负责发请求与解析；查询文本与字段形状集中在这里，
// 便于对照 GitHub schema 校验与审阅。

const String githubRepoFields = '''
fragment RepoFields on Repository {
id
name
nameWithOwner
owner { login }
description
isPrivate
isFork
isArchived
defaultBranchRef {
  name
  target {
    ... on Commit {
      oid
      messageHeadline
      committedDate
      url
      author { name user { login } }
    }
  }
}
primaryLanguage { name }
stargazerCount
forkCount
pushedAt
updatedAt
url
}
''';

const String githubViewerQuery = '''
query Viewer {
viewer {
  login
  name
  avatarUrl
  url
  organizations(first: 100) {
    nodes { login description avatarUrl url }
  }
}
}
''';

const String githubViewerReposQuery = '''
query ViewerRepos(\$first: Int!, \$after: String) {
viewer {
  repositories(
    first: \$first
    after: \$after
    affiliations: [OWNER]
    ownerAffiliations: [OWNER]
    orderBy: {field: PUSHED_AT, direction: DESC}
  ) {
    pageInfo { hasNextPage endCursor }
    nodes { ...RepoFields }
  }
}
}
$githubRepoFields''';

const String githubOrgReposQuery = '''
query OrgRepos(\$login: String!, \$first: Int!, \$after: String) {
organization(login: \$login) {
  repositories(
    first: \$first
    after: \$after
    orderBy: {field: PUSHED_AT, direction: DESC}
  ) {
    pageInfo { hasNextPage endCursor }
    nodes { ...RepoFields }
  }
}
}
$githubRepoFields''';

const String githubRepoCommitsQuery = '''
query RepoCommits(\$owner: String!, \$name: String!, \$first: Int!, \$after: String) {
repository(owner: \$owner, name: \$name) {
  defaultBranchRef {
    target {
      ... on Commit {
        history(first: \$first, after: \$after) {
          pageInfo { hasNextPage endCursor }
          nodes {
            oid
            messageHeadline
            committedDate
            url
            author { name user { login } }
          }
        }
      }
    }
  }
}
}
''';
