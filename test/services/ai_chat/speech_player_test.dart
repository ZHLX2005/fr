// StreamAudioSource / StreamAudioResponse 在 just_audio 里标了 @experimental。
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/minimax_tts_client.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/speech_player.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/tts_config.dart';
import 'package:xiaodouzi_fr/services/ai_chat/voice_chat_pipeline.dart';

const _tts = TtsConfig(enabled: true, voiceId: 'v1', apiKey: 'k');

Future<void> _pump() => Future<void>.delayed(const Duration(milliseconds: 10));

/// 模拟 just_audio.AudioPlayer 在真机上的关键时序（严格对照 just_audio 0.9.46
/// 的 Dart 实现与 Android 原生 AudioPlayer.java）：
///  - processingStateStream 是 BehaviorSubject：listen 时立刻重放上一次状态；
///  - 上一段播完后状态停在 completed，且 playing 仍为 true（just_audio 文档：
///    playing 要等到 pause()/stop() 才变 false）；
///  - play() 在 playing 已为 true 时直接 return，不会向原生发 play 请求；
///  - 换 source 时原生 load() 先 player.stop() 把 playWhenReady 置 false，
///    但 Dart 侧 playing 不受影响（仍可能是 true）；
///  - stop() 不广播新状态（processingState 保持原值）；
///  - 只有本次音频流真正读完 + 已请求播放才会 completed。
class _FakePlayer implements TtsAudioPlayer {
  _FakePlayer({ProcessingState initial = ProcessingState.completed})
      : _state = initial;

  final StreamController<ProcessingState> _ctrl =
      StreamController<ProcessingState>.broadcast();
  ProcessingState _state;

  /// just_audio Dart 侧的 `playing`：play() 置 true，播完 completed 后保持 true，
  /// 只有 pause()/stop() 才清零。
  bool playing = false;
  bool playWhenReady = false;
  bool _fileSource = false;
  bool _ready = false;
  bool _sourceDone = false;
  bool _reportedCompleted = false;

  /// 下一次 setAudioSource 时抛出这个错误（模拟播放器/代理失败）。
  Object? nextSourceError;

  int setAudioSourceCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  int completedEmits = 0;
  final List<int> consumed = [];
  StreamSubscription<List<int>>? _sourceSub;

  /// 记录每次 source.request() 返回的响应（用于断言长度 / Range 语义）。
  final List<StreamAudioResponse> responses = [];
  StreamAudioSource? lastSource;

  @override
  ProcessingState get processingState => _state;

  @override
  Stream<ProcessingState> get processingStateStream =>
      Stream<ProcessingState>.multi((sink) {
        sink.add(_state); // 重放上一次状态（可能正是上一段残留的 completed）
        final sub = _ctrl.stream.listen(sink.add, onDone: sink.close);
        sink.onCancel = sub.cancel;
      });

  void _emit(ProcessingState s) {
    _state = s;
    if (!_ctrl.isClosed) _ctrl.add(s);
  }

  void _emitCompletedIfDone() {
    if (!playWhenReady || _reportedCompleted || !_sourceDone) return;
    _reportedCompleted = true;
    completedEmits++;
    _emit(ProcessingState.completed);
  }

  @override
  Future<void> setAudioSource(AudioSource source, {bool preload = true}) async {
    setAudioSourceCalls++;
    // 原生 load() 第一步 Player.stop()：ExoPlayer 的 playWhenReady 被置 false；
    // Dart 侧 playing 不跟着变（仍可能是上一段留下的 true）。
    playWhenReady = false;
    await _sourceSub?.cancel();
    _sourceSub = null;
    _fileSource = false;
    _ready = false;
    _sourceDone = false;
    _reportedCompleted = false;
    _emit(ProcessingState.idle);
    if (nextSourceError != null) {
      final err = nextSourceError!;
      nextSourceError = null;
      throw err;
    }
    _emit(ProcessingState.loading);
    if (source is StreamAudioSource) {
      lastSource = source;
      final resp = await source.request();
      responses.add(resp);
      _sourceSub = resp.stream.listen(consumed.addAll, onDone: () {
        _sourceDone = true;
        _emitCompletedIfDone();
      }, onError: (Object _) {});
    }
    _ready = true;
    _emit(ProcessingState.ready);
    _emitCompletedIfDone();
  }

  @override
  Future<void> setFilePath(String path) async {
    playWhenReady = false;
    await _sourceSub?.cancel();
    _sourceSub = null;
    _fileSource = true;
    _ready = false;
    _sourceDone = true;
    _reportedCompleted = false;
    _emit(ProcessingState.idle);
    _emit(ProcessingState.loading);
    _ready = true;
    _emit(ProcessingState.ready);
  }

  @override
  Future<void> play() async {
    playCalls++;
    // 与 just_audio.AudioPlayer.play() 一致：playing 已为 true 时直接空返回，
    // 不向原生下发 play 请求（原生 playWhenReady 仍是被 load() 清掉的 false）。
    if (playing) return;
    playing = true;
    playWhenReady = true;
    if (_fileSource && _ready && !_reportedCompleted) {
      _reportedCompleted = true;
      completedEmits++;
      _emit(ProcessingState.completed);
      return;
    }
    _emitCompletedIfDone();
  }

  @override
  Future<void> pause() async {
    // 与 just_audio.AudioPlayer.pause() 一致：!playing 时直接返回。
    if (!playing) return;
    pauseCalls++;
    playing = false;
    playWhenReady = false;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    playing = false;
    playWhenReady = false;
    await _sourceSub?.cancel();
    _sourceSub = null;
    // 故意不广播状态：just_audio 的 stop 不会把 processingState 改成 idle。
  }

  @override
  Future<void> dispose() async {
    await _sourceSub?.cancel();
    await _ctrl.close();
  }
}

class _FakeTtsClient extends MiniMaxTtsClient {
  final Map<String, StreamController<Uint8List>> streams = {};
  final List<String> spoken = [];
  final List<String> cancelled = [];

  _FakeTtsClient()
      : super(client: MockClient((_) async => http.Response('{}', 200)));

  StreamController<Uint8List> streamOf(String text) =>
      streams.putIfAbsent(text, StreamController<Uint8List>.new);

  @override
  Stream<Uint8List> synthesizeStream(String text, TtsConfig config) async* {
    spoken.add(text);
    try {
      yield* streamOf(text).stream;
    } finally {
      cancelled.add(text);
    }
  }
}

/// 可按块喂音频、stop 可打断的假播放出口；记录是否发生并发播放。
class _InterruptibleSink implements TtsAudioSink {
  int active = 0;
  int maxActive = 0;
  final List<int> finishedBytes = [];
  final List<Completer<void>> _interrupters = [];

  @override
  Future<void> play(Uint8List bytes, {required String format}) async {}

  @override
  Future<void> playStream(Stream<List<int>> audio, {required String format}) async {
    active++;
    if (active > maxActive) maxActive = active;
    final bytes = <int>[];
    final finished = Completer<bool>();
    final sub = audio.listen(
      bytes.addAll,
      onDone: () {
        if (!finished.isCompleted) finished.complete(true);
      },
      onError: (Object _) {
        if (!finished.isCompleted) finished.complete(false);
      },
    );
    final interrupted = Completer<void>();
    _interrupters.add(interrupted);
    final natural = await Future.any<bool>([
      finished.future,
      interrupted.future.then((_) => false),
    ]);
    await sub.cancel();
    _interrupters.remove(interrupted);
    if (natural) finishedBytes.add(bytes.length);
    active--;
  }

  @override
  Future<void> stop() async {
    for (final c in List<Completer<void>>.of(_interrupters)) {
      if (!c.isCompleted) c.complete();
    }
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('PlaybackCompletionGate', () {
    test('状态流重放出来的上一段 completed 不算本次结束', () {
      final gate = PlaybackCompletionGate();
      expect(gate.armed, isFalse);
      expect(gate.handle(ProcessingState.completed), isFalse);
      expect(gate.handle(ProcessingState.completed), isFalse);
    });

    test('经历 loading/ready 之后的 completed 才是本次结束', () {
      final gate = PlaybackCompletionGate();
      expect(gate.handle(ProcessingState.idle), isFalse);
      expect(gate.handle(ProcessingState.loading), isFalse);
      expect(gate.armed, isTrue);
      expect(gate.handle(ProcessingState.ready), isFalse);
      expect(gate.handle(ProcessingState.completed), isTrue);
    });

    test('buffering 也算进入活跃阶段', () {
      final gate = PlaybackCompletionGate();
      expect(gate.handle(ProcessingState.buffering), isFalse);
      expect(gate.handle(ProcessingState.completed), isTrue);
    });
  });

  group('JustAudioTtsSink.playStream', () {
    test('上一段播完（状态流重放 completed）后，下一段仍完整播完', () async {
      final player = _FakePlayer(initial: ProcessingState.completed);
      final sink = JustAudioTtsSink(createPlayer: () => player);

      // 第一段：正常播完
      final first = StreamController<List<int>>();
      final firstFuture = sink.playStream(first.stream, format: 'mp3');
      await _pump();
      first.add([1, 2, 3]);
      await _pump();
      await first.close();
      await firstFuture.timeout(const Duration(seconds: 1));
      expect(player.completedEmits, 1);
      expect(player.consumed, [1, 2, 3]);
      expect(player.processingState, ProcessingState.completed);

      // 第二段：此时状态流里还留着上一段的 completed。必须等上游 close、
      // 所有分块都被消费完才返回，不能被旧状态提前判「播完」。
      player.consumed.clear();
      final second = StreamController<List<int>>();
      var finished = false;
      final secondFuture = sink
          .playStream(second.stream, format: 'mp3')
          .whenComplete(() => finished = true);
      await _pump();
      second.add([4, 5]);
      await _pump();
      second.add([6]);
      await _pump();
      expect(finished, isFalse, reason: '还没播完就被旧 completed 状态提前结束了');
      await second.close();
      await secondFuture.timeout(const Duration(seconds: 1));
      expect(player.consumed, [4, 5, 6]);
      expect(player.completedEmits, 2);
    });

    test('连续多段（多句）依次播完，每段都消费完整字节', () async {
      final player = _FakePlayer(initial: ProcessingState.idle);
      final sink = JustAudioTtsSink(createPlayer: () => player);
      for (final chunk in [
        [1, 2],
        [3],
        [4, 5, 6],
      ]) {
        player.consumed.clear();
        final ctrl = StreamController<List<int>>();
        final fut = sink.playStream(ctrl.stream, format: 'mp3');
        await _pump();
        ctrl.add(chunk);
        await ctrl.close();
        await fut.timeout(const Duration(seconds: 1));
        expect(player.consumed, chunk);
      }
      expect(player.completedEmits, 3);
    });

    test('第一句播完后 playing 残留 true：第二句必须先复位 playing 才能真正起播', () async {
      final player = _FakePlayer(initial: ProcessingState.completed);
      final sink = JustAudioTtsSink(createPlayer: () => player);

      final c1 = StreamController<List<int>>();
      final f1 = sink.playStream(c1.stream, format: 'mp3');
      await _pump();
      c1.add([1, 2]);
      await c1.close();
      await f1.timeout(const Duration(seconds: 1));
      // just_audio 的 playing 播完后不会自动变 false（要靠 pause/stop）。
      expect(player.playing, isTrue);

      player.consumed.clear();
      final c2 = StreamController<List<int>>();
      final f2 = sink.playStream(c2.stream, format: 'mp3');
      await _pump();
      c2.add([3, 4, 5]);
      await c2.close();
      await f2.timeout(
        const Duration(seconds: 1),
        onTimeout: () => fail('第二句没有起播：playing 残留 true 时 play() 被 just_audio 空返回'),
      );
      expect(player.consumed, [3, 4, 5]);
      expect(player.completedEmits, 2);
      expect(player.pauseCalls, 1, reason: '起播前必须显式 pause() 复位 playing');
    });

    test('连续三句走真实 sink（假播放器）：每句都完整播完，不会只播第一句', () async {
      final player = _FakePlayer(initial: ProcessingState.idle);
      final sink = JustAudioTtsSink(createPlayer: () => player);
      final tts = _FakeTtsClient();
      final speech = VoiceSpeechPlayer(client: tts, sink: sink);

      speech.enqueue('第一句。', _tts);
      speech.enqueue('第二句。', _tts);
      speech.enqueue('第三句。', _tts);
      tts.streamOf('第一句。').add(Uint8List.fromList([1, 1]));
      await tts.streamOf('第一句。').close();
      tts.streamOf('第二句。').add(Uint8List.fromList([2, 2]));
      await tts.streamOf('第二句。').close();
      tts.streamOf('第三句。').add(Uint8List.fromList([3, 3]));
      await tts.streamOf('第三句。').close();
      await speech.flush().timeout(
            const Duration(seconds: 2),
            onTimeout: () => fail('三句没有依次播完'),
          );
      expect(tts.spoken, ['第一句。', '第二句。', '第三句。']);
      expect(player.consumed, [1, 1, 2, 2, 3, 3]);
      expect(player.completedEmits, 3);
      expect(speech.isSpeaking, isFalse);
    });

    test('整句合成结束后才应答，并给出精确的 contentLength / sourceLength', () async {
      final player = _FakePlayer(initial: ProcessingState.idle);
      final sink = JustAudioTtsSink(createPlayer: () => player);
      final c = StreamController<List<int>>();
      final fut = sink.playStream(c.stream, format: 'mp3');
      await _pump();
      c.add([1, 2, 3]);
      await _pump();
      // 合成流还没结束：总长未知，不能应答（未知总长会让 media3 走 IndexSeeker，
      // 播到末尾后反复重载、永远不到 completed——第 4 轮真机复现的根因）。
      expect(player.responses, isEmpty, reason: '合成未结束前不应给播放器响应');

      await c.close();
      await fut.timeout(const Duration(seconds: 1));
      expect(player.responses, hasLength(1));
      final resp = player.responses.single;
      expect(resp.sourceLength, 3);
      expect(resp.contentLength, 3);
      expect(resp.offset, 0);
      expect(resp.rangeRequestsSupported, isTrue);
      expect(player.consumed, [1, 2, 3]);
    });

    test('Range 续读（bytes=621-）只回该偏移之后的一段，不会从头再吐整段', () async {
      final player = _FakePlayer(initial: ProcessingState.idle);
      final sink = JustAudioTtsSink(createPlayer: () => player);
      final bytes = List<int>.generate(1000, (i) => i & 0xFF);
      final c = StreamController<List<int>>();
      final fut = sink.playStream(c.stream, format: 'mp3');
      await _pump();
      c.add(bytes.sublist(0, 600));
      c.add(bytes.sublist(600));
      await c.close();
      await fut.timeout(const Duration(seconds: 1));

      // 模拟 media3 末尾发出的 Range: bytes=621-
      final src = player.lastSource!;
      final resp = await src.request(621, null);
      expect(resp.offset, 621);
      expect(resp.contentLength, 1000 - 621);
      expect(resp.sourceLength, 1000);
      final got = <int>[];
      await for (final chunk in resp.stream) {
        got.addAll(chunk);
      }
      expect(got, bytes.sublist(621));

      // 带 end 的半开区间同样精确
      final mid = await src.request(10, 20);
      expect(mid.offset, 10);
      expect(mid.contentLength, 10);
      final midBytes = <int>[];
      await for (final chunk in mid.stream) {
        midBytes.addAll(chunk);
      }
      expect(midBytes, bytes.sublist(10, 20));
    });

    test('上游合成流报错时抛出原始错误', () async {
      final player = _FakePlayer(initial: ProcessingState.idle);
      final sink = JustAudioTtsSink(createPlayer: () => player);
      final ctrl = StreamController<List<int>>();
      final fut = sink.playStream(ctrl.stream, format: 'mp3');
      await _pump();
      ctrl.addError(StateError('tts boom'));
      await expectLater(
        fut.timeout(const Duration(seconds: 1)),
        throwsA(isA<StateError>()),
      );
      await ctrl.close();
    });

    test('播放器换 source 失败时把错误抛出来（不静默吞掉）', () async {
      final player = _FakePlayer(initial: ProcessingState.idle)
        ..nextSourceError = StateError('player boom');
      final sink = JustAudioTtsSink(createPlayer: () => player);
      await expectLater(
        sink.playStream(const Stream<List<int>>.empty(), format: 'mp3')
            .timeout(const Duration(seconds: 1)),
        throwsA(isA<StateError>()),
      );
    });

    test('stop 打断当前插播，并作废排队中的下一次播放', () async {
      final player = _FakePlayer(initial: ProcessingState.idle);
      final sink = JustAudioTtsSink(createPlayer: () => player);
      final c1 = StreamController<List<int>>();
      final f1 = sink.playStream(c1.stream, format: 'mp3');
      await _pump();
      c1.add([1]);
      await _pump();

      // 整句还没合成完（source 在等 buffer.done），此时第二段已经在排队。
      final c2 = StreamController<List<int>>();
      final f2 = sink.playStream(c2.stream, format: 'mp3');
      await sink.stop();
      await f1.timeout(const Duration(seconds: 1));
      await f2.timeout(const Duration(seconds: 1));
      expect(player.setAudioSourceCalls, 1, reason: '排队中的第二段应被 stop 作废');
      expect(player.playCalls, 0, reason: '合成没结束就被打断，不应再起播');
      expect(player.stopCalls, 1);
      await c1.close();
      // c2 从未被监听（任务被作废），close 的 Future 不会完成，不能 await。
      unawaited(c2.close());
    });

    test('stop 之后的新播放不受残留 completed 影响', () async {
      final player = _FakePlayer(initial: ProcessingState.completed);
      final sink = JustAudioTtsSink(createPlayer: () => player);
      final c = StreamController<List<int>>();
      final fut = sink.playStream(c.stream, format: 'mp3');
      await _pump();
      c.add([7, 8, 9]);
      await _pump();
      await sink.stop();
      await fut.timeout(const Duration(seconds: 1));

      player.consumed.clear();
      final c2 = StreamController<List<int>>();
      final fut2 = sink.playStream(c2.stream, format: 'mp3');
      await _pump();
      c2.add([1, 2]);
      await _pump();
      await c2.close();
      await fut2.timeout(const Duration(seconds: 1));
      expect(player.consumed, [1, 2]);
      await c.close();
    });
  });

  group('VoiceSpeechPlayer 队列', () {
    test('stop 后立刻入队下一句：不并发驱动播放器，新一句完整播完', () async {
      final tts = _FakeTtsClient();
      final sink = _InterruptibleSink();
      final player = VoiceSpeechPlayer(client: tts, sink: sink);

      player.enqueue('第一句。', _tts);
      tts.streamOf('第一句。').add(Uint8List.fromList([1, 2]));
      await _pump();
      expect(sink.active, 1);

      await player.stop(); // 打断第一句（第一句合成流还没结束）
      expect(sink.active, 0, reason: 'stop 返回时上一段播放已经收尾');
      expect(player.isSpeaking, isFalse);

      player.enqueue('第二句。', _tts);
      await _pump();
      expect(sink.active, 1);
      tts.streamOf('第二句。').add(Uint8List.fromList([4, 5, 6]));
      await tts.streamOf('第二句。').close();
      await player.flush().timeout(const Duration(seconds: 1));

      expect(sink.maxActive, 1);
      expect(sink.finishedBytes, [3]);
      expect(player.isSpeaking, isFalse);
      await tts.streamOf('第一句。').close();
    });

    test('下一句在当前句播放期间就提前开始合成（预取，避免句间空档）', () async {
      final tts = _FakeTtsClient();
      final sink = _InterruptibleSink();
      final player = VoiceSpeechPlayer(client: tts, sink: sink);

      player.enqueue('第一句。', _tts);
      player.enqueue('第二句。', _tts);
      await _pump();
      expect(
        tts.spoken,
        ['第一句。', '第二句。'],
        reason: '第二句应在第一句播放期间就开始预取合成',
      );

      tts.streamOf('第一句。').add(Uint8List.fromList([1, 2]));
      await tts.streamOf('第一句。').close();
      await _pump();
      tts.streamOf('第二句。').add(Uint8List.fromList([3, 4, 5]));
      await tts.streamOf('第二句。').close();
      await player.flush().timeout(const Duration(seconds: 1));

      expect(sink.maxActive, 1);
      expect(sink.finishedBytes, [2, 3]);
    });

    test('stop 会取消预取中的合成流（不留后台合成）', () async {
      final tts = _FakeTtsClient();
      final sink = _InterruptibleSink();
      final player = VoiceSpeechPlayer(client: tts, sink: sink);
      player.enqueue('第一句。', _tts);
      player.enqueue('第二句。', _tts);
      await _pump();
      expect(tts.spoken, ['第一句。', '第二句。']);

      await player.stop();
      await _pump();
      expect(tts.cancelled.toSet(), {'第一句。', '第二句。'});
      await tts.streamOf('第一句。').close();
      await tts.streamOf('第二句。').close();
    });

    test('stop 后 flush 立即返回', () async {
      final tts = _FakeTtsClient();
      final sink = _InterruptibleSink();
      final player = VoiceSpeechPlayer(client: tts, sink: sink);
      player.enqueue('第一句。', _tts);
      await _pump();
      final flushing = player.flush();
      await player.stop();
      await flushing.timeout(const Duration(seconds: 1));
      expect(player.isSpeaking, isFalse);
      await tts.streamOf('第一句。').close();
    });
  });

  group('VoiceChatPipeline.speak', () {
    test('旧 speak 被新的顶掉后不再发 speaking:false', () async {
      final tts = _FakeTtsClient();
      final sink = _InterruptibleSink();
      final events = <Map<String, dynamic>>[];
      final pipeline = VoiceChatPipeline(
        onEvent: events.add,
        ttsClient: tts,
        speechPlayer: VoiceSpeechPlayer(client: tts, sink: sink),
      );

      final first = pipeline.speak('第一句。', _tts);
      await _pump();
      final second = pipeline.speak('第二句。', _tts);
      await _pump();

      tts.streamOf('第二句。').add(Uint8List.fromList([1, 2, 3]));
      await tts.streamOf('第二句。').close();
      await Future.wait([first, second]).timeout(const Duration(seconds: 2));

      final speaking = events
          .where((e) => e['type'] == 'speaking')
          .map((e) => e['speaking'])
          .toList();
      expect(speaking, [true, true, false]);
      expect(sink.finishedBytes, [3]);
      await tts.streamOf('第一句。').close();
    });
  });
}
