import 'realtime_transport_stub.dart'
    if (dart.library.io) 'realtime_transport_io.dart' as impl;

/// 实时通话的 WebSocket 传输抽象。
///
/// 隔离 `dart:io`（Web 构建不能直接 import）并方便单测替换成 FakeTransport。
abstract class RealtimeTransport {
  /// 建立连接（等待握手完成）。失败时抛异常，由调用方转成可读错误。
  Future<void> connect(Uri uri, Map<String, String> headers);

  /// 下行文本/二进制帧。只能订阅一次（WebSocket 流是单订阅流）。
  Stream<dynamic> get messages;

  void send(String text);

  Future<void> close();
}

/// 创建当前平台可用的传输实现（IO 平台直连；Web 端走 stub 报错）。
RealtimeTransport createRealtimeTransport() => impl.createRealtimeTransport();