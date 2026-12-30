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

  /// 换下一把 Key 重试是否有意义。
  ///
  /// 只有 Key 自身的问题（鉴权失败 1004 / 余额不足 1008 / Key 无效 1039 /
  /// TokenPlan 额度用尽 2056 / TokenPlan 不支持该接口 2061 / HTTP 401·403·429·5xx /
  /// 网络错误）才回退下一把 Key；参数错误（2013 invalid params）换 Key 结果
  /// 一样，必须原样抛出，避免把真实的参数问题藏成「最后一把 Key 的错误」。
  bool get shouldTryNextKey {
    const keyFallbackCodes = {1004, 1008, 1039, 2056, 2061};
    final code = statusCode;
    if (code == null) return true;
    if (keyFallbackCodes.contains(code)) return true;
    if (code == 401 || code == 403 || code == 429) return true;
    if (code >= 500 && code < 600) return true; // HTTP 5xx
    return false;
  }

  @override
  String toString() =>
      'TtsException(${statusCode ?? '-'}): $message';
}

/// 一次流式合成响应行里解析出的片段（`data: {...}`）。
class TtsStreamLine {
  /// 本帧音频的 hex 字符串（可能为空）。
  final String? hex;

  /// 1=增量分片；2=结尾帧（audio 是带元数据的完整音频，若前面已收到增量分片
  /// 则丢弃，避免把整段音频重复播一遍）。
  final int? status;

  const TtsStreamLine({this.hex, this.status});
}

/// MiniMax 语音合成客户端（客户端直连，密钥全部来自传入的 [TtsConfig]）。
///
/// 接口与 `voice/minimax_voice.py` 对齐：
///  - `POST {baseUrl}/v1/t2a_v2` 同步合成（stream=false，返回整段 hex）或
///    流式合成（stream=true，SSE 帧 `data: {"data":{"audio":"<hex>","status":1}}`）
///  - 密钥回退顺序：TokenPlan 订阅 Key → 按量付费 API Key
///  - `POST {baseUrl}/v1/get_voice` 查询可用音色（设置页选音色用）
///
/// get_voice 的实测约束（2026-12-30）：
///  - `voice_type` 必须是具体类型 `system` / `voice_cloning` / `voice_generation`，
///    传 `all` 或 `voice_slots` 会返回 2013 invalid params；
///  - `page_size` 取值 1~500（超过 500 报 2013）；
///  - 列表分页返回，`has_more` + `next_cursor`，下一页请求带 `cursor`。
///    所以「全部音色」按类型逐个请求并沿 cursor 翻页再合并。
class MiniMaxTtsClient {
  final http.Client _client;

  /// 可查询的具体音色类型（也是合并后的展示顺序：系统音色在前）。
  static const List<String> voiceTypes = [
    'system',
    'voice_cloning',
    'voice_generation',
  ];

  /// get_voice 单页上限（实测 >500 报 2013）。
  static const int voicePageSize = 500;

  /// 每类音色最多翻页数（防御异常服务端：500 × 20 = 1 万条足够）。
  static const int _maxVoicePages = 20;

  /// 响应里的列表 key → 展示用类别（system | cloning | generation）。
  static const Map<String, String> _voiceJsonKeys = {
    'system': 'system_voice',
    'cloning': 'voice_cloning',
    'generation': 'voice_generation',
  };

  /// get_voice 请求的 voice_type → 展示用类别。
  static const Map<String, String> _voiceTypeToKind = {
    'system': 'system',
    'voice_cloning': 'cloning',
    'voice_generation': 'generation',
  };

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

    final body = _buildRequestBody(config, trimmed, stream: false);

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
        // 单把 Key 失败（鉴权失败 / 额度不足 / 套餐不支持）时回退下一把；
        // 参数错误换 Key 也一样失败，直接抛出。
        if (!e.shouldTryNextKey) rethrow;
        lastErr = e;
      } catch (e) {
        lastErr = TtsException('请求 MiniMax 失败: $e');
      }
    }
    throw lastErr ?? const TtsException('MiniMax 合成失败');
  }

  /// 流式合成一段文本：`stream=true` 请求，逐帧产出音频字节（mp3 分片）。
  ///
  /// 与 [synthesize] 的区别是音频边合成边到达，调用方可以立刻开始播放。
  /// 密钥回退只在**还没产出任何音频**时发生（鉴权/额度类错误可以换下一把
  /// Key 重来；已经播出去的音频无法撤回，中途出错直接抛出）。
  ///
  /// MiniMax 流式帧格式（2026-12-30 实测）：
  ///  - `data: {"data":{"audio":"<hex>","status":1}}` 若干帧，依次拼接就是
  ///    带 ID3 头的完整 mp3；
  ///  - 最后一帧 `status:2` 的 `audio` 是「元数据头 + 整段音频」的完整文件
  ///    （长度比增量拼接多出一个 ID3/AIGC 头），前面已有增量分片时直接忽略，
  ///    只有短文本只返回单帧 status=2 时才用它兜底。
  Stream<Uint8List> synthesizeStream(String text, TtsConfig config) async* {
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

    TtsException? lastErr;
    for (final key in keys) {
      var emitted = false;
      try {
        await for (final chunk in _streamSynthesizeOnce(config, key, trimmed)) {
          if (chunk.isEmpty) continue;
          emitted = true;
          yield chunk;
        }
      } on TtsException catch (e) {
        if (emitted) rethrow;
        if (!e.shouldTryNextKey) rethrow;
        lastErr = e;
        continue;
      } catch (e) {
        if (emitted) rethrow;
        lastErr = TtsException('请求 MiniMax 失败: $e');
        continue;
      }
      if (emitted) return;
      // 请求成功但没有产出任何音频：不是 Key 的问题，直接报错。
      throw const TtsException('MiniMax 返回的音频为空');
    }
    throw lastErr ?? const TtsException('MiniMax 合成失败');
  }

  /// 单把 Key 的流式合成（不负责回退）。
  Stream<Uint8List> _streamSynthesizeOnce(
    TtsConfig config,
    String key,
    String text,
  ) async* {
    final req = http.Request(
      'POST',
      Uri.parse('${config.normalizedBaseUrl}/v1/t2a_v2'),
    );
    req.headers['Authorization'] = 'Bearer $key';
    req.headers['Content-Type'] = 'application/json';
    req.headers['Accept'] = 'text/event-stream';
    req.body = jsonEncode(_buildRequestBody(config, text, stream: true));

    final resp = await _client.send(req).timeout(const Duration(seconds: 60));
    if (resp.statusCode != 200) {
      final body = await resp.stream.bytesToString();
      final summary = body.length > 200 ? body.substring(0, 200) : body;
      throw TtsException('HTTP ${resp.statusCode}: $summary',
          statusCode: resp.statusCode);
    }

    var emittedAny = false;
    // 个别帧的 hex 可能在字节边界外多出一个半字节：留到下一帧拼起来再解码，
    // 避免因为 odd-length 直接抛 FormatException 中断整段流。
    var carry = '';
    await for (final line in resp.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())) {
      final parsed = parseTtsStreamLine(line);
      if (parsed == null) continue;
      final rawHex = parsed.hex?.trim() ?? '';
      if (rawHex.isEmpty) continue;
      // status=2 的 audio 是完整音频（含元数据重复）；已发过增量分片时丢弃。
      if (parsed.status == 2 && emittedAny) continue;
      var hex = carry + rawHex;
      if (hex.length.isOdd) {
        carry = hex.substring(hex.length - 1);
        hex = hex.substring(0, hex.length - 1);
      } else {
        carry = '';
      }
      if (hex.isEmpty) continue;
      final bytes = decodeHex(hex);
      if (bytes.isEmpty) continue;
      emittedAny = true;
      yield bytes;
    }
  }

  Map<String, dynamic> _buildRequestBody(
    TtsConfig config,
    String text, {
    required bool stream,
  }) {
    return {
      'model': config.normalizedModel,
      'text': text,
      'stream': stream,
      'voice_setting': {
        'voice_id': config.voiceId.trim(),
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
  }

  /// 解析 MiniMax 流式响应的一行：兼容 `data: {json}` 与裸 JSON 行；注释/心跳
  /// 行返回 null；`base_resp.status_code != 0` 直接抛 [TtsException]。
  static TtsStreamLine? parseTtsStreamLine(String line) {
    final s = line.trim();
    if (s.isEmpty) return null;
    String payload;
    if (s.startsWith('data:')) {
      payload = s.substring(5).trim();
    } else if (s.startsWith('{')) {
      payload = s;
    } else {
      return null;
    }
    if (payload.isEmpty || payload == '[DONE]') return null;
    final decoded = jsonDecode(payload);
    if (decoded is! Map<String, dynamic>) return null;
    _throwIfBaseError(decoded);
    final data = decoded['data'];
    if (data is! Map) return null;
    final hex = data['audio'];
    final status = data['status'];
    return TtsStreamLine(
      hex: hex is String ? hex : null,
      status: status is num ? status.toInt() : null,
    );
  }

  /// 查询账号下可用音色（system / voice_cloning / voice_generation）。
  ///
  /// [voiceType] 传 `all`（默认）时按 [voiceTypes] 逐个请求并合并；也可只查
  /// 某一具体类型。每种类型自动沿 `next_cursor` 翻到 `has_more=false`。
  Future<List<TtsVoice>> listVoices(
    TtsConfig config, {
    String voiceType = 'all',
  }) async {
    final keys = config.orderedKeys;
    if (keys.isEmpty) {
      throw const TtsException('未配置 MiniMax 密钥（TokenPlan Key 或 API Key）');
    }
    final type = voiceType.trim();
    final types = (type.isEmpty || type == 'all') ? voiceTypes : [type];
    TtsException? lastErr;
    for (final key in keys) {
      try {
        final out = <TtsVoice>[];
        for (final t in types) {
          out.addAll(
            await _fetchVoicesOfType(config.normalizedBaseUrl, key, t),
          );
        }
        return out;
      } on TtsException catch (e) {
        if (!e.shouldTryNextKey) rethrow;
        lastErr = e;
      } catch (e) {
        lastErr = TtsException('请求 MiniMax 失败: $e');
      }
    }
    throw lastErr ?? const TtsException('查询音色失败');
  }

  /// 拉取某一具体 voice_type 的全部音色（按 cursor 翻页）。
  Future<List<TtsVoice>> _fetchVoicesOfType(
    String baseUrl,
    String key,
    String voiceType,
  ) async {
    final kind = _voiceTypeToKind[voiceType] ?? voiceType;
    final jsonKey = _voiceJsonKeys[kind] ?? '${voiceType}_voice';
    final out = <TtsVoice>[];
    String? cursor;
    final seenCursors = <String>{};
    for (var page = 0; page < _maxVoicePages; page++) {
      final resp = await _postJson(
        '$baseUrl/v1/get_voice',
        key,
        <String, dynamic>{
          'voice_type': voiceType,
          'page_size': voicePageSize,
          if (cursor != null) 'cursor': cursor,
        },
      );
      _throwIfBaseError(resp);
      out.addAll(_parseVoiceItems(resp[jsonKey], kind));
      final hasMore = resp['has_more'] == true;
      final next = resp['next_cursor'];
      if (!hasMore || next is! String || next.isEmpty) break;
      if (!seenCursors.add(next)) break; // 游标重复：服务端异常，防止死循环
      cursor = next;
    }
    return out;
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
    _throwIfBaseError(json);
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

  /// 响应 `base_resp.status_code != 0` 时抛 [TtsException]（携带业务码）。
  static void _throwIfBaseError(Map<String, dynamic> json) {
    final base = json['base_resp'];
    final code = base is Map ? base['status_code'] : null;
    if (code != null && code != 0) {
      final msg = (base is Map ? base['status_msg'] : null) ?? '未知错误';
      throw TtsException('$msg', statusCode: code is int ? code : null);
    }
  }

  /// 解析 get_voice 响应为扁平音色列表（系统音色在前，克隆音色在后）。
  static List<TtsVoice> parseVoicesResponse(Map<String, dynamic> json) {
    final out = <TtsVoice>[];
    for (final entry in _voiceJsonKeys.entries) {
      out.addAll(_parseVoiceItems(json[entry.value], entry.key));
    }
    return out;
  }

  /// 解析 get_voice 响应里某一个列表（`system_voice` / `voice_cloning` / ...）。
  static List<TtsVoice> _parseVoiceItems(dynamic list, String type) {
    final out = <TtsVoice>[];
    if (list is! List) return out;
    for (final item in list) {
      if (item is! Map) continue;
      final id = item['voice_id'];
      if (id is! String || id.isEmpty) continue;
      final name = item['voice_name'] ?? item['voice_id'] ?? '';
      out.add(TtsVoice(voiceId: id, name: '$name', type: type));
    }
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
