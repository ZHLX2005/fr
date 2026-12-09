import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/game_audio/card_play_sound.dart';

void main() {
  group('CardPlaySound', () {
    test('enabled 默认 true', () {
      expect(CardPlaySound.enabled, isTrue);
    });

    test('setEnabled 双向切换', () {
      CardPlaySound.setEnabled(false);
      expect(CardPlaySound.enabled, isFalse);
      CardPlaySound.setEnabled(true);
      expect(CardPlaySound.enabled, isTrue);
    });

    test('关闭后 play() 不触碰播放器（无异常）', () async {
      CardPlaySound.setEnabled(false);
      await CardPlaySound.play();
      CardPlaySound.setEnabled(true);
    });

    test('合成资产存在且是合法 WAV（16-bit / 44.1kHz / 单声道 / 短促）', () {
      final f = File(CardPlaySound.assetPath);
      expect(f.existsSync(), isTrue, reason: '缺少 ${CardPlaySound.assetPath}');

      final bytes = f.readAsBytesSync();
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');

      // fmt chunk：偏移 20 起是 audioFormat(2) / channels(2) / sampleRate(4) / bitsPerSample
      final channels = bytes[22] | (bytes[23] << 8);
      final sampleRate =
          bytes[24] | (bytes[25] << 8) | (bytes[26] << 16) | (bytes[27] << 24);
      final bits = bytes[34] | (bytes[35] << 8);
      expect(channels, 1);
      expect(sampleRate, 44100);
      expect(bits, 16);

      // 时长：出牌提示音必须短促（< 0.4s），否则连出牌会拖沓
      final dataBytes = bytes.length - 44;
      final seconds = dataBytes / (44100 * 2);
      expect(seconds, greaterThan(0.05));
      expect(seconds, lessThan(0.4));
    });
  });
}
