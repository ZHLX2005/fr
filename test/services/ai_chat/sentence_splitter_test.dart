import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/services/ai_chat/tts/sentence_splitter.dart';

void main() {
  group('SentenceSplitter', () {
    test('按中文句末标点切句，未完成部分留在缓冲区', () {
      final s = SentenceSplitter();
      expect(s.add('你好。今天'), ['你好。']);
      expect(s.add('天气不错！'), ['今天天气不错！']);
      expect(s.add('还有一句'), isEmpty);
      expect(s.flush(), ['还有一句']);
      expect(s.flush(), isEmpty);
    });

    test('多个句子在同一次增量里按顺序切出', () {
      final s = SentenceSplitter();
      final out = s.add('第一句？第二句。第三句');
      expect(out, ['第一句？', '第二句。']);
      expect(s.flush(), ['第三句']);
    });

    test('英文小数/版本号里的点不切句，点后空白的点才切', () {
      final s = SentenceSplitter();
      // "3.14" 不应切；"v1.2" 不应切
      expect(s.add('圆周率是 3.14，版本 v1.2'), isEmpty);
      expect(s.add(' 正常. Hello world. Next'), ['圆周率是 3.14，版本 v1.2 正常.', 'Hello world.']);
    });

    test('缓冲末尾的英文点先等待下一个字符再决定', () {
      final s = SentenceSplitter();
      expect(s.add('Hello.'), isEmpty);
      // 下一个字符是空格 → 上一条点是句末
      expect(s.add(' Next'), ['Hello.']);
    });

    test('纯标点/空白不产出朗读句', () {
      final s = SentenceSplitter();
      expect(s.add('。'), isEmpty);
      expect(s.add('！？'), isEmpty);
      expect(s.flush(), isEmpty);
    });

    test('超长无标点文本在软标点处切分，避免首包不出声', () {
      final s = SentenceSplitter(softMaxLen: 10, hardMaxLen: 20);
      final long = '一二三四五六七八，九十十一十二';
      final out = s.add(long);
      expect(out, isNotEmpty);
      expect(out.first, '一二三四五六七八，');
    });

    test('超长且无软标点文本硬切兜底', () {
      final s = SentenceSplitter(softMaxLen: 10, hardMaxLen: 12);
      final out = s.add('一二三四五六七八九十十一十二');
      expect(out, isNotEmpty);
      expect(out.first.runes.length, 12);
    });

    test('reset 清空缓冲', () {
      final s = SentenceSplitter();
      s.add('残留内容');
      s.reset();
      expect(s.flush(), isEmpty);
    });
  });
}
