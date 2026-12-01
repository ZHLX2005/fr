import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nx_kv_lab/nx_kv_lab.dart';

import '../../../../api/mnws/mnws_providers.dart';
import '../../../../api/mnws/nxkv/nxkv_api.dart';
import '../../../lab_container.dart';
import 'fr_nxkv_host.dart';

/// 「UI 全在包里」的验证页。
///
/// 整页由 `nx_kv_lab` 的 [NxKvLabPage] 渲染，本文件只做一件事：把 fr 的 mnws 桥
/// 包成 [FrNxKvHost]。和 `nxkv/nxkv_page.dart`（fr 自写的 3816 行面板）并排放着，
/// 用来逐条比对两边的能力与手感。
class NxKvLabDemo extends DemoPage {
  NxKvLabDemo();

  @override
  String get title => 'nx-kv 面板（包提供）';

  @override
  String get description => '整页 UI 来自 nx_kv_lab，fr 只注入 transport 与称呼';

  @override
  String get slug => 'nxkv-lab';

  @override
  IconData get navIcon => Icons.inbox_rounded;

  @override
  Widget buildPage(BuildContext context) => const _FrNxKvLabPage();
}

class _FrNxKvLabPage extends ConsumerWidget {
  const _FrNxKvLabPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final endpoint = ref.watch(mnWsEndpointProvider);
    return NxKvLabPage(
      host: FrNxKvHost(
        api: NxKvApi(),
        endpoint: endpoint,
        label: 'fr · 本机 nx-kv',
      ),
    );
  }
}

void registerNxKvLabDemo() => demoRegistry.register(NxKvLabDemo());
