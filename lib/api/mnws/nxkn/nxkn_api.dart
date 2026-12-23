import 'dart:convert';
import 'dart:typed_data';

import 'package:nx_kn_client/nx_kn_client.dart' as gen;

import '../mnws_app_client.dart';
import '../mnws_endpoint.dart';
import '../mnws_models.dart';

/// nx-kn 的一条可选仓库（store 配置 / 知识库登记库 / 环境变量）。
class NxKnVault {
  const NxKnVault({
    required this.path,
    required this.name,
    required this.source,
    required this.isObsidian,
    required this.current,
  });

  final String path;
  final String name;
  final String source;
  final bool isObsidian;
  final bool current;
}

/// 目录树里的一项：目录 / 笔记 / 附件 / 其他。
class NxKnEntry {
  const NxKnEntry({
    required this.name,
    required this.path,
    required this.kind,
    required this.ext,
    this.size,
    this.mtime,
    this.childCount,
  });

  final String name;
  final String path;
  final String kind;
  final String ext;
  final int? size;
  final String? mtime;
  final int? childCount;

  bool get isDir => kind == 'dir';
  bool get isNote => kind == 'note';
  bool get isAttachment => kind == 'attachment';
}

/// 一篇笔记的全文与乐观锁基准。
class NxKnNote {
  const NxKnNote({
    required this.file,
    required this.path,
    required this.content,
    required this.sha256,
    required this.total,
    required this.bytes,
  });

  final String file;
  final String path;
  final String content;
  final String sha256;
  final int total;
  final int bytes;
}

/// 写入结果。
class NxKnWrite {
  const NxKnWrite({
    required this.file,
    required this.path,
    required this.created,
    required this.sha256,
    required this.bytes,
    required this.total,
  });

  final String file;
  final String path;
  final bool created;
  final String sha256;
  final int bytes;
  final int total;
}

/// RPress 修复的一个落点。
class NxKnRepairTarget {
  const NxKnRepairTarget({
    required this.link,
    required this.source,
    required this.target,
    required this.created,
    this.reason,
  });

  final String link;
  final String source;
  final String target;
  final bool created;
  final String? reason;
}

/// RPress 修复结果。
class NxKnRepair {
  const NxKnRepair({
    required this.dryRun,
    required this.unresolved,
    required this.count,
    required this.created,
    required this.targets,
    required this.skipped,
    required this.note,
  });

  final bool dryRun;
  final int unresolved;
  final int count;
  final int created;
  final List<NxKnRepairTarget> targets;
  final List<NxKnRepairTarget> skipped;
  final String note;
}

/// AI 子进程执行结果。
class NxKnAi {
  const NxKnAi({
    required this.ok,
    required this.command,
    required this.exitCode,
    required this.elapsedMs,
    required this.stdout,
    required this.stderr,
    this.error,
  });

  final bool ok;
  final String command;
  final int exitCode;
  final int elapsedMs;
  final String stdout;
  final String stderr;
  final String? error;
}

/// fr 对 **nx-kn** 的接入点：只负责「一次请求怎么发出去」。
///
/// 与 nx-kv 的同名适配层同构：**契约、模型、方法全在 `package:nx_kn_client`**
/// （服务端 `contract/dart` 由 `pnpm gen:dart` 生成的零依赖客户端，vendored 在
/// `packages/nx_kn_client/`）里；fr 只提供三样属于宿主的东西——应用标识
/// （`nx-kn`）、设备凭据（[MnWsEndpoint] 的 grant）、桥的基址。
///
/// 桥上的 nx-kn 返回 `{ok, data}` 信封；[sendRaw] **原样交出去**，拆信封与
/// 类型转换由生成客户端（[gen.NxKnClientApi]）完成。下面的强类型方法只是
/// 把生成模型换成 fr 页面用的轻量值对象（不把生成物里的奇怪类名
/// `ObsidianTreeEntrie` 漏给 UI）。
class NxKnApi extends MnWsAppClient {
  NxKnApi({super.pc}) : super(app: 'nx-kn');

  /// 生成客户端 ← 注入的传输：method/path/query/body → `{ok,data}` 信封。
  gen.NxKnClientApi _client(MnWsEndpoint endpoint) =>
      gen.NxKnClientApi((method, path, query, body) {
        return sendRaw(endpoint, method, path, query, body);
      });

  /// 发一次请求，返回**完整信封**的 JSON（生成客户端要的形状）。
  ///
  /// 业务失败（`ok != true`）在这里就翻成 [MnWsException.rejected]，
  /// 生成客户端的 `NxKnApiException` 只留给「不是 JSON」这类传输异常。
  Future<Object?> sendRaw(
    MnWsEndpoint endpoint,
    String method,
    String path,
    Map<String, String> query,
    Object? body,
  ) async {
    final full = query.isEmpty
        ? path
        : '$path?${Uri(queryParameters: query).query}';
    final res = await call(
      endpoint,
      method: method,
      path: full,
      headers: body == null
          ? const {}
          : const {'Content-Type': 'application/json'},
      body: body == null ? null : jsonEncode(body),
    );
    final json = res.json;
    if (json == null) {
      throw MnWsException(
        MnWsErrorKind.malformed,
        'nx-kn $method $path 返回的不是 JSON（HTTP ${res.status}）',
        status: res.status,
      );
    }
    if (json is Map && json['ok'] == false) {
      throw MnWsException(
        MnWsErrorKind.rejected,
        '${json['error'] ?? 'HTTP ${res.status}'}',
        status: res.status,
      );
    }
    return json;
  }

  /// 取**附件本体**（`GET /api/obsidian/asset` 回的是 png/jpeg/pdf 原件）。
  ///
  /// 不能走 [sendRaw]：那条路要求回 JSON，按 JSON 解会把整个包丢掉。
  /// 契约生成器把 `httpFile` 路由排除在 Dart 客户端外，所以这条只在 fr 侧补。
  Future<Uint8List> assetBytes(
    MnWsEndpoint endpoint, {
    required String file,
    String? vault,
  }) async {
    final query = <String, String>{
      'file': file,
      if (vault != null && vault.isNotEmpty) 'vault': vault,
    };
    final qs = Uri(queryParameters: query).query;
    final res = await callBytes(endpoint, path: '/api/obsidian/asset?$qs');
    if (!res.ok) {
      throw MnWsException(
        res.status == 404 ? MnWsErrorKind.rejected : MnWsErrorKind.malformed,
        '附件取不回来（HTTP ${res.status}）',
        status: res.status,
      );
    }
    return res.bytes;
  }

  /// 可选的 vault 列表（含当前生效的那一个）。
  Future<List<NxKnVault>> vaults(MnWsEndpoint endpoint) async {
    final out = await _client(endpoint).obsidianVaults();
    return out.vaults
        .map(
          (v) => NxKnVault(
            path: v.path,
            name: v.name,
            source: v.source,
            isObsidian: v.isObsidian,
            current: v.current,
          ),
        )
        .toList();
  }

  /// 列目录。
  Future<List<NxKnEntry>> tree(
    MnWsEndpoint endpoint, {
    String? dir,
    String? vault,
  }) async {
    final out = await _client(endpoint).obsidianTree(dir: dir, vault: vault);
    return out.entries
        .map(
          (e) => NxKnEntry(
            name: e.name,
            path: e.path,
            kind: e.kind,
            ext: e.ext,
            size: e.size?.toInt(),
            mtime: e.mtime,
            childCount: e.childCount?.toInt(),
          ),
        )
        .toList();
  }

  /// 读一篇笔记的全文。
  Future<NxKnNote> note(
    MnWsEndpoint endpoint, {
    required String file,
    String? vault,
  }) async {
    final out = await _client(endpoint).obsidianNote(file: file, vault: vault);
    return NxKnNote(
      file: out.file,
      path: out.path,
      content: out.content,
      sha256: out.sha256,
      total: out.total.toInt(),
      bytes: out.bytes.toInt(),
    );
  }

  /// 写入 / 新建一篇笔记（带 `expectedSha256` 时做乐观锁校验）。
  Future<NxKnWrite> write(
    MnWsEndpoint endpoint, {
    required String file,
    required String content,
    String? expectedSha256,
    String? vault,
  }) async {
    final out = await _client(endpoint).obsidianWrite(
      file: file,
      content: content,
      expectedSha256: expectedSha256,
      vault: vault,
    );
    return NxKnWrite(
      file: out.file,
      path: out.path,
      created: out.created,
      sha256: out.sha256,
      bytes: out.bytes.toInt(),
      total: out.total.toInt(),
    );
  }

  /// 新建目录。
  Future<void> mkdir(
    MnWsEndpoint endpoint, {
    required String dir,
    String? vault,
  }) async {
    await _client(endpoint).obsidianMkdir(dir: dir, vault: vault);
  }

  /// 移动 / 改名。
  Future<void> move(
    MnWsEndpoint endpoint, {
    required String from,
    required String to,
    bool overwrite = false,
    String? vault,
  }) async {
    await _client(endpoint).obsidianMove(
      from: from,
      to: to,
      overwrite: overwrite ? true : null,
      vault: vault,
    );
  }

  /// 删除（默认进 .trash）。
  Future<void> delete(
    MnWsEndpoint endpoint, {
    required String path,
    bool purge = false,
    String? vault,
  }) async {
    await _client(
      endpoint,
    ).obsidianDelete(path: path, purge: purge, vault: vault);
  }

  /// RPress 文件夹语法修复（出处 A.md 的 [[bbb]] → A/ 目录 + A/bbb.md）。
  Future<NxKnRepair> repair(
    MnWsEndpoint endpoint, {
    String? link,
    String? source,
    bool dryRun = false,
    String? vault,
  }) async {
    final out = await _client(endpoint).obsidianRepair(
      link: link,
      source: source,
      dryRun: dryRun ? true : null,
      vault: vault,
    );
    return NxKnRepair(
      dryRun: out.dryRun,
      unresolved: out.unresolved.toInt(),
      count: out.count.toInt(),
      created: out.created.toInt(),
      targets: out.targets
          .map(
            (t) => NxKnRepairTarget(
              link: t.link,
              source: t.source,
              target: t.target,
              created: t.created,
              reason: t.reason,
            ),
          )
          .toList(),
      skipped: out.skipped
          .map(
            (t) => NxKnRepairTarget(
              link: t.link,
              source: t.source,
              target: t.target,
              created: t.created,
              reason: t.reason,
            ),
          )
          .toList(),
      note: out.note,
    );
  }

  /// 按 settings.aiCommand 起 AI 子进程执行修复。
  Future<NxKnAi> ai(
    MnWsEndpoint endpoint, {
    String? prompt,
    String? file,
    String? link,
    int? timeoutSeconds,
    String? vault,
  }) async {
    final out = await _client(endpoint).obsidianAi(
      prompt: prompt,
      file: file,
      link: link,
      timeout: timeoutSeconds,
      vault: vault,
    );
    return NxKnAi(
      ok: out.ok,
      command: out.command,
      exitCode: out.exitCode.toInt(),
      elapsedMs: out.elapsedMs.toInt(),
      stdout: out.stdout,
      stderr: out.stderr,
      error: out.error,
    );
  }

  /// 读一道 AI 命令模板（存在 nx-kn 的 settings 里）。
  Future<String> aiCommand(MnWsEndpoint endpoint) async {
    final out = await _client(endpoint).settingsGet();
    return '${out.settings['aiCommand'] ?? ''}';
  }

  Future<void> setAiCommand(MnWsEndpoint endpoint, String cmd) async {
    await _client(endpoint).settingsSet(aiCommand: cmd);
  }
}
