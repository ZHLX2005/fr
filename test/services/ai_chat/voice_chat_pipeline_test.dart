import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/minimax_tts_client.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/speech_player.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/tts_config.dart';
import 'package:xiaodouzi_fr/services/ai_chat/voice_chat_pipeline.dart';
import 'package:xiaodouzi_fr/services/ai_chat/voice_chat_request.dart';

import 'package:xiaodouzi_fr/api/goframe/ai/voice_chat_models.dart';

class _FakeTtsClient extends MiniMaxTtsClient {
  final List<String> spoken = [];
  final Duration delay;
  Object? failWith;

  /// 自定义每句产出的流式音频块（默认 [1,2,3] 一块）。
  Stream<Uint8List> Function(String text)? streamFor;

  _FakeTtsClient({this.delay = Duration.zero})
      : super(client: MockClient((_) async => http.Response('{}', 200)));

  @override
  Future<TtsAudio> synthesize(String text, TtsConfig config) async {
    if (delay != Duration.zero) await Future<void>.delayed(delay);
    if (failWith != null) throw failWith!;
    spoken.add(text);
    return TtsAudio(
      bytes: Uint8List.fromList([1, 2, 3]),
      format: 'mp3',
      usedKeyType: 'tokenPlan',
    );
  }

  @override
  Stream<Uint8List> synthesizeStream(String text, TtsConfig config) async* {
    if (streamFor != null) {
      spoken.add(text);
      yield* streamFor!(text);
      return;
    }
    if (delay != Duration.zero) await Future<void>.delayed(delay);
    if (failWith != null) throw failWith!;
    spoken.add(text);
    yield Uint8List.fromList([1, 2, 3]);
  }
}

class _FakeSink implements TtsAudioSink {
  final List<String> played = [];
  bool stopped = false;
  Completer<void>? gate;

  @override
  Future<void> play(Uint8List bytes, {required String format}) async {
    if (gate != null) await gate!.future;
    played.add('${bytes.length}:$format');
  }

  @override
  Future<void> playStream(Stream<List<int>> audio, {required String format}) async {
    if (gate != null) await gate!.future;
    final bytes = <int>[];
    await for (final chunk in audio) {
      bytes.addAll(chunk);
      onChunk?.call(bytes.length);
    }
    played.add('${bytes.length}:$format');
  }

  void Function(int totalBytes)? onChunk;

  @override
  Future<void> stop() async {
    stopped = true;
  }

  @override
  Future<void> dispose() async {}
}

const _tts = TtsConfig(enabled: true, voiceId: 'v1', apiKey: 'k');

VoiceChatRequest _req() => const VoiceChatRequest(
      baseUrl: 'http://x',
      token: 't',
      prompt: 'hi',
      apiKey: 'llm-key',
      tts: _tts,
    );

void main() {
  test('完整一轮：session → delta → done，句子按序合成并播放', () async {
    final ctrl = StreamController<VoiceChatStreamEvent>();
    final script = [
      const VoiceChatStreamEvent(type: 'session', sessionId: 1),
      const VoiceChatStreamEvent(type: 'delta', delta: '你好。'),
      const VoiceChatStreamEvent(type: 'delta', delta: '世界'),
      const VoiceChatStreamEvent(type: 'delta', delta: '！尾巴'),
      const VoiceChatStreamEvent(type: 'done', sessionId: 1, messageId: 22),
    ];
    final fakeTts = _FakeTtsClient();
    final sink = _FakeSink();
    final events = <Map<String, dynamic>>[];

    final pipeline = VoiceChatPipeline(
      onEvent: events.add,
      ttsClient: fakeTts,
      streamFactory: (_) => ctrl.stream,
      speechPlayer: VoiceSpeechPlayer(client: fakeTts, sink: sink),
    );

    final fut = pipeline.run(_req());
    for (final e in script) {
      ctrl.add(e);
    }
    await ctrl.close();
    await fut;

    final types = events.map((e) => e['type']).toList();
    expect(types.where((t) => t == 'session').length, 1);
    expect(types.where((t) => t == 'delta').length, 3);
    expect(types.where((t) => t == 'done').length, 1);
    expect(types.contains('speaking'), isTrue);
    expect(events.firstWhere((e) => e['type'] == 'session')['sessionId'], 1);
    expect(events.firstWhere((e) => e['type'] == 'done')['messageId'], 22);

    // 句子切分：两个完整句（你好。/ 世界！）+ 流结束 flush 的尾巴
    expect(fakeTts.spoken, ['你好。', '世界！', '尾巴']);
    expect(sink.played, ['3:mp3', '3:mp3', '3:mp3']);
    // speaking 状态先 true 后 false
    final speaking = events
        .where((e) => e['type'] == 'speaking')
        .map((e) => e['speaking'])
        .toList();
    expect(speaking.first, isTrue);
    expect(speaking.last, isFalse);
  });

  test('TTS 未开启时不合成、不报 speaking', () async {
    final ctrl = StreamController<VoiceChatStreamEvent>();
    final fakeTts = _FakeTtsClient();
    final sink = _FakeSink();
    final events = <Map<String, dynamic>>[];
    final pipeline = VoiceChatPipeline(
      onEvent: events.add,
      ttsClient: fakeTts,
      streamFactory: (_) => ctrl.stream,
      speechPlayer: VoiceSpeechPlayer(client: fakeTts, sink: sink),
    );
    final fut = pipeline.run(const VoiceChatRequest(
      baseUrl: 'http://x',
      token: 't',
      prompt: 'hi',
      apiKey: 'k',
      tts: TtsConfig(enabled: false),
    ));
    ctrl.add(const VoiceChatStreamEvent(type: 'delta', delta: '你好。'));
    ctrl.add(const VoiceChatStreamEvent(type: 'done', sessionId: 1, messageId: 2));
    await ctrl.close();
    await fut;

    expect(fakeTts.spoken, isEmpty);
    expect(sink.played, isEmpty);
    expect(events.any((e) => e['type'] == 'speaking'), isFalse);
    expect(events.any((e) => e['type'] == 'done'), isTrue);
  });

  test('SSE 流报错时转发 error 事件', () async {
    final events = <Map<String, dynamic>>[];
    final pipeline = VoiceChatPipeline(
      onEvent: events.add,
      ttsClient: _FakeTtsClient(),
      streamFactory: (_) => Stream<VoiceChatStreamEvent>.error('boom'),
    );
    await pipeline.run(const VoiceChatRequest(
      baseUrl: 'http://x',
      token: 't',
      prompt: 'hi',
      apiKey: 'k',
    ));
    expect(events.any((e) => e['type'] == 'error' && '${e['error']}'.contains('boom')), isTrue);
  });

  test('stop 中断正在进行的流与播放', () async {
    final ctrl = StreamController<VoiceChatStreamEvent>();
    final fakeTts = _FakeTtsClient(delay: const Duration(seconds: 5));
    final sink = _FakeSink();
    final events = <Map<String, dynamic>>[];
    final pipeline = VoiceChatPipeline(
      onEvent: events.add,
      ttsClient: fakeTts,
      streamFactory: (_) => ctrl.stream,
      speechPlayer: VoiceSpeechPlayer(client: fakeTts, sink: sink),
    );
    final fut = pipeline.run(_req());
    ctrl.add(const VoiceChatStreamEvent(type: 'delta', delta: '你好。'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await pipeline.stop();
    await fut.timeout(const Duration(seconds: 1));
    expect(sink.stopped, isTrue);
    await ctrl.close();
  });

  test('单句合成失败只报 tts_error，不中断对话', () async {
    final ctrl = StreamController<VoiceChatStreamEvent>();
    final fakeTts = _FakeTtsClient()..failWith = const TtsException('quota');
    final sink = _FakeSink();
    final events = <Map<String, dynamic>>[];
    final pipeline = VoiceChatPipeline(
      onEvent: events.add,
      ttsClient: fakeTts,
      streamFactory: (_) => ctrl.stream,
      speechPlayer: VoiceSpeechPlayer(
        client: fakeTts,
        sink: sink,
        onError: (e) => events.add({'type': 'tts_error', 'error': '$e'}),
      ),
    );
    final fut = pipeline.run(_req());
    ctrl.add(const VoiceChatStreamEvent(type: 'delta', delta: '你好。'));
    ctrl.add(const VoiceChatStreamEvent(type: 'done', sessionId: 1, messageId: 3));
    await ctrl.close();
    await fut;

    expect(events.any((e) => e['type'] == 'tts_error'), isTrue);
    expect(events.any((e) => e['type'] == 'done'), isTrue);
    expect(sink.played, isEmpty);
  });

  test('流式合成：首块音频到达即开始播放（不等整段合成结束）', () async {
    final ctrl = StreamController<VoiceChatStreamEvent>();
    final audioCtrl = StreamController<Uint8List>();
    final fakeTts = _FakeTtsClient()..streamFor = (_) => audioCtrl.stream;
    final sink = _FakeSink();
    final firstChunkPlayed = Completer<int>();
    sink.onChunk = (n) {
      if (!firstChunkPlayed.isCompleted) firstChunkPlayed.complete(n);
    };
    final pipeline = VoiceChatPipeline(
      onEvent: (_) {},
      ttsClient: fakeTts,
      streamFactory: (_) => ctrl.stream,
      speechPlayer: VoiceSpeechPlayer(client: fakeTts, sink: sink),
    );
    final fut = pipeline.run(_req());
    ctrl.add(const VoiceChatStreamEvent(type: 'delta', delta: '你好。'));
    ctrl.add(const VoiceChatStreamEvent(type: 'done', sessionId: 1, messageId: 2));
    await ctrl.close();

    // 合成流还没结束，第一块音频已经进入播放器（边合成边播）。
    audioCtrl.add(Uint8List.fromList([1, 2]));
    final got = await firstChunkPlayed.future.timeout(const Duration(seconds: 1));
    expect(got, 2);
    expect(sink.played, isEmpty);

    audioCtrl.add(Uint8List.fromList([3, 4, 5]));
    await audioCtrl.close();
    await fut.timeout(const Duration(seconds: 2));
    expect(sink.played, ['5:mp3']);
  });

  test('speak：工具栏朗读按句切分流式合成并播报', () async {
    final fakeTts = _FakeTtsClient();
    final sink = _FakeSink();
    final events = <Map<String, dynamic>>[];
    final pipeline = VoiceChatPipeline(
      onEvent: events.add,
      ttsClient: fakeTts,
      speechPlayer: VoiceSpeechPlayer(client: fakeTts, sink: sink),
    );
    await pipeline.speak('第一句。第二句', _tts);
    expect(fakeTts.spoken, ['第一句。', '第二句']);
    expect(sink.played, ['3:mp3', '3:mp3']);
    final speaking = events
        .where((e) => e['type'] == 'speaking')
        .map((e) => e['speaking'])
        .toList();
    expect(speaking, [true, false]);
  });
}
