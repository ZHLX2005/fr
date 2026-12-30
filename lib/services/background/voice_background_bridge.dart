import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_background_service/flutter_background_service.dart';

import '../ai_chat/voice_chat_request.dart';
import 'app_background_service.dart';

/// 主 isolate 侧的后台语音桥：把一轮语音聊天派给前台服务 isolate 执行，
/// 并接收后台回传的事件（session / delta / done / error / speaking）。
///
/// 仅 Android 可用（iOS 不允许同款常驻前台服务）；[isSupported] 供上层判断。
class VoiceBackgroundBridge {
  VoiceBackgroundBridge._();

  static final VoiceBackgroundBridge instance = VoiceBackgroundBridge._();

  /// 启动/探活前台服务（供主 isolate 直接调用）。
  Future<void> ensureReady(Duration timeout) async {
    await configureAppBackgroundService();
    final service = FlutterBackgroundService();
    final ready = service.on('ready').first;
    if (await service.isRunning()) {
      // 已在跑：ping 确认后台 isolate 的 listener 存活
      service.invoke('voice_command', {'action': 'ping'});
    } else {
      final started = await service.startService();
      if (!started) {
        throw StateError('FlutterBackgroundService.startService() returned false');
      }
    }
    await ready.timeout(
      timeout,
      onTimeout: () => throw TimeoutException(
        'voice background service ready timeout (${timeout.inSeconds}s)',
      ),
    );
  }

  /// 派发一轮语音聊天到后台 isolate。
  Future<void> start(VoiceChatRequest request) async {
    await ensureReady(const Duration(seconds: 10));
    FlutterBackgroundService().invoke('voice_command', {
      'action': 'start',
      'request': request.toMap(),
    });
  }

  /// 停止后台语音任务（服务会在任务空闲后自行退场）。
  void stop() {
    try {
      FlutterBackgroundService().invoke('voice_command', {'action': 'stop'});
    } catch (e) {
      debugPrint('[voice-bg] stop failed: $e');
    }
  }

  /// 后台 isolate 回传的事件流。
  Stream<Map<String, dynamic>> get events => FlutterBackgroundService()
      .on('voice_event')
      .where((e) => e != null)
      .map((e) => Map<String, dynamic>.from(e!));
}
