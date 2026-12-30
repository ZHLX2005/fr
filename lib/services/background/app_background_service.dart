/// App 共享的后台前台服务（flutter_background_service）装配。
///
/// flutter_background_service 全进程只能 configure 一个 onStart 入口，
/// APK 下载与语音聊天共用这一个后台 isolate：入口函数创建
/// [BackgroundServiceHub] 后分别挂上两组指令监听。
library;

import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_background_service/flutter_background_service.dart';

import 'apk_download_handler.dart';
import 'background_hub.dart';
import 'voice_background_runner.dart';

bool _configured = false;

/// 配置后台服务入口（幂等）。必须在任何 `startService()` 之前调用；
/// 主 isolate 启动时由 ApkDownloadService.initialize / 语音后台桥共同触发。
Future<void> configureAppBackgroundService() async {
  if (_configured) return;
  _configured = true;
  final service = FlutterBackgroundService();
  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: appBackgroundServiceHandler,
      autoStart: false,
      autoStartOnBoot: false,
      isForegroundMode: true,
      initialNotificationTitle: '小豆子后台服务',
      initialNotificationContent: '准备中…',
      foregroundServiceNotificationId: 888,
      // dataSync：APK 下载保活；mediaPlayback：语音聊天后台播报
      foregroundServiceTypes: [
        AndroidForegroundType.dataSync,
        AndroidForegroundType.mediaPlayback,
      ],
    ),
    iosConfiguration: IosConfiguration(
      autoStart: false,
      onForeground: (_) {},
      onBackground: onIosBackground,
    ),
  );
}

@pragma('vm:entry-point')
bool onIosBackground(ServiceInstance service) {
  return true;
}

/// 后台 isolate 入口函数（必须为顶级函数）。
@pragma('vm:entry-point')
void appBackgroundServiceHandler(ServiceInstance service) {
  if (service is! AndroidServiceInstance) return;

  // 后台引擎要使用 just_audio / path_provider 等插件，需显式注册
  if (!kIsWeb) {
    try {
      DartPluginRegistrant.ensureInitialized();
    } catch (_) {
      // 已经注册过会抛异常，忽略
    }
  }

  final hub = BackgroundServiceHub(service);
  attachApkDownloadCommands(service, hub);
  attachVoiceChatCommands(service, hub);
}
