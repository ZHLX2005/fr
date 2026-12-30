// just_audio 的 StreamAudioSource 标了 @experimental，但 0.9.x 一直可用；
// 流式 TTS 需要它把 GrowingAudioBuffer 通过本地代理喂给播放器，边收边播。
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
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

/// [JustAudioTtsSink] 驱动 just_audio 播放器所需的最小能力集。
///
/// [AudioPlayer] 通过 [_JustAudioPlayerAdapter] 满足它；单测可注入假播放器，
/// 模拟「上一段播完后状态流里还留着 completed」这类真实设备上的时序。
abstract class TtsAudioPlayer {
  Stream<ProcessingState> get processingStateStream;
  ProcessingState get processingState;
  Future<void> setFilePath(String path);
  Future<void> setAudioSource(AudioSource source, {bool preload});
  Future<void> play();

  /// 清掉 just_audio 的 `playing` 标志（它播完后仍保持 true，不随 completed 复位）。
  Future<void> pause();
  Future<void> stop();
  Future<void> dispose();
}

class _JustAudioPlayerAdapter implements TtsAudioPlayer {
  final AudioPlayer _player = AudioPlayer();

  @override
  Stream<ProcessingState> get processingStateStream =>
      _player.processingStateStream;

  @override
  ProcessingState get processingState => _player.processingState;

  @override
  Future<void> setFilePath(String path) async {
    await _player.setFilePath(path);
  }

  @override
  Future<void> setAudioSource(AudioSource source, {bool preload = true}) async {
    await _player.setAudioSource(source, preload: preload);
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();
}

/// 起播前把 just_audio 的 `playing` 标志复位成 false。
///
/// 为什么必须做（第 4 轮反馈「只能读取第一句话」的根因）：
///  - `AudioPlayer.play()` 会让 Dart 侧的 `playing` 一直保持 true，直到显式
///    `pause()` / `stop()`；一段播完进入 `completed` 后它**不会**自动变回 false。
///  - 下一段 `setAudioSource` → `load()` 时，原生 `load()` 先 `player.stop()`
///    把 playWhenReady 置 false（ExoPlayer 停播），但 Dart 侧 `playing` 仍是 true。
///  - 随后 `player.play()` 命中 just_audio 的 `if (playing) return;` 直接空返回，
///    不会向原生发 play 请求：第二句起永远停在「已加载、未播放」，直到 5 分钟
///    超时被停掉——用户听到的就是「只读第一句」。
///
/// 每段起播前先 `pause()`（只有 playing 为 true 时才真的向原生发 pause），把两边
/// 状态都复位，后面的 `play()` 才会重新下发播放请求。
Future<void> _resetPlayingFlag(TtsAudioPlayer player) async {
  try {
    await player.pause();
  } catch (e) {
    debugPrint('[tts-sink] pause before load failed: $e');
  }
}

/// 把 just_audio 的 processingState 事件筛成「本次播放真正结束」信号。
///
/// just_audio 的 `processingStateStream` 是 BehaviorSubject：每次 listen 都会
/// 立刻重放上一次的状态。上一段播完后重放出来的就是 `completed`——如果直接
/// 拿它当本次播放的结束信号，新音频还没开始就被判「播完」：合成流被取消、
/// 缓冲被 close，结果就是后续每次朗读只播开头一点（或干脆不出声）。
///
/// 所以本次播放必须先观察到 active 状态（loading / buffering / ready）才算
/// 「armed」，此前收到的 completed 一律当成上一段残留的旧状态忽略。
class PlaybackCompletionGate {
  bool _armed = false;

  /// 本次播放是否已经进入活跃阶段（此后收到的 completed 才算真正结束）。
  bool get armed => _armed;

  /// 喂入一个状态事件；返回 true 表示这是本次播放的结束。
  bool handle(ProcessingState state) {
    if (state == ProcessingState.completed) return _armed;
    if (state == ProcessingState.loading ||
        state == ProcessingState.buffering ||
        state == ProcessingState.ready) {
      _armed = true;
    }
    return false;
  }
}

/// 基于 just_audio 的播放器。
///
/// - [play]：音频字节落临时文件后播放，播完即删（非流式兜底）。
/// - [playStream]：音频块持续写入 [GrowingAudioBuffer]，通过 just_audio 的
///   [StreamAudioSource] + 本地代理以 chunked HTTP 喂给播放器，边合成边播，
///   不落盘、不等整段合成完成。
///
/// 所有播放任务在同一个播放器上串行执行（[_runExclusive]）；[stop] 会立刻
/// 打断正在播的那一段并作废还没开始的排队任务。
class JustAudioTtsSink implements TtsAudioSink {
  final TtsAudioPlayer Function() _createPlayer;

  TtsAudioPlayer? _player;
  int _seq = 0;

  /// 操作号：每次 play / playStream / stop 自增，排队中的旧任务发现被顶掉
  /// 就直接作废，不会再启动播放。
  int _op = 0;

  /// 当前正在播的那一段的结束信号（[stop] 用它立刻打断等待）。
  Completer<void>? _activeDone;

  /// 单播放器串行队列：上一次播放真正收尾后才开始下一次。
  Future<void> _tail = Future<void>.value();

  JustAudioTtsSink({TtsAudioPlayer Function()? createPlayer})
      : _createPlayer = createPlayer ?? (() => _JustAudioPlayerAdapter());

  TtsAudioPlayer _ensurePlayer() => _player ??= _createPlayer();

  void _finishActive() {
    final done = _activeDone;
    _activeDone = null;
    if (done != null && !done.isCompleted) done.complete();
  }

  /// 把一次播放排进串行队列；返回的 Future 在该次播放结束（或被 [stop]
  /// 打断 / 被更新的请求作废）时完成。
  Future<void> _runExclusive(Future<void> Function(int op) task) {
    final op = ++_op;
    // 新请求顶掉上一段：上一段还没播完的立刻收尾（串行队列保证此时最多
    // 只有一段在播）。
    _finishActive();
    final run = _tail.then((_) async {
      if (op != _op) return; // 排队期间被 stop / 更新的播放顶掉了
      await task(op);
    });
    _tail = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  @override
  Future<void> play(Uint8List bytes, {required String format}) {
    if (bytes.isEmpty) return Future<void>.value();
    return _runExclusive((op) async {
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/fr_tts_${DateTime.now().microsecondsSinceEpoch}_${_seq++}.$format',
      );
      await file.writeAsBytes(bytes, flush: true);
      try {
        await _playFile(file, op);
      } finally {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {
          // 临时文件清理失败不影响播放流程
        }
      }
    });
  }

  Future<void> _playFile(File file, int op) async {
    final player = _ensurePlayer();
    final gate = PlaybackCompletionGate();
    final done = Completer<void>();
    _activeDone = done;

    Object? playbackError;
    StackTrace? playbackStack;
    StreamSubscription<ProcessingState>? stateSub;
    try {
      try {
        await _resetPlayingFlag(player);
        await player.setFilePath(file.path);
      } catch (e, st) {
        playbackError = e;
        playbackStack = st;
      }
      // op 变了 = 等待期间被 stop / 更新的请求顶掉，不要再起播。
      if (playbackError == null && op == _op) {
        stateSub = player.processingStateStream.listen((state) {
          if (gate.handle(state) && !done.isCompleted) done.complete();
        });
        if (gate.handle(player.processingState) && !done.isCompleted) {
          done.complete();
        } else if (!done.isCompleted) {
          debugPrint(
              '[tts-sink] op=$op play file (state=${player.processingState})');
          unawaited(player.play().catchError((Object e, StackTrace st) {
            playbackError ??= e;
            playbackStack ??= st;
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
    }
    if (playbackError != null) {
      Error.throwWithStackTrace(
        playbackError!,
        playbackStack ?? StackTrace.current,
      );
    }
  }

  @override
  Future<void> playStream(Stream<List<int>> audio, {required String format}) {
    return _runExclusive((op) async {
      final player = _ensurePlayer();
      final buffer = GrowingAudioBuffer();
      final source = _GrowingStreamAudioSource(
        buffer,
        contentType: _mimeTypeFor(format),
      );
      final gate = PlaybackCompletionGate();
      final done = Completer<void>();
      _activeDone = done;

      Object? streamError;
      StackTrace? streamStack;
      final feed = audio.listen(
        buffer.add,
        onError: (Object e, StackTrace st) {
          streamError ??= e;
          streamStack ??= st;
          buffer.addError(e, st);
          if (!done.isCompleted) done.complete();
        },
        onDone: buffer.close,
        cancelOnError: false,
      );

      StreamSubscription<ProcessingState>? stateSub;
      try {
        // 先把上一段播完后残留的 playing=true 复位成 false，否则下面的
        // play() 会被 just_audio 直接空返回（见 _resetPlayingFlag）。
        await _resetPlayingFlag(player);
        if (op != _op) return; // pause 期间被 stop / 更新的请求顶掉了

        // 等新 source 装好（playlist 换源 + 播放器开始缓冲/ready）；期间上游
        // 出错就直接结束等待。注意不能再像旧实现那样在换 source 之前监听
        // processingStateStream——那个流会重放上一段残留的 completed。
        final loadFuture = player.setAudioSource(source).then<void>(
          (_) {},
          onError: (Object e, StackTrace st) {
            streamError ??= e;
            streamStack ??= st;
            if (!done.isCompleted) done.complete();
          },
        );
        await Future.any<void>([loadFuture, done.future]);

        // op 变了 = 等待期间被 stop / 更新的请求顶掉，不要再起播。
        if (streamError == null && op == _op) {
          stateSub = player.processingStateStream.listen((state) {
            if (gate.handle(state) && !done.isCompleted) done.complete();
          });
          if (gate.handle(player.processingState) && !done.isCompleted) {
            done.complete();
          } else if (!done.isCompleted) {
            debugPrint(
                '[tts-sink] op=$op play (state=${player.processingState})');
            unawaited(player.play().catchError((Object e, StackTrace st) {
              streamError ??= e;
              streamStack ??= st;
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
      debugPrint(
          '[tts-sink] op=$op done state=${player.processingState} bytes=${buffer.length}');
      if (streamError != null) {
        Error.throwWithStackTrace(
          streamError!,
          streamStack ?? StackTrace.current,
        );
      }
    });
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
    // 作废还没开始的排队任务 + 打断正在播的那一段。
    _op++;
    _finishActive();
    try {
      await _player?.stop();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    _op++;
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
///
/// 不支持 Range 时响应是整段 200（从偏移 0 开始），所以这里始终 `readFrom(0)`：
/// 即使客户端带了 `Range: bytes=N-`，按 HTTP 语义 200 响应仍是从头的完整
/// 内容，由客户端自己跳过前 N 字节。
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
///  - [stop] 可随时打断（客户端发新消息 / 用户点停止），并等被打断的那一段
///    真正收尾后才允许下一段开始（同一个播放器不能并发换 source）
///  - 这是全局单例式服务（挂在 provider 上，不随页面销毁），所以退出聊天页
///    仍会把当前回复播完；配合后台前台服务可在退出 App 后继续播报
class VoiceSpeechPlayer {
  final MiniMaxTtsClient _client;
  final TtsAudioSink _sink;
  final void Function(Object error)? onError;
  final void Function(bool speaking)? onSpeakingChanged;

  final List<_SpeechItem> _items = [];
  int _nextPlay = 0;

  /// 代际：每次 [stop] 自增；旧代的 drain 循环发现代际变了就退出，
  /// 且不再改 speaking 状态。
  int _generation = 0;

  /// 正在驱动队列的是哪一代（null = 当前没有 drain 在跑）。
  int? _drainingGen;

  /// 当前 `_sink.playStream` / `_sink.play` 的 Future（[stop] 时等它收尾）。
  Future<void>? _activePlay;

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
    _kick();
  }

  /// 等待队列（包括合成与播放）全部结束；[stop] 打断后也会返回。
  Future<void> flush() async {
    while (_drainingGen != null) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// 打断当前播报并清空队列；返回时被打断的那一段已经收尾，可以安全开始
  /// 下一段。
  Future<void> stop() async {
    _generation++;
    _items.clear();
    _nextPlay = 0;
    _setSpeaking(false);
    final active = _activePlay;
    await _sink.stop();
    if (active != null) {
      try {
        await active;
      } catch (_) {
        // 被打断的播放以错误结束也不影响停止
      }
    }
    _drainingGen = null;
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

  /// 确保当前代有一个 drain 在跑（同代只会有一个，不会并发驱动同一个播放器）。
  void _kick() {
    if (_drainingGen == _generation) return;
    unawaited(_drain(_generation));
  }

  Future<void> _drain(int gen) async {
    if (_drainingGen == gen) return;
    _drainingGen = gen;
    try {
      while (gen == _generation && _nextPlay < _items.length) {
        final item = _items[_nextPlay++];
        _setSpeaking(true);
        Future<void>? playFuture;
        try {
          final stream = _client.synthesizeStream(item.text, item.config);
          playFuture = _sink.playStream(stream, format: 'mp3');
          _activePlay = playFuture;
          await playFuture;
        } catch (e) {
          if (gen == _generation) onError?.call(e);
        } finally {
          if (identical(_activePlay, playFuture)) _activePlay = null;
        }
      }
    } finally {
      if (_drainingGen == gen) _drainingGen = null;
      if (gen == _generation && _nextPlay >= _items.length) {
        _setSpeaking(false);
      }
    }
  }
}
