import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nx_kv_lab/nx_kv_lab.dart';

import '../../../../api/mnws/mnws_models.dart';
import '../../../../api/mnws/mnws_providers.dart';
import '../../../../api/mnws/nxkv/nxkv_api.dart';
import 'fr_nxkv_host.dart';

/// nx-kv 的应用视图：**整页由 `nx_kv_lab` 渲染**。
///
/// 这是「fr 只注册」的最终形态 —— 本文件 30 行，其中一半是注释。界面、状态、
/// 契约对账全在包里，包升级时 fr 一行不用改。
///
/// 与旧版（`nxkv/nxkv_page.dart`，3816 行）的差别不是「换了个实现」，而是
/// fr 不再持有任何 nx-kv 的业务规则：组与项目的两种走向、轮次、模板、附件、
/// 图片上传全部在包内，宿主的责任被压到「发请求」与「选一张图」。
class NxKvPanelPage extends ConsumerStatefulWidget {
  const NxKvPanelPage({super.key, required this.target});

  final MnWsAppTarget target;

  @override
  ConsumerState<NxKvPanelPage> createState() => _NxKvPanelPageState();
}

class _NxKvPanelPageState extends ConsumerState<NxKvPanelPage> {
  /// 客户端只建一次：它只是「应用标识 + 目标 PC」两字段，但每帧重建等于每帧
  /// 换一个 host 对象 —— 面板按 host 建 controller，换了会白重开一次会话。
  late final NxKvApi _api = NxKvApi(pc: widget.target.pcApp.bridgeId);

  @override
  Widget build(BuildContext context) {
    final endpoint = ref.watch(mnWsEndpointProvider);
    return NxKvLabPage(
      host: FrNxKvHost(
        api: _api,
        endpoint: endpoint,
        label: '${widget.target.pcName} · nx-kv',
      ),
    );
  }
}
