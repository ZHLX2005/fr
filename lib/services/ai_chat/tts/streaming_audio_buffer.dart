import 'dart:async';
import 'dart:typed_data';

/// 流式音频字节缓冲（TTS 边合成边播放用）。
///
/// 生产方（MiniMax 流式合成）持续 [add] 音频块；消费方（just_audio 的本地
/// HTTP 代理）通过 [readFrom] 拿到从指定偏移开始的字节流：先重放已缓冲的
/// 部分，再实时转发后续到达的块；[close] 后流正常结束，[addError] 后以错误
/// 结束。单条回复的音频只有几百 KB，全部留在内存即可支持重连 / 重放。
class GrowingAudioBuffer {
  final List<Uint8List> _chunks = [];
  final List<StreamController<List<int>>> _readers = [];
  final Completer<void> _done = Completer<void>();
  int _length = 0;
  bool _closed = false;
  Object? _error;

  /// 已缓冲的总字节数。
  int get length => _length;

  /// 生产方是否已结束（正常关闭或出错）。
  bool get isClosed => _closed;

  /// 上游错误（正常结束时为 null）。
  Object? get error => _error;

  /// 生产方结束（[close] 或 [addError]）后完成。播放器需要知道总长才能给出
  /// 精确的 Content-Length / Range 响应，所以会等这个 Future。
  Future<void> get done => _done.future;

  /// 追加一块音频字节（空块 / 已关闭后忽略）。
  void add(List<int> data) {
    if (_closed || data.isEmpty) return;
    final chunk = data is Uint8List ? data : Uint8List.fromList(data);
    _chunks.add(chunk);
    _length += chunk.length;
    for (final reader in List<StreamController<List<int>>>.of(_readers)) {
      if (!reader.isClosed) reader.add(chunk);
    }
  }

  /// 标记上游出错：已缓冲的数据仍可重放，随后以 [error] 结束。
  void addError(Object error, [StackTrace? stackTrace]) {
    if (_closed) return;
    _error = error;
    _closed = true;
    for (final reader in List<StreamController<List<int>>>.of(_readers)) {
      if (!reader.isClosed) {
        reader.addError(error, stackTrace);
        unawaited(reader.close());
      }
    }
    _readers.clear();
    if (!_done.isCompleted) _done.complete();
  }

  /// 上游正常结束。
  void close() {
    if (_closed) return;
    _closed = true;
    for (final reader in List<StreamController<List<int>>>.of(_readers)) {
      if (!reader.isClosed) unawaited(reader.close());
    }
    _readers.clear();
    if (!_done.isCompleted) _done.complete();
  }

  /// 从 [offset] 开始读取：先吐出已缓冲的字节，再转发后续追加的块。
  Stream<List<int>> readFrom([int offset = 0]) {
    final start = offset.clamp(0, _length);
    late final StreamController<List<int>> controller;
    controller = StreamController<List<int>>(
      onListen: () {
        final c = controller;
        final replayEnd = _length;
        final alreadyDone = _closed || _error != null;
        if (!alreadyDone) _readers.add(c);
        if (start < replayEnd) {
          final buffered = _slice(start, replayEnd);
          if (buffered.isNotEmpty) c.add(buffered);
        }
        if (alreadyDone) {
          if (_error != null) c.addError(_error!);
          unawaited(c.close());
        }
      },
      onCancel: () {
        _readers.remove(controller);
      },
    );
    return controller.stream;
  }

  /// 读取 `[start, end)` 区间的字节（[end] 为排他终点，缓冲不足时读到实际末尾为止）。
  ///
  /// 用于 Range 响应：播放器按 `Range: bytes=N-` 续读时只回这一段，而不是把
  /// 整个缓冲从 0 再吐一遍。已缓冲的部分立刻吐出，后续到达的继续转发到 [end]。
  Stream<List<int>> readRange(int start, int end) {
    final from = start.clamp(0, _length);
    if (end <= from) return const Stream<List<int>>.empty();
    final target = end - from;
    final controller = StreamController<List<int>>();
    StreamSubscription<List<int>>? sub;
    var emitted = 0;
    controller.onListen = () {
      sub = readFrom(from).listen(
        (chunk) {
          if (emitted >= target) return;
          final remaining = target - emitted;
          final part = chunk.length <= remaining
              ? chunk
              : chunk.sublist(0, remaining);
          emitted += part.length;
          controller.add(part);
          if (emitted >= target) {
            final s = sub;
            sub = null;
            unawaited(s?.cancel());
            if (!controller.isClosed) unawaited(controller.close());
          }
        },
        onError: controller.addError,
        onDone: () {
          if (!controller.isClosed) unawaited(controller.close());
        },
      );
    };
    controller.onCancel = () {
      final s = sub;
      sub = null;
      return s?.cancel();
    };
    return controller.stream;
  }

  Uint8List _slice(int from, int to) {
    final out = Uint8List(to - from);
    var outPos = 0;
    var pos = 0;
    for (final chunk in _chunks) {
      final chunkEnd = pos + chunk.length;
      if (chunkEnd <= from) {
        pos = chunkEnd;
        continue;
      }
      if (pos >= to) break;
      final copyFrom = from > pos ? from - pos : 0;
      final copyEnd = (to - pos).clamp(0, chunk.length);
      if (copyEnd > copyFrom) {
        out.setRange(outPos, outPos + (copyEnd - copyFrom), chunk, copyFrom);
        outPos += copyEnd - copyFrom;
      }
      pos = chunkEnd;
    }
    return outPos == out.length ? out : Uint8List.sublistView(out, 0, outPos);
  }
}
