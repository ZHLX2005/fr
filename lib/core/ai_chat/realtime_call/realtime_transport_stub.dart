import 'realtime_transport.dart';

RealtimeTransport createRealtimeTransport() => WebRealtimeTransport();

/// Web 端占位：浏览器 WebSocket 不能自定义 `X-Api-Key` 请求头，
/// 直连火山网关不可行，需要自建代理转发（当前未接入）。
class WebRealtimeTransport implements RealtimeTransport {
  @override
  Future<void> connect(Uri uri, Map<String, String> headers) {
    throw UnsupportedError('实时通话暂不支持 Web 端直连（浏览器无法设置 X-Api-Key），请在 Android 设备上使用');
  }

  @override
  Stream<dynamic> get messages => const Stream<dynamic>.empty();

  @override
  void send(String text) {}

  @override
  Future<void> close() async {}
}