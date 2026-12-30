import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/streaming_audio_buffer.dart';

Future<void> _tick() => Future<void>.delayed(const Duration(milliseconds: 5));

void main() {
  test('readFrom 重放已缓冲字节，并实时转发后续追加的块', () async {
    final buffer = GrowingAudioBuffer();
    buffer.add([1, 2, 3]);
    final got = <int>[];
    final done = Completer<void>();
    buffer.readFrom().listen(got.addAll, onDone: done.complete);

    await _tick();
    expect(got, [1, 2, 3]);

    buffer.add([4, 5]);
    await _tick();
    expect(got, [1, 2, 3, 4, 5]);

    buffer.close();
    await done.future.timeout(const Duration(seconds: 1));
    expect(buffer.isClosed, isTrue);
  });

  test('readFrom(offset) 从指定偏移开始读取', () async {
    final buffer = GrowingAudioBuffer();
    buffer.add([1, 2, 3]);
    buffer.add([4, 5, 6]);
    final got = <int>[];
    buffer.readFrom(2).listen(got.addAll);
    await _tick();
    expect(got, [3, 4, 5, 6]);
  });

  test('上游出错：已缓冲数据仍可读，随后以错误结束', () async {
    final buffer = GrowingAudioBuffer();
    buffer.add([9, 8]);
    final got = <int>[];
    Object? err;
    final done = Completer<void>();
    buffer.readFrom().listen(
          got.addAll,
          onError: (Object e) => err = e,
          onDone: done.complete,
        );
    await _tick();
    expect(got, [9, 8]);

    buffer.addError(StateError('tts failed'));
    await done.future.timeout(const Duration(seconds: 1));
    expect(err, isA<StateError>());
    expect(got, [9, 8]);
  });

  test('关闭后再 add 被忽略', () async {
    final buffer = GrowingAudioBuffer();
    buffer.add([1]);
    buffer.close();
    buffer.add([2, 3]);
    expect(buffer.length, 1);
  });

  test('已经结束后再 readFrom 也能拿到完整缓冲', () async {
    final buffer = GrowingAudioBuffer();
    buffer.add([1, 2]);
    buffer.close();
    final got = <int>[];
    final done = Completer<void>();
    buffer.readFrom().listen(got.addAll, onDone: done.complete);
    await done.future.timeout(const Duration(seconds: 1));
    expect(got, [1, 2]);
  });

  test('done 在 close / addError 后完成', () async {
    final a = GrowingAudioBuffer();
    var finished = false;
    unawaited(a.done.then((_) => finished = true));
    await _tick();
    expect(finished, isFalse);
    a.close();
    await a.done.timeout(const Duration(seconds: 1));
    expect(finished, isTrue);

    final b = GrowingAudioBuffer();
    unawaited(b.done);
    b.addError(StateError('boom'));
    await b.done.timeout(const Duration(seconds: 1));
    expect(b.error, isA<StateError>());
  });

  test('readRange 只吐出 [start, end) 区间，跨块也精确', () async {
    final buffer = GrowingAudioBuffer();
    buffer.add([0, 1, 2, 3]);
    buffer.add([4, 5, 6, 7]);
    buffer.close();
    final got = <int>[];
    await for (final c in buffer.readRange(2, 6)) {
      got.addAll(c);
    }
    expect(got, [2, 3, 4, 5]);
  });

  test('readRange 在数据边到达边追加时也能按区间截断', () async {
    final buffer = GrowingAudioBuffer();
    buffer.add([0, 1]);
    final got = <int>[];
    final done = Completer<void>();
    buffer.readRange(1, 4).listen(got.addAll, onDone: done.complete);
    await _tick();
    expect(got, [1]);
    buffer.add([2, 3, 4, 5]);
    await done.future.timeout(const Duration(seconds: 1));
    expect(got, [1, 2, 3]);
  });
}
