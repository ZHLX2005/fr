// just_audio 的 StreamAudioSource 标了 @experimental，但 0.9.x 一直可用；
// 流式 TTS 需要它把 GrowingAudioBuffer 通过本地代理喂给播放器，边收边播。
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import 'minimax_tts_client.dart';
import 'streaming_audio_buffer.dart';
import 'tts_config.dart';

/// 音频播放出口（抽象出来便于测试与后台 isolate 复用）。
abstract class TtsAudioSink {
  /// 播放一段完整音频并等待播放完成（或被 [stop] 打断）。
  Future<void> play(Uint8List bytes, {required String format});

  /// 播放增量到达的音频流：音频块还在合成时就开始播，首包到达即出声。
  ///
  /// 默认实现退化为「收齐整段再 [play]」，方便只关心最终音频的测试替身；
  /// 真实实现（[JustAudioTtsSink]）用流式音频源边收边播。
  Future<void> playStream(Stream<List<int>> audio, {required String format}) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in audio) {
      builder.add(chunk);
    }
    await play(builder.takeBytes(), format: format);
  }

  Future<void> stop();

  Future<void> dispose();
}

/// 基于 just_audio 的播放器。
///
/// - [play]：音频字节落临时文件后播放，播完即删（非流式兜底）。
/// - [playStream]：音频块持续写入 [GrowingAudioBuffer]，通过 just_audio 的
///   [StreamAudioSource] + 本地代理以 chunked HTTP 喂给播放器，边合成边播，
///   不落盘、不等整段合成完成。
class JustAudioTtsSink implements TtsAudioSink {
  AudioPlayer? _player;
  int _seq = 0;
  Completer<void>? _activeDone;

  AudioPlayer _ensurePlayer() => _player ??= AudioPlayer();

  void _finishActive() {
    final done = _activeDone;
    _activeDone = null;
    if (done != null && !done.isCompleted) done.complete();
  }

  @override
  Future<void> play(Uint8List bytes, {required String format}) async {
    if (bytes.isEmpty) return;
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/fr_tts_${DateTime.now().microsecondsSinceEpoch}_${_seq++}.$format',
    );
    await file.writeAsBytes(bytes, flush: true);
    final player = _ensurePlayer();
    final done = Completer<void>();
    _activeDone = done;
    StreamSubscription<ProcessingState>? sub;
    try {
      await player.setFilePath(file.path);
      sub = player.processingStateStream.listen((state) {
        if (state == ProcessingState.completed && !done.isCompleted) {
          done.complete();
        }
      });
      if (player.processingState == ProcessingState.completed && !done.isCompleted) {
        done.complete();
      } else {
        unawaited(player.play().catchError((_) {
          if (!done.isCompleted) done.complete();
        }));
      }
      await done.future.timeout(
        const Duration(minutes: 5),
        onTimeout: () => player.stop(),
      );
    } finally {
      if (identical(_activeDone, done)) _activeDone = null;
      await sub?.cancel();
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // 临时文件清理失败不影响播放流程
      }
    }
  }

  @override
  Future<void> playStream(Stream<List<int>> audio, {required String format}) async {
    final player = _ensurePlayer();
    final buffer = GrowingAudioBuffer();
    final source = _GrowingStreamAudioSource(
      buffer,
      contentType: _mimeTypeFor(format),
    );
    final done = Completer<void>();
    _activeDone = done;

    Object? streamError;
    StackTrace? streamStack;
    final feed = audio.listen(
      buffer.add,
      onError: (Object e, StackTrace st) {
        streamError = e;
        streamStack = st;
        buffer.addError(e, st);
        if (!done.isCompleted) done.complete();
      },
      onDone: buffer.close,
      cancelOnError: false,
    );
    StreamSubscription<ProcessingState>? stateSub;
    try {
      stateSub = player.processingStateStream.listen((state) {
        if (state == ProcessingState.completed && !done.isCompleted) {
          done.complete();
        }
      });
      try {
        await player.setAudioSource(source);
      } catch (e) {
        // 音频流本身失败（如 MiniMax 鉴权/额度）时优先把上游错误抛出去。
        if (streamError == null) rethrow;
      }
      if (streamError == null) {
        if (player.processingState == ProcessingState.completed &&
            !done.isCompleted) {
          done.complete();
        } else if (!done.isCompleted) {
          unawaited(player.play().catchError((_) {
            if (!done.isCompleted) done.complete();
          }));
        }
        await done.future.timeout(
          const Duration(minutes: 5),
          onTimeout: () => player.stop(),
        );
      }
    } finally {
      if (identical(_activeDone, done)) _activeDone = null;
      await stateSub?.cancel();
      await feed.cancel();
      buffer.close();
    }
    if (streamError != null) {
      Error.throwWithStackTrace(streamError!, streamStack ?? StackTrace.current);
    }
  }

  static String _mimeTypeFor(String format) {
    switch (format.toLowerCase()) {
      case 'wav':
        return 'audio/wav';
      case 'm4a':
      case 'mp4':
        return 'audio/mp4';
      case 'ogg':
        return 'audio/ogg';
      case 'mp3':
      default:
        return 'audio/mpeg';
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _player?.stop();
    } catch (_) {}
    _finishActive();
  }

  @override
  Future<void> dispose() async {
    _finishActive();
    try {
      await _player?.dispose();
    } catch (_) {}
    _player = null;
  }
}

/// just_audio 流式音频源：通过本地代理返回一个「尚未结束」的 chunked 响应。
///
/// `rangeRequestsSupported: false` 让 ExoPlayer 按完整 200 响应从头顺序读取
/// （TTS 短音频不需要 seek）；[GrowingAudioBuffer.readFrom] 会在新块到达时
/// 继续吐出字节，直到合成流结束。
class _GrowingStreamAudioSource extends StreamAudioSource {
  final GrowingAudioBuffer _buffer;
  final String contentType;

  _GrowingStreamAudioSource(this._buffer, {required this.contentType});

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    return StreamAudioResponse(
      rangeRequestsSupported: false,
      sourceLength: null,
      contentLength: null,
      offset: null,
      contentType: contentType,
      stream: _buffer.readFrom(0),
    );
  }
}

class _SpeechItem {
  final String text;
  final TtsConfig config;

  _SpeechItem(this.text, this.config);
}

/// 回复语音播报队列：句子按到达顺序排队，逐句调 MiniMax **流式合成**并
/// 边合成边播放（首包音频到达即出声）。
///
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

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    final gen = _generation;
    try {
      while (gen == _generation && _nextPlay < _items.length) {
        final item = _items[_nextPlay++];
        _setSpeaking(true);
        try {
          final stream = _client.synthesizeStream(item.text, item.config);
          await _sink.playStream(stream, format: 'mp3');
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
