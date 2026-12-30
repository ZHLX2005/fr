import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_audio_io.dart';
import 'package:xiaodouzi_fr/core/ai_chat/realtime_call/realtime_transport.dart';

/// 测试用：内存 WebSocket 传输。
class FakeTransport implements RealtimeTransport {
  final StreamController<dynamic> controller =
      StreamController<dynamic>.broadcast();
  final List<String> sent = [];
  Uri? connectedUri;
  Map<String, String>? connectHeaders;
  Object? connectError;
  bool closed = false;

  @override
  Future<void> connect(Uri uri, Map<String, String> headers) async {
    if (connectError != null) throw connectError!;
    connectedUri = uri;
    connectHeaders = headers;
  }

  @override
  Stream<dynamic> get messages => controller.stream;

  @override
  void send(String message) {
    sent.add(message);
  }

  @override
  Future<void> close() async {
    closed = true;
    if (!controller.isClosed) {
      // 不 await controller.close()：broadcast 控制器在事件回调中被关闭时
      // done future 的完成时机依赖订阅者状态，避免测试假阳性挂起。
      unawaited(controller.close());
    }
  }

  void push(Map<String, dynamic> event) => controller.add(jsonEncode(event));

  List<Map<String, dynamic>> get events => [
        for (final s in sent) jsonDecode(s) as Map<String, dynamic>,
      ];

  List<Map<String, dynamic>> eventsOfType(String type) =>
      events.where((e) => e['type'] == type).toList();
}

/// 测试用：可手动喂数据的麦克风。
class FakeMic implements RealtimeMic {
  void Function(Uint8List pcm16)? onData;
  int startCalls = 0;
  int stopCalls = 0;
  bool startResult = true;
  Object? startError;

  @override
  Future<bool> start(void Function(Uint8List pcm16) onData) async {
    startCalls++;
    if (startError != null) throw startError!;
    if (!startResult) return false;
    this.onData = onData;
    return true;
  }

  void emit(Uint8List bytes) => onData?.call(bytes);

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {}
}

/// 测试用：记录写入/清空/停止的播放通道。
class FakeSpeaker implements RealtimeSpeaker {
  final List<Uint8List> writes = [];
  int startCalls = 0;
  int flushCalls = 0;
  int stopCalls = 0;
  int? startedSampleRate;
  Object? startError;

  @override
  Future<void> start({required int sampleRate}) async {
    if (startError != null) throw startError!;
    startCalls++;
    startedSampleRate = sampleRate;
  }

  @override
  Future<void> write(Uint8List pcm16) async {
    writes.add(Uint8List.fromList(pcm16));
  }

  @override
  Future<void> flush() async {
    flushCalls++;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }
}