import 'dart:async';

import 'package:flutter/material.dart';

import '../lab_container.dart';
import 'appgate/appgate_apps_tab.dart';
import 'appgate/appgate_capture_tab.dart';
import 'appgate/appgate_gateway_tab.dart';
import 'appgate/appgate_models.dart';
import 'appgate/appgate_service.dart';

/// APPGate —— Android 流量抓包 + 分应用联网控制 Demo。
///
/// 架构：Flutter UI（本目录） + Kotlin VpnService 核心
/// （android/.../native/appgate/）。使用 VpnService 建立 TUN 接口接管全网
/// 流量，实现抓包（原始 hex + 协议解析）与按应用 WiFi/移动联网开关。
/// 参考开源项目：PCAPdroid、NetGuard、Android-VpnService-Demo（见 fr 参考仓库）。
class AppGateDemo extends DemoPage {
  @override
  String get title => 'APPGate';

  @override
  String get slug => 'appgate';

  @override
  String get description => 'VpnService 抓包 + 分应用联网控制';

  @override
  IconData? get navIcon => Icons.shield_outlined;

  @override
  Widget buildPage(BuildContext context) => const _AppGatePage();
}

class _AppGatePage extends StatefulWidget {
  const _AppGatePage();

  @override
  State<_AppGatePage> createState() => _AppGatePageState();
}

class _AppGatePageState extends State<_AppGatePage>
    with SingleTickerProviderStateMixin {
  final _svc = AppGateService.instance;
  late TabController _tabs;
  VpnStatus _status = VpnStatus.idle;
  Map<dynamic, dynamic> _stats = {};
  bool _recordRaw = true;
  StreamSubscription<VpnStatus>? _stateSub;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _stateSub = _svc.states.listen((s) {
      if (mounted) setState(() => _status = s);
    });
    _refreshStats();
  }

  Future<void> _refreshStats() async {
    final s = await _svc.state();
    if (mounted) setState(() => _stats = s);
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: TabBar(
        controller: _tabs,
        tabs: const [
          Tab(text: '网关', icon: Icon(Icons.power_settings_new, size: 18)),
          Tab(text: '抓包', icon: Icon(Icons.data_object, size: 18)),
          Tab(text: '应用', icon: Icon(Icons.apps_outlined, size: 18)),
        ],
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          AppGateGatewayTab(
            status: _status,
            stats: _stats,
            onRefreshStats: _refreshStats,
          ),
          AppGateCaptureTab(
            captureStream: _svc.captures,
            recordRaw: _recordRaw,
            onRecordRawChanged: (v) async {
              await _svc.setRecordRaw(v);
              setState(() => _recordRaw = v);
            },
          ),
          const AppGateAppsTab(),
        ],
      ),
    );
  }
}

void registerAppGateDemo() {
  demoRegistry.register(AppGateDemo());
}
