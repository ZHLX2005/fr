---
name: A07-API模块规范与拦截器链
description: FR lib/api/ 的「目录即后端」规范——目录结构、铁律、ApiClient 拦截器链、token 生命周期与新增端点工作流。新增 API 端点、接入新后端或做 lib/api/ 防腐蚀自查时读取。
---

# 小豆子 FR — API 模块规范

> **何时读**：新增 API 端点 / 接入新后端 / 业务代码要发 HTTP 请求 / `lib/api/` 防腐蚀自查时。核心一句话：**目录即后端、深目录轻文件、全局拦截器链**。
>
> **快照说明（2026-10 合并进 flutter-work-flow 时核对）**：下方目录树与行数为 2026-07 快照；此后 `lib/api/` 已新增 `authhub/`、`pi/`、`remotetype/`、`user/`、`goframe/{ai,room,group,oidc}/` 等同级后端目录（均遵守同一条"目录=后端"铁律）。铁律与 SOP 仍为现行规范，目录清单以实际 `lib/api/` 为准。

## 实际目录结构

```
lib/api/                                 33 files / 1424 lines
├── api_module.dart        (24行)  ← barrel export
├── api_config.dart        (30行)  ← baseUrl + timeout
├── api_client.dart        (197行) ← 拦截器链 + HTTP 核心
├── api_response.dart      (38行)  ← ApiResponse / ApiException
│
├── token/                              ← Token 生命周期
│   ├── token_storage.dart   (66行)    ← SharedPreferences 实现
│   └── token_manager.dart   (63行)    ← 获取/缓存/refresh
│
├── interceptors/                        ← 拦截器链
│   ├── auth_interceptor.dart   (37行)  ← Bearer 注入 + 401 refresh
│   ├── logging_interceptor.dart (30行) ← 请求/响应日志
│   └── retry_interceptor.dart   (39行) ← 5xx 指数退避重试
│
├── goframe/                            ── 小豆子 GoFrame 后端
│   ├── goframe.dart          (10行)    ← barrel
│   ├── goframe_config.dart    (6行)    ← baseUrl 常量
│   ├── kv/
│   │   ├── kv.dart            (1行)    ← barrel
│   │   └── kv_endpoint.dart   (67行)   ← get/set/delete/list
│   ├── file/
│   │   ├── file.dart          (1行)    ← barrel
│   │   └── file_endpoint.dart  (103行) ← upload/metadata/delete
│   ├── download/
│   │   ├── download.dart      (2行)    ← barrel
│   │   ├── download_controller.dart (16行) ← cancel/pause/resume
│   │   └── apk_endpoint.dart   (131行) ← 流式下载 + 断点续传
│   └── article/
│       ├── article.dart       (1行)    ← barrel
│       └── article_endpoint.dart (51行) ← AI 文章编辑
│
├── github/                             ── GitHub API（2026-12 重做，issues 已删除）
│   ├── github.dart                     ← barrel
│   ├── github_api.dart                 ← GithubApi 组合入口（token + 共享 client）
│   ├── github_config.dart              ← baseUrl / graphqlUrl / version / 统一 headers
│   ├── github_exception.dart           ← GithubApiException（含速率限制语义）
│   ├── github_page.dart                ← 分页结果（游标 nextCursor / 页码 nextPage）
│   ├── graphql/                        ← graphql_endpoint（发请求/解析）+ graphql_queries（查询文档）
│   ├── users/                          ← 账号模型（GithubUser / GithubOrg / GithubAccount）
│   ├── repos/                          ← 仓库模型（REST 详情 / GraphQL 节点）
│   └── actions/                        ← workflow runs（状态筛选 / REST 页码）+ jobs
│
├── minimax/                            ── MiniMax TTS
│   ├── minimax.dart           (8行)    ← barrel
│   ├── minimax_config.dart    (13行)   ← WS URL / 默认音色
│   └── models/
│       └── tts_models.dart    (67行)   ← SynthesisParams / TaskState
│
├── notion/                             ── Notion REST API (3 步上传图床)
│   ├── notion.dart             (10行)   ← barrel
│   ├── notion_config.dart      (15行)   ← baseUrl + version + 5MB 上限
│   ├── notion_exception.dart   (14行)   ← NotionApiException
│   ├── database_endpoint.dart  (~85行)  ← getDatabase / queryLatestPage / listDatabases
│   ├── page_endpoint.dart      (~85行)  ← createPageWithTimestamp
│   └── file_endpoint.dart      (~160行) ← 3 步上传（createFileUpload → sendFileContent → appendImageBlock）
│
└── providers/
    └── api_providers.dart     (49行)   ← Riverpod 注入全部 endpoint
```

## 模块依赖矩阵

| 文件 | 导入 | 行数 | 角色 |
|------|------|------|------|
| `api_client.dart` | api_config, api_response, interceptors/*, token/token_manager | 197 | **核心** — 拦截器链编排 |
| `api_config.dart` | — | 30 | 配置常量 |
| `api_response.dart` | — | 38 | 响应模型 |
| `token/token_manager.dart` | token_storage | 63 | Token 生命周期 |
| `token/token_storage.dart` | shared_preferences | 66 | 持久化 |
| `interceptors/*` | api_client, api_response, token_manager | 30-39 | 拦截器，每个 1 职责 |
| `goframe/*/kv_endpoint.dart` | api_client, api_response | 67 | **端点** |
| `goframe/*/file_endpoint.dart` | api_client, api_response | 103 | **端点** |
| `goframe/*/apk_endpoint.dart` | api_config, download_controller, http, path_provider, io | 131 | **端点**（流式，直连 http） |
| `goframe/*/article_endpoint.dart` | api_client, api_response | 51 | **端点** |
| `github/*/*_endpoint.dart` | github_config, github_page, *_models, http | <200 | **端点**（独立 baseUrl，自持 http） |
| `minimax/models/*` | — | 67 | **纯模型** |
| `providers/api_providers.dart` | 全部 goframe endpoint + api_client + token | 49 | DI 组装 |

## 模块职责边界

| 模块 | 职责 | 禁止混入 |
|------|------|---------|
| `api_client.dart` | 拦截器链 + HTTP 核心 + `ApiResponse` 解析 | 业务 URL、业务模型 |
| `api_config.dart` | baseUrl、timeout 配置 | 任何运行时代码 |
| `api_response.dart` | `ApiResponse<T>`、`ApiException` 定义 | 业务字段 |
| `interceptors/` | 横切关注点：auth / log / retry | 业务逻辑、状态管理 |
| `token/` | Token 生命周期：缓存、持久化、refresh | HTTP 细节 |
| `goframe/` | 小豆子 GoFrame 后端 (47.110.80.47:8988) | 其他后端逻辑 |
| `github/` | GitHub REST API (api.github.com) | GoFrame/Minimax 逻辑 |
| `minimax/` | MiniMax TTS 配置 + 模型定义 | HTTP 请求细节 |
| `notion/` | Notion REST API：Database / Page / File Upload（图床 3 步上传） | 其他后端逻辑 |
| `providers/` | Riverpod DI 组装 | 任何业务逻辑 |

## 铁律（Hard Rules）

### Rule 0：新增 API 请求必须走 `lib/api/`

```dart
// ❌ 禁止：在业务代码中直接 import http 发请求
import 'package:http/http.dart' as http;
class FooService {
  Future<X> fetch() async {
    final res = await http.get(Uri.parse('https://...')); // ❌ 散落
  }
}

// ✅ 必须：在 lib/api/ 下加 endpoint，业务代码只 import api 层
import '../api/goframe/kv/kv_endpoint.dart';
class FooService {
  final KvEndpoint _kv;
  Future<X> fetch() => _kv.get('key');
}
```

> **现行例外（2026-10 核对）**：`goframe/room/room_endpoint.dart` 自持 http.Client（relay 响应非 GoFrame 包裹格式）；`services/api_client.dart`、`services/apk_download_service.dart`、`services/ai_chat/agent_chat_provider.dart` 等仍在 services 直连 http —— 属于历史遗留/特殊协议（APK 流式下载、Relay、旧 chat），新代码不要模仿；迁移它们属于单独重构任务。Notion 端点文件直接位于 `lib/api/notion/` 根（database/page/file），未按“每端点一子目录”，以现状为准。

### Rule 1：子目录 = 后端名称，同级排列

```
lib/api/goframe/   ← 自己后端的 API
lib/api/github/    ← GitHub 的 API
lib/api/minimax/   ← MiniMax 的 API
```

不看代码就知道依赖了哪些远端服务。新增后端直接加同级目录。

### Rule 2：深目录、轻文件

每个端点（kv、file、download、article）各自是一个子目录，文件控制在 **200 行以内**。

```
goframe/download/
├── download.dart              (2行)   ← barrel
├── download_controller.dart   (16行)  ← 工具类
└── apk_endpoint.dart          (131行) ← 业务端点
```

barrel 文件只做 `export`，不含业务逻辑。

### Rule 3：共享基础设施，不共享 baseUrl

| 后端 | baseUrl | HTTP 方式 |
|------|---------|----------|
| goframe/ | 走 `api_client.dart`（统一拦截器链） | `ApiClient.request()` |
| github/ | 自持 `http.Client`（不同 baseUrl/header 规范） | `_client.get/post/patch` |
| minimax/ | 纯模型 + 配置（WS 会话在 service 层管理） | 不发起 HTTP |

不同 baseUrl 的后端不强行套同一拦截器链，避免拦截器污染。

### Rule 4：Provider 注入优先，手动 new 其次

```dart
// ✅ 优先：通过 Riverpod Provider 注入
class SomeNotifier extends StateNotifier<X> {
  SomeNotifier(this._kv) : super(...);
  final KvEndpoint _kv;
}

// providers/api_providers.dart 已有全部 endpoint 的 Provider
final someProvider = StateNotifierProvider<SomeNotifier, X>((ref) {
  return SomeNotifier(ref.watch(kvEndpointProvider));
});
```

```dart
// ❌ 避免：业务代码中手动构造 ApiClient（除非 Lab Demo 等一次性场景）
// 会导致 token 状态无法共享、拦截器链重复创建
final client = ApiClient(config: ..., tokenManager: ...); // ❌
```

---

## 反正面案例

### bad_example — 层级混乱

```dart
// ❌ core/ + endpoints/ 两个抽象层，分不清哪个属于哪个后端
lib/api/
├── core/                   // "core" 是什么后端？
├── endpoints/              // "endpoints" 是什么维度？
└── minimax/                // 突然冒出个具体后端名
```

### good_eg — 目录 = 后端

```dart
// ✅ 每个目录代表一个后端，一视同仁同级排列
lib/api/
├── goframe/                // 小豆子后端
├── github/                 // GitHub API
└── minimax/                // MiniMax TTS
```

### bad_example — 大文件违反单一职责

```dart
// ❌ 旧 services/api_client.dart (439行)
// 同时处理：HTTP 客户端 + KV 调用 + 文件上传 + 流式下载 + 平台判断
class ApiService {
  static const String baseUrl = 'http://47.110.80.47:8988';  // 配置
  static Future<bool> setKv(...) { ... }                     // KV 业务
  static Future<String?> downloadApkToLocal(...) { ... }      // 流式下载
  // ... 440 行
}
```

### good_eg — 每个文件只做一件事

```dart
// ✅ goframe/kv/kv_endpoint.dart (67行) — 只做 KV 请求
class KvEndpoint {
  final ApiClient _client;
  KvEndpoint(this._client);

  Future<ApiResponse<KvItem?>> get(String key) => _client.request<KvItem>(
    method: 'GET',
    path: '/api/v1/kv/$key',
    fromJson: (json) => KvItem.fromJson(json),
  );
  // set() / delete() / list() ...
}

// ✅ goframe/download/download_controller.dart (16行) — 只做下载控制
class DownloadController { ... }

// ✅ goframe/download/apk_endpoint.dart (131行) — 只做 APK 流式下载
class ApkDownloadEndpoint { ... }
```

### bad_example — 后端间用错 baseUrl

```dart
// ❌ GitHub 端点走了 GoFrame 的拦截器链
final response = await _apiClient.request(
  method: 'GET',
  path: 'https://api.github.com/repos/owner/repo/actions/runs',
  // 拦截器会注入 'Authorization: Bearer <goframe-token>'，但 GitHub 需要自己的 token
);
```

### good_eg — 不同后端各走各的 HTTP

```dart
// ✅ goframe: 走统一拦截器链（共享 auth/log/retry）
class KvEndpoint {
  final ApiClient _client;  // 拦截器链处理 token + log + retry
}

// ✅ github: 自持 http.Client（不同 baseUrl + 不同 auth）
class GithubActionsEndpoint {
  final String token;           // GitHub PAT
  final http.Client _client;    // 自持 client
  Map<String, String> get _headers => {
    'Authorization': 'Bearer $token',
    'Accept': 'application/vnd.github+json',
  };
}
```

---

## 日常工作流

### 新增一个 GoFrame 端点

```dart
// 1. lib/api/goframe/xxx/xxx.dart  ← barrel
export 'xxx_endpoint.dart';

// 2. lib/api/goframe/xxx/xxx_endpoint.dart  ← endpoint
class XxxEndpoint {
  final ApiClient _client;
  XxxEndpoint(this._client);

  Future<ApiResponse<XxxResult>> doSomething() =>
      _client.request<XxxResult>(method: 'GET', path: '/api/v1/xxx', ...);
}

// 3. lib/api/goframe/goframe.dart  ← 注册 barrel
export 'xxx/xxx.dart';

// 4. lib/api/providers/api_providers.dart  ← 注入
final xxxEndpointProvider = Provider<XxxEndpoint>((ref) {
  return XxxEndpoint(ref.watch(apiClientProvider));
});
```

### 新增一个后端

```bash
# 1. 创建目录（同级排列）
mkdir -p lib/api/newbackend/

# 2. 写 barrel + endpoint（参考 goframe/kv/ 的模式）

# 3. 注册顶层 barrel
echo "export 'newbackend/newbackend.dart';" >> lib/api/api_module.dart
```

### 已有后端参考

- **简单 CRUD** → `goframe/kv/` 模式（走 ApiClient 拦截器链）
- **第三方 API + Bearer token + 自持 http.Client** → `github/repos/` 模式
- **游标分页（避免 N+1）** → `github/graphql/` 模式：列表节点自带详情字段，`after: endCursor` 翻页
- **多步上传（图床）** → `notion/file_endpoint.dart` 模式（3 步上传 + 手工 multipart）

### 业务代码中使用的正确姿势

```dart
// ✅ StateNotifier + Provider 注入（推荐）
class FooNotifier extends StateNotifier<FooState> {
  final KvEndpoint _kv;
  FooNotifier(this._kv) : super(FooState.initial());

  Future<void> load() async {
    final res = await _kv.get('foo');
    // ...
  }
}

final fooProvider = StateNotifierProvider<FooNotifier, FooState>((ref) {
  return FooNotifier(ref.watch(kvEndpointProvider));
});

// ✅ ConsumerWidget 中直接读取
class FooPage extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final foo = ref.watch(fooProvider);
    // ...
  }
}
```

## 代码异味自动检测命令

以下命令应定期运行（或在 CI 中检查），防止 API 调用散落到业务代码中：

```bash
# 检测 1：业务代码中是否出现了 http.get/post 等裸调用
# 业务代码不应直接使用 http 包
grep -rn "http\.\(get\|post\|put\|delete\|patch\)" lib/ \
  --include="*.dart" \
  --exclude-dir=api --exclude-dir=generated \
  --exclude-dir=services
# ↑ 如果在 lib/core/、lib/providers/、lib/screens/ 等目录发现 http 调用，就是违规

# 检测 2：业务代码中是否直接 import http 包
grep -rn "package:http/http.dart" lib/ \
  --include="*.dart" \
  --exclude-dir=api --exclude-dir=generated
# ↑ 只在 lib/api/ 下允许 import http

# 检测 3：lib/api/ 中是否有文件超 200 行
find lib/api -name "*.dart" -exec wc -l {} + | sort -rn | awk '$1 > 200'

# 检测 4：barrel 文件是否混入了业务逻辑
grep -rn "class \|Future\|import 'package:" lib/api --include="*dart" \
  | grep -E "/(goframe|github|minimax)/[a-z]+\.dart:" \
  | grep -v "_endpoint\|_models\|_config\|_exception\|_controller\|_test"

# 检测 5：业务代码中是否硬编码了 API URL
grep -rn "https\?://" lib/ \
  --include="*.dart" \
  --exclude-dir=api --exclude-dir=generated
# ↑ URL 只能出现在 lib/api/*/xxx_config.dart 中
```

---

## Notion 后端（第三方后端 + 3 步上传）

2026-07 加进来。用 Notion 数据库当图床：拍照后 append 到最新 page 末尾。

### 实际目录结构

```
lib/api/notion/                            ← Notion REST API（自持 http.Client）
├── notion.dart                  (10行)    ← barrel
├── notion_config.dart           (15行)    ← baseUrl + version + 5MB 上限
├── notion_exception.dart        (14行)    ← NotionApiException (statusCode/code/message)
├── database_endpoint.dart       (~85行)   ← getDatabase / queryLatestPage / listDatabases
├── page_endpoint.dart           (~85行)   ← createPageWithTimestamp (mention.date 模板)
└── file_endpoint.dart           (~160行)  ← createFileUpload / sendFileContent / appendImageBlock

test/api/notion/                           ← 链路测试（已入库：.gitignore 白名单放行 test/api/**；token 用空默认 + 本地注入，不进 CI secrets）
├── notion_test_helpers.dart              ← token/db_id 环境变量 + 517 字节测试图
├── database_endpoint_test.dart           ← getDatabase / queryLatestPage / listDatabases
├── page_endpoint_test.dart               ← createPageWithTimestamp + 错误处理
└── file_endpoint_test.dart               ← createFileUpload + 3 步链路 + 无效 token
```

### 文件上传的 3 步语义（关键）

Notion 单图上传**必须**分 3 步，1 个 HTTP 请求搞不定：

| 步骤 | API | 作用 |
|------|-----|------|
| 1 | `POST /v1/file_uploads` | 创建 file_upload 对象，拿到 `upload_id`（设置 content_length 必须准确） |
| 2 | `POST /v1/file_uploads/{id}/send` | multipart/form-data 上传字节（form 字段名固定为 `file`） |
| 3 | `PATCH /v1/blocks/{page_id}/children` | 把 image block（`type: file_upload`）追加到 page |

参考源码：notion-cli 参考仓库已移出 `.claude/repo/`（历史决策记录；以 Notion 官方 API 文档为准）。

### 关键决策

| 决策 | 选择 | 理由 |
|------|------|------|
| API 调用方式 | 自持 http.Client（github 模式） | 不混用 GoFrame 拦截器链；Notion 错误语义不同 |
| 多步上传 vs 单步 | 多步 | Notion API 不支持单步；file_upload 必须分两步：声明 → 传字节 |
| multipart 库 | **手工构造 body** | `http.MultipartFile.headers` 是私有字段；`http_parser.MediaType` 是传递依赖没显式 export — 手工拼 boundary 最稳 |
| 中文属性名 | 直接用 "名称"（curl 验证后） | Notion API 完全支持 UTF-8；先用 curl 验证再写 Dart |
| 标题模板 | `mention.date` | 与现有 me 数据库 page 风格一致（date mention + 空格） |
| 测试图 | 517 字节 100x100 PNG（Python 手工生成） | 避免依赖大资源；fixture 放 `test/fixtures/test_image.png` |
| Token 来源 | `String.fromEnvironment` + 显式 requireTestToken() | CI 友好；本地手动 `NOTION_TOKEN=...` 注入；**绝不放硬编码默认 token 进 git** |

### good_eg — Notion File 端点（手工 multipart body）

```dart
// ✅ 手工构造 multipart body，绕开 http_parser.MediaType 依赖
Future<void> sendFileContent({
  required String uploadId,
  required String filename,
  required String contentType,
  required List<int> bytes,
}) async {
  final url = Uri.parse('${NotionConfig.baseUrl}/v1/file_uploads/$uploadId/send');
  final boundary = '----notionUpload${DateTime.now().microsecondsSinceEpoch}';
  final filenameEscaped = filename.replaceAll('"', '\\"');

  final bodyBytes = <int>[];
  bodyBytes.addAll(utf8.encode('--$boundary\r\n'));
  bodyBytes.addAll(utf8.encode(
    'Content-Disposition: form-data; name="file"; filename="$filenameEscaped"\r\n'));
  bodyBytes.addAll(utf8.encode('Content-Type: $contentType\r\n\r\n'));
  bodyBytes.addAll(bytes);
  bodyBytes.addAll(utf8.encode('\r\n--$boundary--\r\n'));

  final resp = await _client.post(url, headers: {
    'Authorization': 'Bearer $token',
    'Notion-Version': NotionConfig.version,
    'Content-Type': 'multipart/form-data; boundary=$boundary',
  }, body: bodyBytes);
  _checkError(resp);
}
```

### good_eg — Notion Page 端点（mention.date 标题模板）

```dart
// ✅ 标题用 mention.date，匹配 me 数据库现有 page 风格
Future<Map<String, dynamic>> createPageWithTimestamp({
  required String databaseId,
  String? titlePropertyName,  // 默认 "名称"
}) async {
  final propertyName = titlePropertyName ?? '名称';
  // ⚠️ 与当前实现对齐（lib/api/notion/page_endpoint.dart）：
  // 北京时区页面标题必须追加 '+08:00' 偏移（无时区会被 Notion 按 UTC 渲染）。
  final nowIso = '${DateTime.now().toIso8601String()}+08:00';
  final body = jsonEncode({
    'parent': {'database_id': databaseId},
    'properties': {
      propertyName: {
        'title': [
          {'type': 'mention', 'mention': {'type': 'date', 'date': {'start': nowIso}}},
          {'type': 'text', 'text': {'content': ' '}},
        ],
      },
    },
  });
  final resp = await _client.post(
    Uri.parse('${NotionConfig.baseUrl}/v1/pages'),
    headers: _headers,
    body: body,
  );
  _checkError(resp);
  return jsonDecode(resp.body);
}
```

### 测试 helpers（防 token 入库的关键）

```dart
// ✅ test/api/notion/notion_test_helpers.dart
const String testToken = String.fromEnvironment('NOTION_TOKEN', defaultValue: '');
// 默认空 — 必须显式传环境变量；绝不放硬编码默认 token

String requireTestToken() {
  if (testToken.isEmpty) {
    throw StateError('testToken 为空。请用环境变量传入：\n'
      '  NOTION_TOKEN=ntn_xxx flutter test test/api/notion/');
  }
  return testToken;
}
```

---

## ⚠️ 错误案例 — Notion 集成踩过的坑（强警告）

| 错误操作 | 实际后果 | 正确做法 |
|---------|---------|---------|
| **改 `.gitignore` 把 `test/api/` 加白名单让测试入库** | GitHub secret scanning 拦截 push，token 差点泄漏 | `.gitignore` 已将 `test/core` / `test/lab` / `test/api` / `test/app_lifecycle` 列入白名单放行（测试已入库）；token 测试改用空字符串默认 + 本地跑（不入 CI 的 secret scanning）。**绝不轻易缩白名单或提交带真 token 的测试** |
| **用 `http.MultipartFile.headers` 覆盖 content-type** | `flutter analyze` 报 `undefined_getter`（私有字段） | 用 `http.MultipartRequest` 走标准 API，或**手工构造 multipart body**（最终选这条路） |
| **测试期望 `contentLength=99999` 时 Notion 拒绝** | Notion 实际接受（content_length 是 hint 非 hard limit），测试失败 | 改测试**无效 token 抛 401** — 更可靠 |
| **直接写 Dart 不知道 Notion API 中文 property 是否支持** | 浪费时间调试 | **先用 curl 验证一次**：bash curl 把中文 property name 和 response 都过一遍再写 Dart |
| **试图让 demo 通过 Provider 直接读 SharedPreferences** | Provider 是同步的，SharedPreferences 是异步的 | demo 层 initState() 里 await SharedPreferences 然后 `ref.read(provider.notifier).state = ...` |

### Git 安全守则

1. **测试文件里的 token 默认值必须是空字符串**：
   ```dart
   const String testToken = String.fromEnvironment('NOTION_TOKEN', defaultValue: '');
   ```
2. **不要改 `.gitignore`** 除非用户明确说 — 项目已有 `test/*` 排除 + `test/core/localnet/` 例外，**不要扩展例外**
3. **`.claude/skills/`、`memory/` 是项目级资产**，commit 时确认不包含密钥
4. **commit 前检查**：
   ```bash
   git diff --staged | grep -E "ntn_|secret_|token.*=.*[a-zA-Z0-9]{20,}"
   ```

---

## 新增第三方后端检查清单

按 Notion 模式（github + notion）扩展时，按此清单：

- [ ] `lib/api/<backend>/` 子目录 — 自持 http.Client
- [ ] `notion_config.dart`（或同形 config）— baseUrl、version、常量限制
- [ ] `notion_exception.dart` — 解析 4xx/5xx 的 `code` + `message` 字段
- [ ] 每个端点一个文件，控制在 200 行内
- [ ] Provider 在 `api_providers.dart` 用 StateProvider 暴露 token + endpoint
- [ ] **测试文件放 `test/api/<backend>/`，已入库**（`.gitignore` 白名单放行 test/core/lab/api/app_lifecycle；token 测试用空字符串默认 + 本地跑避免 secret scanning）
- [ ] `flutter analyze` 无 error
- [ ] demo 文件 ≤ 400 行，单文件优先（参考 `crash_log_demo.dart`）
- [ ] commit 前 grep 检查无密钥泄漏
