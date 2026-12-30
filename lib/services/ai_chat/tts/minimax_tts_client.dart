import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'tts_config.dart';

/// 一次合成得到的音频。
class TtsAudio {
  final Uint8List bytes;
  final String format;
  final String usedKeyType; // 'tokenPlan' | 'apiKey'

  const TtsAudio({
    required this.bytes,
    required this.format,
    required this.usedKeyType,
  });
}

/// 账号下可选音色。
class TtsVoice {
  final String voiceId;
  final String name;
  final String type; // system | cloning | generation

  const TtsVoice({
    required this.voiceId,
    required this.name,
    required this.type,
  });
}

class TtsException implements Exception {
  final int? statusCode;
  final String message;

  const TtsException(this.message, {this.statusCode});

  @override
  String toString() =>
      'TtsException(${statusCode ?? '-'}): $message';
}

/// MiniMax 语音合成客户端（客户端直连，密钥全部来自传入的 [TtsConfig]）。
///
/// 接口与 `voice/minimax_voice.py` 对齐：
///  - `POST {baseUrl}/v1/t2a_v2` 同步合成，`output_format=hex` 返回 hex 音频
///  - 密钥回退顺序：TokenPlan 订阅 Key → 按量付费 API Key
///  - `POST {baseUrl}/v1/get_voice` 查询可用音色（设置页选音色用）
class MiniMaxTtsClient {
  final http.Client _client;

  MiniMaxTtsClient({http.Client? client}) : _client = client ?? http.Client();

  /// 合成一段文本为音频。文本过长时由调用方按句拆分，这里不做截断。
  Future<TtsAudio> synthesize(String text, TtsConfig config) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const TtsException('合成文本为空');
    }
    final keys = config.orderedKeys;
    if (keys.isEmpty) {
      throw const TtsException('未配置 MiniMax 密钥（TokenPlan Key 或 API Key）');
    }
    final voiceId = config.voiceId.trim();
    if (voiceId.isEmpty) {
      throw const TtsException('未选择音色 voiceId');
    }

    final body = {
      'model': config.normalizedModel,
      'text': trimmed,
      'stream': false,
      'voice_setting': {
        'voice_id': voiceId,
        'speed': 1.0,
        'vol': 1.0,
        'pitch': 0,
      },
      'audio_setting': {
        'sample_rate': 32000,
        'bitrate': 128000,
        'format': 'mp3',
        'channel': 1,
      },
      'output_format': 'hex',
    };

    TtsException? lastErr;
    for (var i = 0; i < keys.length; i++) {
      final keyType = _keyType(config, keys[i]);
      try {
        final resp = await _postJson(
          '${config.normalizedBaseUrl}/v1/t2a_v2',
          keys[i],
          body,
        );
        return parseSynthesizeResponse(resp, keyType);
      } on TtsException catch (e) {
        // 单把 Key 失败（额度不足 / 套餐不支持）时回退下一把
        lastErr = e;
      } catch (e) {
        lastErr = TtsException('请求 MiniMax 失败: $e');
      }
    }
    throw lastErr ?? const TtsException('MiniMax 合成失败');
  }

  /// 查询账号下可用音色（system / voice_cloning / voice_generation）。
  Future<List<TtsVoice>> listVoices(
    TtsConfig config, {
    String voiceType = 'all',
  }) async {
    final keys = config.orderedKeys;
    if (keys.isEmpty) {
      throw const TtsException('未配置 MiniMax 密钥（TokenPlan Key 或 API Key）');
    }
    TtsException? lastErr;
    for (final key in keys) {
      try {
        final resp = await _postJson(
          '${config.normalizedBaseUrl}/v1/get_voice',
          key,
          {'voice_type': voiceType, 'page_size': 100},
        );
        final base = resp['base_resp'];
        final code = base is Map ? base['status_code'] : null;
        if (code != null && code != 0) {
          final msg = (base is Map ? base['status_msg'] : null) ?? '未知错误';
          throw TtsException('$msg', statusCode: code is int ? code : null);
        }
        return parseVoicesResponse(resp);
      } on TtsException catch (e) {
        lastErr = e;
      } catch (e) {
        lastErr = TtsException('请求 MiniMax 失败: $e');
      }
    }
    throw lastErr ?? const TtsException('查询音色失败');
  }

  Future<Map<String, dynamic>> _postJson(
    String url,
    String key,
    Map<String, dynamic> body,
  ) async {
    final resp = await _client
        .post(
          Uri.parse(url),
          headers: {
            'Authorization': 'Bearer $key',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 60));
    if (resp.statusCode != 200) {
      throw TtsException(
        'HTTP ${resp.statusCode}: ${resp.body.length > 200 ? resp.body.substring(0, 200) : resp.body}',
        statusCode: resp.statusCode,
      );
    }
    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const TtsException('MiniMax 响应不是 JSON 对象');
    }
    return decoded;
  }

  static String _keyType(TtsConfig config, String key) {
    if (key == config.tokenPlanKey.trim() && key.isNotEmpty) {
      return 'tokenPlan';
    }
    return 'apiKey';
  }

  /// 解析 t2a_v2 响应：校验 base_resp 并把 `data.audio` 的 hex 解码为字节。
  static TtsAudio parseSynthesizeResponse(
    Map<String, dynamic> json,
    String usedKeyType,
  ) {
    final base = json['base_resp'];
    final code = base is Map ? base['status_code'] : null;
    if (code != null && code != 0) {
      final msg = (base is Map ? base['status_msg'] : null) ?? '未知错误';
      throw TtsException('$msg', statusCode: code is int ? code : null);
    }
    final data = json['data'];
    final hex = data is Map ? data['audio'] : null;
    if (hex is! String || hex.isEmpty) {
      throw const TtsException('MiniMax 响应缺少音频数据');
    }
    final bytes = decodeHex(hex);
    if (bytes.isEmpty) {
      throw const TtsException('MiniMax 返回的音频为空');
    }
    final extra = json['extra_info'];
    final format = (extra is Map ? extra['audio_format'] : null) as String? ?? 'mp3';
    return TtsAudio(bytes: bytes, format: format, usedKeyType: usedKeyType);
  }

  /// 解析 get_voice 响应为扁平音色列表（系统音色在前，克隆音色在后）。
  static List<TtsVoice> parseVoicesResponse(Map<String, dynamic> json) {
    final out = <TtsVoice>[];
    void addList(String key, String type) {
      final list = json[key];
      if (list is! List) return;
      for (final item in list) {
        if (item is! Map) continue;
        final id = item['voice_id'];
        if (id is! String || id.isEmpty) continue;
        final name = item['voice_name'] ?? item['voice_id'] ?? '';
        out.add(TtsVoice(voiceId: id, name: '$name', type: type));
      }
    }

    addList('system_voice', 'system');
    addList('voice_cloning', 'cloning');
    addList('voice_generation', 'generation');
    return out;
  }

  /// hex 字符串 → 字节。长度奇数或含非 hex 字符时抛 [FormatException]。
  static Uint8List decodeHex(String hex) {
    final s = hex.trim();
    if (s.length.isOdd) {
      throw const FormatException('hex string has odd length');
    }
    final out = Uint8List(s.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final hi = _hexVal(s.codeUnitAt(i * 2));
      final lo = _hexVal(s.codeUnitAt(i * 2 + 1));
      if (hi < 0 || lo < 0) {
        throw const FormatException('invalid hex character');
      }
      out[i] = (hi << 4) | lo;
    }
    return out;
  }

  static int _hexVal(int c) {
    if (c >= 0x30 && c <= 0x39) return c - 0x30; // 0-9
    if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10; // A-F
    if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10; // a-f
    return -1;
  }

  void close() => _client.close();
}
