import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import 'minimax_tts_client.dart';
import 'tts_config.dart';

/// 音频播放出口（抽象出来便于测试与后台 isolate 复用）。
abstract class TtsAudioSink {
  /// 播放一段音频并等待播放完成（或被 [stop] 打断）。
  Future<void> play(Uint8List bytes, {required String format});

  Future<void> stop();

  Future<void> dispose();
}

/// 基于 just_audio 的播放器：音频字节落临时文件后按序播放，播完即删。
class JustAudioTtsSink implements TtsAudioSink {
  AudioPlayer? _player;
  int _seq = 0;

  @override
  Future<void> play(Uint8List bytes, {required String format}) async {
    if (bytes.isEmpty) return;
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/fr_tts_${DateTime.now().microsecondsSinceEpoch}_${_seq++}.$format',
    );
    await file.writeAsBytes(bytes, flush: true);
    final player = _player ??= AudioPlayer();
    StreamSubscription<ProcessingState>? sub;
    try {
      await player.setFilePath(file.path);
      final done = Completer<void>();
      sub = player.processingStateStream.listen((state) {
        if (state == ProcessingState.completed && !done.isCompleted) {
          done.complete();
        }
      });
      if (player.processingState == ProcessingState.completed && !done.isCompleted) {
        done.complete();
      } else {
        // just_audio 的 play() 会挂到播放结束/被打断；这里只等状态流，
        // 保证一句播完再接下一句（超时兜底避免异常状态卡死队列）。
        unawaited(player.play().catchError((_) {}));
      }
      await done.future.timeout(
        const Duration(minutes: 5),
        onTimeout: () => player.stop(),
      );
    } finally {
      await sub?.cancel();
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // 临时文件清理失败不影响播放流程
      }
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _player?.stop();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    try {
      await _player?.dispose();
    } catch (_) {}
    _player = null;
  }
}

class _SpeechItem {
  final String text;
  final TtsConfig config;

  _SpeechItem(this.text, this.config);
}

/// 回复语音播报队列：句子按到达顺序排队，逐句调 MiniMax 合成并按顺序播放。
///
///  - 预合成深度 1：当前句播放的同时就合成下一句，SSE 文本边到边朗读
///  - 每次合成使用句子入队时绑定的 [TtsConfig] 快照（配置靠参数/ctx 传递）
///  - [stop] 可随时打断（客户端发新消息 / 用户点停止）
///  - 这是全局单例式服务（挂在 provider 上，不随页面销毁），所以退出聊天页
///    仍会把当前回复播完；配合后台前台服务可在退出 App 后继续播报
class VoiceSpeechPlayer {
  final MiniMaxTtsClient _client;
  final TtsAudioSink _sink;
  final void Function(Object error)? onError;
  final void Function(bool speaking)? onSpeakingChanged;

  final List<_SpeechItem> _items = [];
  final Map<int, Future<TtsAudio?>> _synthFutures = {};
  int _nextPlay = 0;
  int _generation = 0;
  bool _draining = false;
  bool _speaking = false;

  VoiceSpeechPlayer({
    required MiniMaxTtsClient client,
    TtsAudioSink? sink,
    this.onError,
    this.onSpeakingChanged,
  })  : _client = client,
        _sink = sink ?? JustAudioTtsSink();

  bool get isSpeaking => _speaking;

  /// 句子入队。配置不可合成时直接忽略（静默降级为纯文本聊天）。
  void enqueue(String sentence, TtsConfig config) {
    final text = sentence.trim();
    if (text.isEmpty || !config.canSynthesize) return;
    _items.add(_SpeechItem(text, config));
    unawaited(_drain());
  }

  /// 等待队列（包括合成与播放）全部结束。
  Future<void> flush() async {
    while (_draining || _nextPlay < _items.length) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// 打断当前播报并清空队列（下一次入队重新开始）。
  Future<void> stop() async {
    _generation++;
    _items.clear();
    _synthFutures.clear();
    _nextPlay = 0;
    _draining = false;
    _setSpeaking(false);
    await _sink.stop();
  }

  Future<void> dispose() async {
    await stop();
    await _sink.dispose();
  }

  void _setSpeaking(bool value) {
    if (_speaking == value) return;
    _speaking = value;
    onSpeakingChanged?.call(value);
  }

  void _schedulePrefetch(int gen) {
    // 当前待播句 + 提前 1 句预合成（不无限并发，避免长回复打爆 TTS 接口）
    final maxIdx = math.min(_items.length - 1, _nextPlay + 1);
    for (var i = _nextPlay; i <= maxIdx && i < _items.length; i++) {
      if (_synthFutures.containsKey(i)) continue;
      final item = _items[i];
      _synthFutures[i] = _client
          .synthesize(item.text, item.config)
          .then<TtsAudio?>((a) => a)
          .catchError((Object e) {
        if (gen == _generation) {
          onError?.call(e);
        }
        return null;
      });
    }
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    final gen = _generation;
    try {
      while (gen == _generation && _nextPlay < _items.length) {
        _schedulePrefetch(gen);
        final idx = _nextPlay++;
        _schedulePrefetch(gen); // 当前句开始合成的同时，把下一句也排上
        TtsAudio? audio;
        try {
          audio = await _synthFutures[idx];
        } catch (_) {
          audio = null;
        }
        if (gen != _generation) break;
        if (audio == null) continue;
        _setSpeaking(true);
        try {
          await _sink.play(audio.bytes, format: audio.format);
        } catch (e) {
          if (gen == _generation) onError?.call(e);
        }
      }
    } finally {
      if (gen == _generation) {
        _draining = false;
        if (_nextPlay >= _items.length) {
          _setSpeaking(false);
        } else {
          unawaited(_drain());
        }
      }
    }
  }
}
