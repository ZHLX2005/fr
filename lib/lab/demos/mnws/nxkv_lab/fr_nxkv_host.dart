import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nx_kv_lab/nx_kv_lab.dart';

import '../../../../api/mnws/mnws_endpoint.dart';
import '../../../../api/mnws/nxkv/nxkv_api.dart';

/// fr 对 nx-kv 面板包的**全部接入面**。
///
/// 包要的两件必填（怎么发请求、怎么称呼这台服务）加上两件可选（选图、取附件字节）
/// 都在这里，其余东西 —— 队列树、组页、任务正文（含正文里的图与段落评价）、
/// 新建/完成/反馈/编辑、队列总览、契约对账、窄屏抽屉与返回键 —— 全在包内，
/// 随包升级，fr 不再跟。
///
/// 注意是 `extends` 不是 `implements`：`NxKvHost` 是 base 类，可选钩子的默认
/// 实现只有继承才拿得到（`implements` 会把它们全变成必须重写的抽象成员）。
base class FrNxKvHost extends NxKvHost {
  FrNxKvHost({
    required this.api,
    required this.endpoint,
    required this.label,
  });

  final NxKvApi api;
  final MnWsEndpoint endpoint;

  /// 界面上怎么称呼这台服务（面板抬头与窄屏返回位都会显示）。
  @override
  final String label;

  /// 一次请求 = 一次 mnws 桥调用：应用前缀、设备令牌、基址都由 [NxKvApi] 负责。
  ///
  /// 返回值必须是**完整信封**（`{ok,data}` / `{ok,error}`），不是 data ——
  /// 生成客户端自己拆信封、抛异常、做类型转换。
  @override
  NxKvTransport get transport =>
      (method, path, query, body) => api.sendRaw(endpoint, method, path, query, body);

  /// 附件本体：只按 id 取字节，画不画、怎么画由包决定。
  ///
  /// 正文里的 `![名](fileId)`、附件缩略图、全屏看图都走这条。失败**照实抛**：
  /// 包会把异常翻成「取不回来：xxx」贴在那一块的位置，不连累正文其余部分
  /// （返回 null 只会得到一句笼统的「宿主没有提供字节」）。
  @override
  Future<Uint8List?> readAttachment(String id) => api.attachmentBytes(endpoint, id);

  /// 选图：只给字节，**不上传** —— 落盘、命名、拼 embed 语法都由包走
  /// `file.upload` 完成（服务端返回现成片段），所以这里不必知道附件仓在哪。
  ///
  /// 压缩参数：`imageQuality: 85` + 最长边 1920 —— 手机截图/照片原图动辄 3~8MB，
  /// 经桥 base64 传输再落盘又慢又占 PC 附件仓；验收截图 85 分辨率完全够读。
  @override
  Future<NxKvPickedImage?> pickImage(BuildContext context) async {
    final cs = Theme.of(context).colorScheme;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.photo_library_outlined, size: 20, color: cs.onSurfaceVariant),
              title: const Text('从相册选', style: TextStyle(fontSize: 13)),
              onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
            ),
            ListTile(
              leading: Icon(Icons.photo_camera_outlined, size: 20, color: cs.onSurfaceVariant),
              title: const Text('拍一张', style: TextStyle(fontSize: 13)),
              onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (source == null) return null;

    final x = await ImagePicker().pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: 1920,
    );
    if (x == null) return null;
    final bytes = await x.readAsBytes();
    if (bytes.isEmpty) return null;
    final dot = x.name.lastIndexOf('.');
    final mime = x.mimeType ??
        (dot >= 0 && x.name.substring(dot + 1).toLowerCase() == 'png'
            ? 'image/png'
            : 'image/jpeg');
    return NxKvPickedImage(bytes: bytes, name: x.name, contentType: mime);
  }
}
