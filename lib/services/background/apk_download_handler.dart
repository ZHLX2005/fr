/// APK 下载后台任务的命令处理（运行在 flutter_background_service 的后台 isolate）。
///
/// 主 isolate 的控制器见 `lib/services/apk_download_service.dart`。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../api/goframe/download/apk_download_request.dart';
import 'background_hub.dart';

class _BgController {
  bool cancelled = false;
  bool paused = false;
  bool get shouldStop => cancelled || paused;
  void cancel() => cancelled = true;
  void pause() => paused = true;
  void reset() {
    cancelled = false;
    paused = false;
  }
}

/// 在共享的后台服务 isolate 中挂上 APK 下载指令监听。
void attachApkDownloadCommands(
  ServiceInstance service,
  BackgroundServiceHub hub,
) {
  final ctrl = _BgController();

  // 暂停后若用户不再恢复，不该无限期占着前台服务。
  Timer? pauseWatchdog;

  service.on('download_command').listen((event) async {
    final action = event?['action'] as String?;

    // ping 只是探测，不撤启动看门狗（否则空服务被 ping 后会永久挂着）
    if (action != null && action != 'ping') {
      hub.touch();
      pauseWatchdog?.cancel();
      pauseWatchdog = null;
    }

    switch (action) {
      case 'ping':
        // 主 isolate 探测 listener 是否存活（见 startService isRunning 分支）
        service.invoke('ready');
      case 'start':
        ctrl.reset();
        hub.apkActive = true;
        hub.apkPaused = false;
        // 先 ack，让主 isolate 确认指令已落地（避免「服务在跑但没开始下」）
        service.invoke('data', {'type': 'started'});
        try {
          await _runDownload(service, ctrl, hub);
        } finally {
          hub.apkActive = false;
          hub.requestStopIfIdle();
        }
      case 'pause':
        ctrl.pause();
        hub.apkPaused = true;
        hub.apkActive = false;
        await hub.setNotification('APK 下载', '下载已暂停');
        service.invoke('data', {'type': 'paused'});
        pauseWatchdog = Timer(
          const Duration(minutes: 30),
          () => hub.stopNow(),
        );
      case 'cancel':
        ctrl.cancel();
      case 'stop':
        hub.stopNow();
    }
  });
}

/// 后台 isolate 中的实际下载逻辑
Future<void> _runDownload(
  ServiceInstance service,
  _BgController ctrl,
  BackgroundServiceHub hub,
) async {
  const fileKey = 'fr_latest_apk';
  const url = 'http://47.110.80.47:8988/files/by-key/$fileKey';

  try {
    final dir = await getApplicationDocumentsDirectory();
    final tempFile = File('${dir.path}/download_$fileKey.tmp');
    final outputFile = File('${dir.path}/$fileKey.apk');

    // 续传: 检查已下载的临时文件
    int existingLength = 0;
    if (await tempFile.exists()) existingLength = await tempFile.length();

    final client = http.Client();
    try {
      // 416（续传游标失效）时重置本地下载游标缓存：删临时文件、通知主
      // isolate 清掉持久化暂停进度，再由 sendApkDownloadRequest 从 0 重发。
      final streamedResponse = await sendApkDownloadRequest(
        client: client,
        uri: Uri.parse(url),
        cursor: existingLength,
        resetCursor: () async {
          if (await tempFile.exists()) await tempFile.delete();
          existingLength = 0;
          service.invoke('data', {'type': 'cursor_reset'});
        },
      );
      if (streamedResponse.statusCode != 200 &&
          streamedResponse.statusCode != 206) {
        await streamedResponse.stream.drain<void>();
        service.invoke('data', {
          'type': 'error',
          'message': '服务器返回 ${streamedResponse.statusCode}',
        });
        return;
      }

      // 计算总大小
      int totalSize = existingLength;
      final contentLength = streamedResponse.headers['content-length'];
      if (contentLength != null && contentLength.isNotEmpty) {
        totalSize = existingLength + int.parse(contentLength);
      } else {
        final contentRange = streamedResponse.headers['content-range'];
        if (contentRange != null) {
          final match = RegExp(r'/(\d+)$').firstMatch(contentRange);
          if (match != null) totalSize = int.parse(match.group(1)!);
        }
      }

      // 边收边写
      final raf = await tempFile.open(
        mode: existingLength > 0 ? FileMode.append : FileMode.write,
      );
      int received = existingLength;
      int lastNotifyPercent = -1; // 防频繁刷新通知

      await for (final chunk in streamedResponse.stream) {
        if (ctrl.cancelled) {
          await raf.close();
          if (await tempFile.exists()) await tempFile.delete();
          await hub.setNotification('APK 下载', '下载已取消');
          service.invoke('data', {'type': 'cancelled'});
          // 取消是终态：退回由 finally 触发退场判断
          return;
        }

        if (ctrl.paused) {
          await raf.close();
          service.invoke('data', {'type': 'paused'});
          return; // 保留 tempFile，等待续传
        }

        await raf.writeFrom(chunk);
        received += chunk.length;

        if (totalSize > 0) {
          final progress = received / totalSize;
          final percent = (progress * 100).toInt();

          // 每 5% 或首次/最后 1% 才刷新通知，减少 bat 写入
          if (percent - lastNotifyPercent >= 5 ||
              percent >= 99 ||
              received <= existingLength + 4096) {
            lastNotifyPercent = percent;
            await hub.setNotification(
              'APK 下载',
              '$percent%  (${_fmtSize(received)} / ${_fmtSize(totalSize)})',
            );
          }

          service.invoke('data', {
            'type': 'progress',
            'progress': progress,
            'received': received,
            'total': totalSize,
          });
        }
      }
      await raf.close();

      // 下载完成 → 重命名为正式文件
      if (await tempFile.exists()) {
        if (await outputFile.exists()) await outputFile.delete();
        final bytes = await tempFile.readAsBytes();
        await outputFile.writeAsBytes(bytes);
        await tempFile.delete();
      }

      if (await outputFile.exists()) {
        final size = await outputFile.length();
        await hub.setNotification('APK 下载', '下载完成');
        service.invoke('data', {
          'type': 'completed',
          'path': outputFile.path,
          'size': size,
        });
      } else {
        service.invoke('data', {
          'type': 'error',
          'message': '文件保存失败',
        });
      }
    } finally {
      client.close();
    }
  } catch (e) {
    service.invoke('data', {
      'type': 'error',
      'message': '$e',
    });
  }
}

String _fmtSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}
