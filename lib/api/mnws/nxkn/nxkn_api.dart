import 'dart:convert';
import 'dart:typed_data';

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
/// 与 nx-kv 的同名适配层同构：契约、模型、方法全在 `package:nx_kn_client`
/// （服务端 `contract/dart` 生成的零依赖客户端）里；fr 只提供三样属于宿主的东西——
/// 应用标识（`nx-kn`）、设备凭据（[MnWsEndpoint] 的 grant）、桥的基址。
///
/// 桥上的 nx-kn 返回 `{ok, data}` 信封；[sendRaw] **原样交出去**，拆信封与类型
/// 转换由生成客户端完成（`NxKnTransport` 与它同形，接入只需一行）。
/// 下面的强类型方法则是给容器页用的：两条路打的是同一批接口。
class NxKnApi extends MnWsAppClient {
  NxKnApi({super.pc}) : super(app: 'nx-kn');

  /// 发一次请求，返回**完整信封**的 JSON（生成客户端要的形状）。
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
    return json;
  }

  /// 取**附件本体**（`GET /api/obsidian/asset` 回的是 png/jpeg/pdf 原件）。
  ///
  /// 不能走 [sendRaw]：那条路要求回 JSON，按 JSON 解会把整个包丢掉。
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

  Future<Map<String, dynamic>> _data(
    MnWsEndpoint endpoint,
    String method,
    String path, {
    Map<String, String> query = const {},
    Object? body,
  }) async {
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
    if (json is! Map) {
      throw MnWsException(
        MnWsErrorKind.malformed,
        'nx-kn $method $path 返回的不是 JSON（HTTP ${res.status}）',
        status: res.status,
      );
    }
    if (json['ok'] != true) {
      throw MnWsException(
        MnWsErrorKind.rejected,
        '${json['error'] ?? 'HTTP ${res.status}'}',
        status: res.status,
      );
    }
    final data = json['data'];
    if (data is! Map) {
      throw MnWsException(
        MnWsErrorKind.malformed,
        'nx-kn $method $path 的 data 不是对象',
        status: res.status,
      );
    }
    return data.cast<String, dynamic>();
  }

  static int? _int(dynamic v) => v is num ? v.toInt() : null;

  static String? _str(dynamic v) => v == null ? null : '$v';

  /// 可选的 vault 列表（含当前生效的那一个）。
  Future<List<NxKnVault>> vaults(MnWsEndpoint endpoint) async {
    final d = await _data(endpoint, 'GET', '/api/obsidian/vaults');
    final list = (d['vaults'] as List? ?? const []);
    return list.map((e) {
      final m = (e as Map).cast<String, dynamic>();
      return NxKnVault(
        path: '${m['path']}',
        name: '${m['name']}',
        source: '${m['source']}',
        isObsidian: m['isObsidian'] == true,
        current: m['current'] == true,
      );
    }).toList();
  }

  /// 列目录。
  Future<List<NxKnEntry>> tree(
    MnWsEndpoint endpoint, {
    String? dir,
    String? vault,
  }) async {
    final d = await _data(
      endpoint,
      'GET',
      '/api/obsidian/tree',
      query: {
        if (dir != null && dir.isNotEmpty) 'dir': dir,
        if (vault != null && vault.isNotEmpty) 'vault': vault,
      },
    );
    final list = (d['entries'] as List? ?? const []);
    return list.map((e) {
      final m = (e as Map).cast<String, dynamic>();
      return NxKnEntry(
        name: '${m['name']}',
        path: '${m['path']}',
        kind: '${m['kind']}',
        ext: '${m['ext'] ?? ''}',
        size: _int(m['size']),
        mtime: _str(m['mtime']),
        childCount: _int(m['childCount']),
      );
    }).toList();
  }

  /// 读一篇笔记的全文。
  Future<NxKnNote> note(
    MnWsEndpoint endpoint, {
    required String file,
    String? vault,
  }) async {
    final d = await _data(
      endpoint,
      'GET',
      '/api/obsidian/note',
      query: {
        'file': file,
        if (vault != null && vault.isNotEmpty) 'vault': vault,
      },
    );
    return NxKnNote(
      file: '${d['file']}',
      path: '${d['path']}',
      content: '${d['content'] ?? ''}',
      sha256: '${d['sha256']}',
      total: _int(d['total']) ?? 0,
      bytes: _int(d['bytes']) ?? 0,
    );
  }

  /// 写入 / 新建一篇笔记。
  Future<NxKnWrite> write(
    MnWsEndpoint endpoint, {
    required String file,
    required String content,
    String? expectedSha256,
    String? vault,
  }) async {
    final d = await _data(
      endpoint,
      'POST',
      '/api/obsidian/note',
      body: {
        'file': file,
        'content': content,
        if (expectedSha256 != null && expectedSha256.isNotEmpty)
          'expectedSha256': expectedSha256,
        if (vault != null && vault.isNotEmpty) 'vault': vault,
      },
    );
    return NxKnWrite(
      file: '${d['file']}',
      path: '${d['path']}',
      created: d['created'] == true,
      sha256: '${d['sha256']}',
      bytes: _int(d['bytes']) ?? 0,
      total: _int(d['total']) ?? 0,
    );
  }

  /// 新建目录。
  Future<void> mkdir(
    MnWsEndpoint endpoint, {
    required String dir,
    String? vault,
  }) async {
    await _data(
      endpoint,
      'POST',
      '/api/obsidian/mkdir',
      body: {'dir': dir, if (vault != null && vault.isNotEmpty) 'vault': vault},
    );
  }

  /// 移动 / 改名。
  Future<void> move(
    MnWsEndpoint endpoint, {
    required String from,
    required String to,
    String? vault,
  }) async {
    await _data(
      endpoint,
      'POST',
      '/api/obsidian/move',
      body: {
        'from': from,
        'to': to,
        if (vault != null && vault.isNotEmpty) 'vault': vault,
      },
    );
  }

  /// 删除（默认进 .trash）。
  Future<void> delete(
    MnWsEndpoint endpoint, {
    required String path,
    bool purge = false,
    String? vault,
  }) async {
    await _data(
      endpoint,
      'POST',
      '/api/obsidian/delete',
      body: {
        'path': path,
        'purge': purge,
        if (vault != null && vault.isNotEmpty) 'vault': vault,
      },
    );
  }

  /// RPress 文件夹语法修复（出处 A.md 的 [[bbb]] → A/ 目录 + A/bbb.md）。
  Future<NxKnRepair> repair(
    MnWsEndpoint endpoint, {
    String? link,
    String? source,
    bool dryRun = false,
    String? vault,
  }) async {
    final d = await _data(
      endpoint,
      'POST',
      '/api/obsidian/repair',
      body: {
        if (link != null && link.isNotEmpty) 'link': link,
        if (source != null && source.isNotEmpty) 'source': source,
        if (dryRun) 'dry-run': true,
        if (vault != null && vault.isNotEmpty) 'vault': vault,
      },
    );
    List<NxKnRepairTarget> rows(dynamic v) => (v as List? ?? const []).map((e) {
      final m = (e as Map).cast<String, dynamic>();
      return NxKnRepairTarget(
        link: '${m['link']}',
        source: '${m['source']}',
        target: '${m['target']}',
        created: m['created'] == true,
        reason: _str(m['reason']),
      );
    }).toList();
    return NxKnRepair(
      dryRun: d['dryRun'] == true,
      unresolved: _int(d['unresolved']) ?? 0,
      count: _int(d['count']) ?? 0,
      created: _int(d['created']) ?? 0,
      targets: rows(d['targets']),
      skipped: rows(d['skipped']),
      note: '${d['note'] ?? ''}',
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
    final d = await _data(
      endpoint,
      'POST',
      '/api/obsidian/ai',
      body: {
        if (prompt != null && prompt.isNotEmpty) 'prompt': prompt,
        if (file != null && file.isNotEmpty) 'file': file,
        if (link != null && link.isNotEmpty) 'link': link,
        if (timeoutSeconds != null && timeoutSeconds > 0)
          'timeout': timeoutSeconds,
        if (vault != null && vault.isNotEmpty) 'vault': vault,
      },
    );
    return NxKnAi(
      ok: d['ok'] == true,
      command: '${d['command'] ?? ''}',
      exitCode: _int(d['exitCode']) ?? -1,
      elapsedMs: _int(d['elapsedMs']) ?? 0,
      stdout: '${d['stdout'] ?? ''}',
      stderr: '${d['stderr'] ?? ''}',
      error: _str(d['error']),
    );
  }

  /// 读一道 AI 命令模板（存在 nx-kn 的 settings 里）。
  Future<String> aiCommand(MnWsEndpoint endpoint) async {
    final d = await _data(endpoint, 'GET', '/api/settings');
    final settings =
        (d['settings'] as Map?)?.cast<String, dynamic>() ?? const {};
    return '${settings['aiCommand'] ?? ''}';
  }

  Future<void> setAiCommand(MnWsEndpoint endpoint, String cmd) async {
    await _data(endpoint, 'POST', '/api/settings', body: {'aiCommand': cmd});
  }
}
