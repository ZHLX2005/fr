import 'dart:async';

import 'package:flutter_background_service/flutter_background_service.dart';

/// 后台前台服务的共享保活状态。
///
/// flutter_background_service 全进程只有一个服务/一个后台 isolate，APK 下载
/// 与语音聊天共用它。这个 hub 负责：
///  - 启动看门狗：服务被系统拉起后 60s 内没收到任何指令就自行退场
///  - 任务计数：下载与语音聊天任一活跃时保活；都结束且下载未暂停时退场
///  - 统一更新前台通知
class BackgroundServiceHub {
  final AndroidServiceInstance service;

  bool apkActive = false;
  bool voiceActive = false;
  bool apkPaused = false;

  Timer? _startupWatchdog;
  Timer? _stopTimer;
  bool _stopping = false;

  BackgroundServiceHub(this.service) {
    _startupWatchdog = Timer(const Duration(seconds: 60), () {
      if (!apkActive && !voiceActive && !apkPaused) {
        _stopSelf();
      }
    });
  }

  /// 收到任何有效指令时调用：撤掉启动看门狗与待执行的退场定时器。
  void touch() {
    _startupWatchdog?.cancel();
    _startupWatchdog = null;
    _stopTimer?.cancel();
    _stopTimer = null;
  }

  bool get _idle => !apkActive && !voiceActive && !apkPaused;

  Future<void> setNotification(String title, String content) async {
    try {
      await service.setForegroundNotificationInfo(title: title, content: content);
    } catch (_) {
      // 通知更新失败（如 Android 13 未授权通知）不影响后台任务
    }
  }

  /// 任务结束时调用：若已无任何活跃任务则稍后自行退场（留 2s 让最后一次
  /// invoke 事件先送达主 isolate；重复 stopSelf 是幂等的）。
  void requestStopIfIdle({Duration delay = const Duration(seconds: 2)}) {
    if (!_idle) return;
    _stopTimer?.cancel();
    _stopTimer = Timer(delay, () {
      if (_idle) _stopSelf();
    });
  }

  /// 立即退场（用户显式停止 / 暂停超时）。
  void stopNow() {
    _startupWatchdog?.cancel();
    _startupWatchdog = null;
    _stopTimer?.cancel();
    _stopTimer = null;
    _stopSelf();
  }

  void _stopSelf() {
    if (_stopping) return;
    _stopping = true;
    try {
      service.stopSelf();
    } catch (_) {
      // 服务可能已被主 isolate 停掉
    }
  }
}
