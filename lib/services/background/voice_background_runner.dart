/// 语音聊天后台任务的命令处理（运行在 flutter_background_service 的后台 isolate）。
///
/// 前台服务开启后，SSE 收流 + 句子切分 + MiniMax 合成 + 音频播放全部在后台
/// isolate 的 [VoiceChatPipeline] 里完成；主 isolate 只发指令、收事件。
/// 这样退出 App（Activity 销毁）后服务 isolate 仍会把当前回复播完。
library;

import 'dart:async';

import 'package:flutter_background_service/flutter_background_service.dart';

import '../ai_chat/voice_chat_pipeline.dart';
import '../ai_chat/voice_chat_request.dart';
import 'background_hub.dart';

/// 在共享的后台服务 isolate 中挂上语音聊天指令监听。
///
/// 指令（主 isolate `FlutterBackgroundService().invoke('voice_command', ...)`）：
///  - `{action: 'ping'}` → 回 `ready`（握手）
///  - `{action: 'start', request: {...}}` → 执行一轮语音聊天（含音频播报）
///  - `{action: 'stop'}` → 停止当前对话与播报
///
/// 事件通过 `service.invoke('voice_event', {...})` 回传主 isolate。
void attachVoiceChatCommands(
  ServiceInstance service,
  BackgroundServiceHub hub,
) {
  VoiceChatPipeline? pipeline;

  service.on('voice_command').listen((event) async {
    final action = event?['action'] as String?;
    if (action == null) return;
    if (action != 'ping') {
      hub.touch();
    }
    switch (action) {
      case 'ping':
        service.invoke('ready');
      case 'start':
        await pipeline?.stop();
        final raw = event?['request'];
        if (raw is! Map) {
          service.invoke('voice_event', {
            'type': 'error',
            'error': 'invalid voice request',
          });
          break;
        }
        final req = VoiceChatRequest.fromMap(Map<String, dynamic>.from(raw));
        hub.voiceActive = true;
        await hub.setNotification('语音助手', '正在语音对话…');
        pipeline = VoiceChatPipeline(
          onEvent: (e) {
            service.invoke('voice_event', e);
            if (e['type'] == 'speaking') {
              final speaking = e['speaking'] == true;
              unawaited(hub.setNotification(
                '语音助手',
                speaking ? '正在语音播报…' : '正在语音对话…',
              ));
            }
          },
        );
        try {
          await pipeline!.run(req);
        } catch (e) {
          service.invoke('voice_event', {'type': 'error', 'error': '$e'});
        }
        hub.voiceActive = false;
        hub.requestStopIfIdle();
      case 'stop':
        await pipeline?.stop();
        pipeline = null;
        hub.voiceActive = false;
        hub.requestStopIfIdle();
    }
  });

  // 监听已挂上 → 通知主 isolate 可以 sendCommand，消除启动竞态。
  service.invoke('ready');
}
