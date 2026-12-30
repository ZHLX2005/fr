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
}
