/// APK 下载后台 Foreground Service（主 isolate 控制器）
///
/// 使用 flutter_background_service 在独立 Dart isolate 中运行下载，
/// 通过 Android Foreground Service 保活进程，App 关闭后下载不被中断。
/// 后台 isolate 的指令处理见 `lib/services/background/apk_download_handler.dart`；
/// 后台入口与语音聊天共用 `lib/services/background/app_background_service.dart`。
///
/// 架构：
///   ┌─ 主 isolate ────────────────────────┐
///   │  ApkDownloadService (singleton)      │
///   │   - startService / stopService       │
///   │   - sendCommand (→ bg)              │
///   │   - dataStream (来自 bg)            │
///   └──────┬───────────────────────────────┘
///          │ invoke / on
///   ┌──────▼───────────────────────────────┐
///   │ 背景 isolate（共享服务入口）          │
///   │  appBackgroundServiceHandler         │
///   │   - attachApkDownloadCommands        │
///   │   - attachVoiceChatCommands          │
///   └──────────────────────────────────────┘
library;

import 'dart:async';

import 'package:flutter_background_service/flutter_background_service.dart';

import 'background/app_background_service.dart';

// ═══════════════════════════════════════════════════════
// 主 isolate 端 — 后台服务控制器
// ═══════════════════════════════════════════════════════

/// APK 下载后台 Foreground Service 控制器
///
/// 在主 isolate 中使用，负责启动/停止服务、发送指令、接收进度。
class ApkDownloadService {
  ApkDownloadService._();
  static final ApkDownloadService _instance = ApkDownloadService._();
  factory ApkDownloadService() => _instance;

  bool _initialized = false;

  /// 初始化后台服务（仅一次）。实际 configure 委托给共享的
  /// [configureAppBackgroundService]（APK 下载与语音聊天共用同一后台入口）。
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    await configureAppBackgroundService();
  }

  /// 启动 Foreground Service，并等到后台 isolate 注册完 `download_command`
  /// 监听后再返回。
  ///
  /// 旧实现：`startService()` 一返回就立刻 `invoke('start')`。isolate 启动
  /// 与 listener 注册之间有窗口，事件会被静默丢弃 → UI 卡在
  /// `isDownloading=true`、看门狗 60s 后退场、自动下载永久被挡。
  /// 现在握手：bg 注册完监听后 `invoke('ready')`，主 isolate 收到再继续。
  Future<void> startService({
    Duration readyTimeout = const Duration(seconds: 10),
  }) async {
    await initialize();
    final service = FlutterBackgroundService();

    // 已在跑：不能盲信 isRunning——sticky 重启后可能尚无 listener。
    // ping → ready 确认 isolate 能收指令；超时则视为僵死服务。
    if (await service.isRunning()) {
      final ready = service.on('ready').first;
      service.invoke('download_command', {'action': 'ping'});
      await ready.timeout(
        readyTimeout,
        onTimeout: () => throw TimeoutException(
          'APK download bg isolate ping timeout (${readyTimeout.inSeconds}s)',
        ),
      );
      return;
    }

    // 必须先订阅再 start，否则 ready 可能在订阅前发出而丢失。
    final ready = service.on('ready').first;
    final started = await service.startService();
    if (!started) {
      throw StateError('FlutterBackgroundService.startService() returned false');
    }
    await ready.timeout(
      readyTimeout,
      onTimeout: () => throw TimeoutException(
        'APK download bg isolate ready timeout (${readyTimeout.inSeconds}s)',
      ),
    );
  }

  /// 停止后台服务
  void stopService() {
    FlutterBackgroundService().invoke('download_command', {'action': 'stop'});
  }

  /// 向后台 isolate 发送下载控制指令
  void sendCommand(String action, {Map<String, dynamic>? data}) {
    FlutterBackgroundService().invoke(
      'download_command',
      {'action': action, if (data != null) ...data},
    );
  }

  /// 接收后台 isolate 发来的数据（进度/状态）
  Stream<Map<String, dynamic>?> get dataStream =>
      FlutterBackgroundService().on('data');

  /// 是否正在运行
  Future<bool> isRunning() => FlutterBackgroundService().isRunning();
}
