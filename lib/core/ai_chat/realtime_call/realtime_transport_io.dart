import 'dart:async';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'realtime_transport.dart';

RealtimeTransport createRealtimeTransport() => IoRealtimeTransport();

/// 基于 `dart:io` WebSocket 的直连实现（Android / iOS / 桌面）。
///
/// 火山 Seeduplex 用 `X-Api-Key` 请求头鉴权，浏览器 WebSocket 无法自定义
/// 请求头，所以 Web 端不适用（由 stub 给出明确提示）。
class IoRealtimeTransport implements RealtimeTransport {
  WebSocketChannel? _channel;
  Stream<dynamic>? _messages;

  @override
  Future<void> connect(Uri uri, Map<String, String> headers) async {
    final channel = IOWebSocketChannel.connect(
      uri,
      headers: headers,
      // 长连接保活：全双工会话静音时也维持链路活性
      pingInterval: const Duration(seconds: 20),
      connectTimeout: const Duration(seconds: 15),
    );
    _channel = channel;
    try {
      await channel.ready;
    } catch (_) {
      _channel = null;
      try {
        await channel.sink.close();
      } catch (_) {}
      rethrow;
    }
    _messages = channel.stream;
  }

  @override
  Stream<dynamic> get messages => _messages ?? const Stream<dynamic>.empty();

  @override
  void send(String text) {
    _channel?.sink.add(text);
  }

  @override
  Future<void> close() async {
    final channel = _channel;
    _channel = null;
    _messages = null;
    if (channel == null) return;
    try {
      await channel.sink.close();
    } catch (_) {}
  }
}