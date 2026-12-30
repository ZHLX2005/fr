// lib/core/remotetype/floating/rt_floating_platform.dart
//
// 远程输入悬浮窗的平台边界：Dart ↔ 原生（native/rt/RtFloatingService + RtFloatingChannel）。
//
// 单独抽一个接口是为了让 RtFloatingController 的单测不触碰 MethodChannel：
// 测试注入 FakePlatform 记录调用 / 模拟原生事件，生产走 MethodChannel 实现。
//
// 通道名独立于截屏悬浮窗的 io.github.xiaodouzi.fr/floating：两者是不同服务，
// 共用一个通道会让「悬浮窗是否在显示」的语义互相污染。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 悬浮窗平台操作（全部为异步；原生侧失败时静默降级为 false / 忽略）。
abstract class RtFloatingPlatform {
  /// 仅 Android 有系统级悬浮窗。
  bool get isSupported;

  /// 是否已授予 SYSTEM_ALERT_WINDOW（显示在其他应用上层）。
  Future<bool> hasPermission();

  /// 跳转系统「显示在其他应用上层」授权页。返回时用户未必已授权——
  /// 调用方在回到前台后应重新 [hasPermission]。
  Future<void> requestPermission();

  /// 显示悬浮窗（圆环形态）。[state] 与 [text] 作为初始状态一并带给原生，
  /// 避免首帧先闪一个「未连接」再被 updateState 纠正。
  Future<bool> showOverlay({
    required Map<String, dynamic> state,
    required String text,
  });

  /// 隐藏悬浮窗窗口（仅移除悬浮窗；前台服务与 WS 会话保持，不销毁服务）。
  Future<void> hideOverlay();

  /// 彻底停止悬浮窗前台服务（会话被显式断开时调用）。
  Future<void> stopService();

  Future<bool> isOverlayVisible();

  Future<bool> isServiceRunning();

  /// 推送连接状态（connected / e2eOk / connecting / targetLabel）。
  Future<void> updateState(Map<String, dynamic> state);

  /// 推送共享控制器的可见文本（页面输入 → 悬浮窗镜像）。
  Future<void> updateText(String text);

  /// 一包同步成功：让悬浮窗圆环/状态闪一下「已同步」。
  Future<void> flashSynced();

  /// 提示信息（同步失败 / 配对未确认 / 权限提示等）。
  Future<void> showNotice(String message, {bool error = false});

  /// 注册原生 → Dart 事件回调。
  void setEventHandler(Future<dynamic> Function(MethodCall call)? handler);
}

/// 生产实现：MethodChannel `io.github.xiaodouzi.fr/rt_floating`。
class RtFloatingMethodChannel implements RtFloatingPlatform {
  RtFloatingMethodChannel({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'io.github.xiaodouzi.fr/rt_floating';

  final MethodChannel _channel;

  @override
  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<bool> hasPermission() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('checkPermission') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> requestPermission() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('requestPermission');
    } on PlatformException {
      // 系统设置页跳转失败不致命：调用方会提示用户手动授权。
    } on MissingPluginException {
      // 非 Android / 通道未注册：忽略。
    }
  }

  @override
  Future<bool> showOverlay({
    required Map<String, dynamic> state,
    required String text,
  }) async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('showOverlay', {
            ...state,
            'text': text,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> hideOverlay() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('hideOverlay');
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }

  @override
  Future<void> stopService() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('stopService');
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }

  @override
  Future<bool> isOverlayVisible() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('isOverlayVisible') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> isServiceRunning() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('isServiceRunning') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> updateState(Map<String, dynamic> state) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('updateState', state);
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }

  @override
  Future<void> updateText(String text) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('updateText', {'text': text});
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }

  @override
  Future<void> flashSynced() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('flashSynced');
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }

  @override
  Future<void> showNotice(String message, {bool error = false}) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('showNotice', {
        'text': message,
        'error': error,
      });
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }

  @override
  void setEventHandler(Future<dynamic> Function(MethodCall call)? handler) {
    _channel.setMethodCallHandler(handler);
  }
}
