import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'voice_chat_models.dart';

/// 语音聊天 SSE 请求失败（非 200）。
class VoiceChatHttpException implements Exception {
  final int statusCode;
  final String message;

  const VoiceChatHttpException(this.statusCode, this.message);

  @override
  String toString() => 'VoiceChatHttpException($statusCode): $message';
}

/// 纯 SSE 传输：POST `/api/v1/ai/voice/chat/stream`，把事件流解析为
/// [VoiceChatStreamEvent]。不依赖 Flutter / Riverpod，主 isolate 与后台
/// 前台服务 isolate 均可复用（token 与 baseUrl 由调用方通过参数传入）。
Stream<VoiceChatStreamEvent> streamVoiceChatSse({
  required String baseUrl,
  required String token,
  required Map<String, dynamic> body,
  Duration connectTimeout = const Duration(seconds: 60),
  http.Client Function()? clientFactory,
}) async* {
  final client = (clientFactory ?? http.Client.new)();
  try {
    final uri = Uri.parse('$baseUrl/api/v1/ai/voice/chat/stream');
    final req = http.Request('POST', uri);
    req.headers['Content-Type'] = 'application/json';
    req.headers['Accept'] = 'text/event-stream';
    if (token.isNotEmpty) {
      req.headers['Authorization'] = 'Bearer $token';
    }
    req.body = jsonEncode(body);
    final resp = await client.send(req).timeout(connectTimeout);
    if (resp.statusCode != 200) {
      final text = await resp.stream.bytesToString();
      throw VoiceChatHttpException(resp.statusCode, _extractError(text));
    }
    yield* parseVoiceChatSse(resp.stream);
  } finally {
    client.close();
  }
}

/// 解析 text/event-stream 字节流为事件序列（公开出来便于单测）。
Stream<VoiceChatStreamEvent> parseVoiceChatSse(Stream<List<int>> byteStream) async* {
  String? event;
  final data = StringBuffer();
  await for (final line in byteStream
      .transform(utf8.decoder)
      .transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (data.isNotEmpty) {
        yield _decodeEvent(event, data.toString());
        event = null;
        data.clear();
      }
      continue;
    }
    if (line.startsWith(':')) {
      // SSE 注释行（心跳 `: ping` / `: connected`）
      continue;
    }
    final idx = line.indexOf(':');
    final field = idx >= 0 ? line.substring(0, idx) : line;
    var value = idx >= 0 ? line.substring(idx + 1) : '';
    if (value.startsWith(' ')) value = value.substring(1);
    if (field == 'event') {
      event = value;
    } else if (field == 'data') {
      if (data.isNotEmpty) data.write('\n');
      data.write(value);
    }
  }
  // 兼容末尾没有空行终止的最后一帧
  if (data.isNotEmpty) {
    yield _decodeEvent(event, data.toString());
  }
}

VoiceChatStreamEvent _decodeEvent(String? event, String rawData) {
  try {
    final decoded = jsonDecode(rawData);
    if (decoded is Map<String, dynamic>) {
      return VoiceChatStreamEvent.fromData(event, decoded);
    }
  } catch (_) {
    // 非 JSON data 行：按错误事件兜底
  }
  return VoiceChatStreamEvent.fromData(
    event,
    {'error': rawData.isEmpty ? 'invalid SSE data' : rawData},
  );
}

String _extractError(String body) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map) {
      final msg = decoded['error'] ?? decoded['message'] ?? decoded['msg'];
      if (msg is String && msg.isNotEmpty) return msg;
    }
  } catch (_) {}
  return body.length > 200 ? body.substring(0, 200) : body;
}
