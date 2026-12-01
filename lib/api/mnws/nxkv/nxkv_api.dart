import 'dart:convert';
import 'dart:typed_data';

import '../mnws_app_client.dart';
import '../mnws_endpoint.dart';
import '../mnws_models.dart';

/// fr 对 nx-kv 的**接入点**：只负责「一次请求怎么发出去」。
///
/// 契约接口、模型、面板的 UI 与状态全在 `package:nx_kv_lab` 里 —— 这一层不重复
/// 任何一个 action，也不解析任何业务载荷。真正属于 fr 的只有三样：
/// 应用标识（`nx-kv`）、设备令牌（`MnWsEndpoint` 的 grant）、以及桥的基址。
/// 包刻意不知道这些，所以这段必须留在宿主侧，且只有三十来行。
///
/// ## 为什么交出去的是「完整信封」
///
/// 生成客户端要的是 `{ok,data}` / `{ok,error}` 的原始 JSON：拆信封、抛
/// `NxKvApiException`、按模型做类型转换都是它的事。这里提前拆成 `data`
/// 会把「服务端报错」和「本来就没有值」压成同一个 null。
class NxKvApi extends MnWsAppClient {
  NxKvApi({super.pc}) : super(app: 'nx-kv');

  /// 发一次请求，返回**完整信封**的 JSON。
  ///
  /// 与 `nx_kv_lab` 的 `NxKvTransport` 同形：包往这里塞方法/路径/查询/正文，
  /// fr 负责把它们变成一次 mnws 桥调用。
  Future<Object?> sendRaw(
    MnWsEndpoint endpoint,
    String method,
    String path,
    Map<String, String> query,
    Object? body,
  ) async {
    final full = query.isEmpty ? path : '$path?${Uri(queryParameters: query).query}';
    final res = await call(
      endpoint,
      method: method,
      path: full,
      headers: body == null ? const {} : const {'Content-Type': 'application/json'},
      body: body == null ? null : jsonEncode(body),
    );
    final json = res.json;
    if (json == null) {
      throw MnWsException(
        MnWsErrorKind.malformed,
        'nx-kv $method $path 返回的不是 JSON（HTTP ${res.status}）',
        status: res.status,
      );
    }
    return json;
  }

  /// 取**附件本体**的字节（正文里的 `![名](fileId)`、附件缩略图、全屏看图）。
  ///
  /// 为什么不能走 [sendRaw]：那条路要求回 JSON，而 `GET /api/file/content/:id`
  /// 回的是 png/jpeg/zip 原件 —— 按 JSON 解会把整个包丢掉。图片的 id 是附件仓的
  /// **不透明键**，不是 http 地址也不是本机路径，所以 `Image.network` 也取不到。
  Future<Uint8List> attachmentBytes(MnWsEndpoint endpoint, String fileId) async {
    final id = fileId.trim();
    if (id.isEmpty) {
      throw const MnWsException(MnWsErrorKind.malformed, '附件没有 id，取不到本体');
    }
    final res = await callBytes(endpoint, path: '/api/file/content/$id');
    if (!res.ok) {
      final detail = res.errorText.trim();
      throw MnWsException(
        res.status == 404 ? MnWsErrorKind.rejected : MnWsErrorKind.malformed,
        '附件取不回来（HTTP ${res.status}）${detail.isEmpty ? '' : '：$detail'}',
        status: res.status,
      );
    }
    return res.bytes;
  }
}
