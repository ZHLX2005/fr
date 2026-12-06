// lib/lab/demos/appgate/appgate_session.dart
//
// APPGate 的会话镜像：把「VPN 正在运行」这一 session 级状态挂进
// DemoSessionHost，让「会话托管监视」面板可见、可 drop 真销毁。
//
// 为什么是镜像而不是真身：APPGate 的状态真身在原生前台服务
// （AppGateVpnService + AppGateBus 进程级单例）——离开页面、甚至杀死
// Flutter 引擎，VPN 都在跑。host 条目只是让运行态可观测：
//
// - VPN running/starting → attach（attached 表示页面在场；pop 后 detached）
// - VPN 停止（任何一方）→ 摘除镜像
// - 面板 drop → onDispose = 停 VPN（真销毁入口）
//
// ownedByHost = false：host 不拥有原生服务的生死，空闲回收绝不替用户
// 停 VPN（离开页面 15 分钟 ≠ 断网的理由）；真销毁只走显式 drop。

import 'dart:async';

import '../../demo_session_host.dart';
import 'appgate_models.dart';
import 'appgate_service.dart';

/// APPGate demo 的稳定 slug（与 [AppGateDemo.slug] 对齐）。
const kAppGateDemoSlug = 'appgate';

/// APPGate 会话镜像 token。host 不感知其类型；真销毁 = 停 VPN。
class AppGateSession {
  AppGateSession._();

  static final _instance = AppGateSession._();
}

/// 状态流 → host 条目的同步桥。[bootstrapLab] 时启动一次（仅 Android）。
class AppGateSessionBridge {
  AppGateSessionBridge._();

  static StreamSubscription<VpnStatus>? _sub;

  static void start(AppGateService svc) {
    if (!svc.isSupported || _sub != null) return;
    // EventChannel 不补发当前值：先对齐一次现有状态，再持续跟随
    unawaited(() async {
      try {
        final s = await svc.state();
        await sync(wire: s['state']?.toString());
      } catch (_) {
        // 原生不可用（iOS / 桌面）：保持无条目即可
      }
    }());
    _sub = svc.states.listen(
      (s) => unawaited(sync(status: s)),
      onError: (_) {},
    );
  }

  /// 把一条原生状态同步进 host（幂等，任意来源可调）。
  static Future<void> sync({VpnStatus? status, String? wire}) async {
    VpnStatus? s = status;
    if (s == null && wire != null) {
      s = switch (wire.toUpperCase()) {
        'STARTING' => VpnStatus.starting,
        'RUNNING' => VpnStatus.running,
        'STOPPING' => VpnStatus.stopping,
        'ERROR' => VpnStatus.error,
        _ => VpnStatus.idle,
      };
    }
    if (s == null) return;

    final running = s == VpnStatus.running || s == VpnStatus.starting;
    final hosted = demoSessionHost.active[kAppGateDemoSlug];
    if (running && hosted == null) {
      demoSessionHost.attach<AppGateSession>(
        kAppGateDemoSlug,
        () => AppGateSession._instance,
        onDispose: () => AppGateService.instance.stop(),
        ownedByHost: false,
      );
    } else if (!running &&
        hosted != null &&
        hosted.state is AppGateSession) {
      // 真身已停（页面停的 / 系统杀的）：摘镜像。drop 会再触发一次 stop，
      // 原生侧幂等，无副作用。
      await demoSessionHost.drop(kAppGateDemoSlug);
    }
  }
}
