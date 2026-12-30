import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_audio_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('非 Android 平台不调用切后台通道，直接返回 false', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(await minimizeAppForBackgroundCall(), isFalse);
  });

  test('Android 平台原生通道不可用时降级返回 false 而不抛异常', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(await minimizeAppForBackgroundCall(), isFalse);
  });
}