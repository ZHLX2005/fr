import 'package:nx_kv_lab/nx_kv_lab.dart';

import '../../../../api/mnws/mnws_endpoint.dart';
import '../../../../api/mnws/nxkv/nxkv_api.dart';

/// fr 对 nx-kv 面板包的**全部接入面**。
///
/// 这就是「fr 只注册」的实物：包要的两件必填（怎么发请求、怎么称呼这台服务）
/// 都在这个文件里，其余的东西 —— 队列树、任务正文、新建/完成/反馈/编辑、
/// 契约对账、窄屏抽屉与返回键 —— 全在包内，随包升级。
///
/// 目前**刻意只实现必填项**。这一步的目的是先量接缝：跑起来之后缺什么
/// （颜色令牌、toast 呈现、图片选择、附件打开、markdown 编辑器）会直接暴露，
/// 再决定哪些该由宿主钩子接管、哪些该沉到包里。可选钩子在 [NxKvHost] 上都有
/// 默认实现，不写也能跑：
///
///   - `tokens`           间距/圆角，默认 4pt 栅格
///   - `pickImageMarkdown` 选图上传（包内目前没有调用点，见 gap 清单）
///   - `editMarkdown`     接管编辑器，默认用包内置对话框
///   - `buildMarkdown`    接管渲染，默认用包内置轻量渲染器
///   - `openAttachment`   打开/下载附件
/// 注意是 `extends` 不是 `implements`：`NxKvHost` 是 base 类，五个可选钩子的
/// 默认实现只有继承才拿得到（`implements` 会把它们全变成必须重写的抽象成员）。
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
}
