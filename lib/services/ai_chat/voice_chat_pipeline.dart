import 'dart:async';

import '../../api/goframe/ai/voice_chat_models.dart';
import '../../api/goframe/ai/voice_chat_sse.dart';
import 'tts/minimax_tts_client.dart';
import 'tts/sentence_splitter.dart';
import 'tts/speech_player.dart';
import 'tts/tts_config.dart';
import 'voice_chat_request.dart';

/// 流式事件源工厂（主 isolate 可注入带 401 静默重铸的 endpoint.chatStream）。
typedef VoiceChatStreamFactory = Stream<VoiceChatStreamEvent> Function(
    VoiceChatRequest req);

/// 语音聊天流水线：SSE 文本流 → 事件回调 + 句子切分 → MiniMax 合成 → 依次播放。
///
/// 纯 Dart（除 just_audio/path_provider 插件外不依赖 Flutter UI），主 isolate
/// 与后台前台服务 isolate 共用同一份实现：
///  - 主 isolate：UI 直接消费事件，边收边渲染文字
///  - 后台 isolate：注册为前台服务任务，退出 App 后 SSE 与语音仍继续
///
/// 事件为 Map（便于跨 isolate 传输）：
///  - `{type: 'session', sessionId: int}`
///  - `{type: 'delta', delta: String}`
///  - `{type: 'done', sessionId: int, messageId: int}`
///  - `{type: 'error', error: String}`
///  - `{type: 'speaking', speaking: bool}`（TTS 播放状态）
///  - `{type: 'tts_error', error: String}`（单句合成/播放失败，不中断对话）
class VoiceChatPipeline {
  final void Function(Map<String, dynamic> event) onEvent;
  final MiniMaxTtsClient ttsClient;
  final VoiceChatStreamFactory? streamFactory;
  final VoiceSpeechPlayer? speechPlayer;

  StreamSubscription<VoiceChatStreamEvent>? _sub;
  Completer<void>? _current;
  VoiceSpeechPlayer? _ownedPlayer;
  bool _cancelled = false;

  VoiceChatPipeline({
    required this.onEvent,
    MiniMaxTtsClient? ttsClient,
    this.streamFactory,
    this.speechPlayer,
  }) : ttsClient = ttsClient ?? MiniMaxTtsClient();

  /// 执行一轮对话，直到 SSE 结束且已排队的语音播完（或被 [stop] 打断）。
  Future<void> run(VoiceChatRequest req) {
    _cancelled = false;
    final completer = Completer<void>();
    _current = completer;
    final splitter = SentenceSplitter();

    final player = _resolvePlayer();

    void emitSplit(List<String> sentences) {
      if (!req.tts.canSynthesize) return;
      for (final s in sentences) {
        player.enqueue(s, req.tts);
      }
    }

    void finish() {
      if (!completer.isCompleted) completer.complete();
    }

    final stream = streamFactory != null
        ? streamFactory!(req)
        : streamVoiceChatSse(
            baseUrl: req.baseUrl,
            token: req.token,
            body: req.toSseBody(),
          );

    var finishedSpeech = false;
    Future<void> finishAsync() async {
      if (finishedSpeech) return;
      finishedSpeech = true;
      if (!_cancelled) {
        emitSplit(splitter.flush());
        if (req.tts.canSynthesize) {
          onEvent({'type': 'speaking', 'speaking': true});
          await player.flush();
          if (!_cancelled) {
            onEvent({'type': 'speaking', 'speaking': false});
          }
        }
      }
      finish();
    }

    _sub = stream.listen(
      (ev) {
        if (_cancelled) return;
        switch (ev.type) {
          case 'session':
            onEvent({'type': 'session', 'sessionId': ev.sessionId});
            break;
          case 'delta':
            final delta = ev.delta ?? '';
            if (delta.isEmpty) break;
            onEvent({'type': 'delta', 'delta': delta});
            emitSplit(splitter.add(delta));
            break;
          case 'done':
            emitSplit(splitter.flush());
            onEvent({
              'type': 'done',
              'sessionId': ev.sessionId,
              'messageId': ev.messageId,
            });
            unawaited(finishAsync());
            break;
          case 'error':
            onEvent({'type': 'error', 'error': ev.error ?? '请求失败'});
            unawaited(finishAsync());
            break;
          default:
            break;
        }
      },
      onError: (Object e) {
        if (_cancelled) return;
        onEvent({'type': 'error', 'error': '$e'});
        unawaited(finishAsync());
      },
      onDone: () {
        _sub = null;
        unawaited(finishAsync());
      },
      cancelOnError: true,
    );

    return completer.future;
  }

  /// 朗读代次：每次 speak / stop 自增。旧的 speak 被新的顶掉后不再发
  /// `speaking: false`（否则会把新一段朗读的选中态清掉）。
  int _speakSeq = 0;

  /// 朗读一段已有文本（回复下方工具栏「朗读」）：按句切分后走同一条
  /// 流式合成 / 播放队列，事件与对话播报同源（speaking / tts_error）。
  Future<void> speak(String text, TtsConfig config) async {
    final content = text.trim();
    if (content.isEmpty || !config.canSynthesize) return;
    final player = _resolvePlayer();
    final token = ++_speakSeq;
    await player.stop();
    if (token != _speakSeq) return; // 等 stop 期间又来了新的 speak / stop
    final splitter = SentenceSplitter();
    final sentences = <String>[
      ...splitter.add(content),
      ...splitter.flush(),
    ];
    if (sentences.isEmpty) return;
    onEvent({'type': 'speaking', 'speaking': true});
    for (final s in sentences) {
      player.enqueue(s, config);
    }
    await player.flush();
    if (token == _speakSeq) {
      onEvent({'type': 'speaking', 'speaking': false});
    }
  }

  /// 停止当前对话与语音播报（下一次 [run] 可复用同一实例）。
  Future<void> stop() async {
    _cancelled = true;
    _speakSeq++;
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
    final player = speechPlayer ?? _ownedPlayer;
    await player?.stop();
    final c = _current;
    if (c != null && !c.isCompleted) c.complete();
  }

  VoiceSpeechPlayer _resolvePlayer() {
    return speechPlayer ??
        (_ownedPlayer ??= VoiceSpeechPlayer(
          client: ttsClient,
          onError: (e) => onEvent({'type': 'tts_error', 'error': '$e'}),
        ));
  }

  Future<void> dispose() async {
    await stop();
    await _ownedPlayer?.dispose();
    _ownedPlayer = null;
  }
}
