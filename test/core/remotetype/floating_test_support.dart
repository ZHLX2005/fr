// test/core/remotetype/floating_test_support.dart
//
// 悬浮窗相关单测的替身：FakeRtSession（只记录发出的信封，不碰真 WS / 加密）
// 与 FakeFloatingPlatform（记录 Dart→原生调用、可模拟原生→Dart 事件）。

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:xiaodouzi_fr/core/remotetype/floating/rt_floating_platform.dart';
import 'package:xiaodouzi_fr/core/remotetype/protocol/rt_session.dart';

class FakeRtSession extends RtSession {
  FakeRtSession({super.targetClientId = 'pc1'})
    : super(serverUrl: 'http://localhost', key: 'RT1TESTKEYAB12');

  final List<String> sentTexts = [];
  final List<String?> sentEnterModes = [];
  final List<bool> sentReplays = [];
  final List<List<String>> sentHotkeys = [];
  final List<String?> sentHotkeyKinds = [];

  bool connected = true;
  bool e2e = true;
  bool disposed = false;
  int reconnectCalls = 0;

  final StreamController<RtEvent> _events =
      StreamController<RtEvent>.broadcast();

  @override
  Stream<RtEvent> get events => _events.stream;

  @override
  bool get isConnected => connected;

  @override
  bool get e2eConfirmed => e2e;

  void emit(RtEvent event) {
    _events.add(event);
  }

  @override
  Future<bool> syncText(
    String text, {
    String? enterMode,
    bool replay = false,
  }) async {
    sentTexts.add(text);
    sentEnterModes.add(enterMode);
    sentReplays.add(replay);
    return true;
  }

  @override
  Future<bool> syncHotkey(List<String> keys, {String? kind}) async {
    sentHotkeys.add(List<String>.of(keys));
    sentHotkeyKinds.add(kind);
    return true;
  }

  @override
  Future<void> reconnect() async {
    reconnectCalls += 1;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _events.close();
  }
}

class FakeFloatingPlatform implements RtFloatingPlatform {
  FakeFloatingPlatform({this.supported = true, this.permission = true});

  bool supported;

  bool permission;
  bool showResult = true;
  bool overlayVisible = false;
  bool serviceRunning = false;

  int requestPermissionCalls = 0;
  int showCalls = 0;
  int hideCalls = 0;
  int stopServiceCalls = 0;
  int flashCalls = 0;

  final List<Map<String, dynamic>> stateUpdates = [];
  final List<Map<String, dynamic>> showStates = [];
  final List<String> showTexts = [];
  final List<String> pushedTexts = [];
  final List<String> notices = [];

  Future<dynamic> Function(MethodCall call)? _handler;

  @override
  bool get isSupported => supported;

  @override
  Future<bool> hasPermission() async => permission;

  @override
  Future<void> requestPermission() async {
    requestPermissionCalls += 1;
  }

  @override
  Future<bool> showOverlay({
    required Map<String, dynamic> state,
    required String text,
  }) async {
    showCalls += 1;
    showStates.add(Map<String, dynamic>.of(state));
    showTexts.add(text);
    if (!showResult) return false;
    overlayVisible = true;
    serviceRunning = true;
    return true;
  }

  @override
  Future<void> hideOverlay() async {
    hideCalls += 1;
    overlayVisible = false;
  }

  @override
  Future<void> stopService() async {
    stopServiceCalls += 1;
    overlayVisible = false;
    serviceRunning = false;
  }

  @override
  Future<bool> isOverlayVisible() async => overlayVisible;

  @override
  Future<bool> isServiceRunning() async => serviceRunning;

  @override
  Future<void> updateState(Map<String, dynamic> state) async {
    stateUpdates.add(Map<String, dynamic>.of(state));
  }

  @override
  Future<void> updateText(String text) async {
    pushedTexts.add(text);
  }

  @override
  Future<void> flashSynced() async {
    flashCalls += 1;
  }

  @override
  Future<void> showNotice(String message, {bool error = false}) async {
    notices.add(message);
  }

  @override
  void setEventHandler(Future<dynamic> Function(MethodCall call)? handler) {
    _handler = handler;
  }

  /// 模拟原生 → Dart 事件。
  Future<void> emit(String method, [dynamic args]) async {
    await _handler?.call(MethodCall(method, args));
  }
}
