/// 把 LLM 流式输出的增量文本切成适合 TTS 逐句合成的句子。
///
/// 规则：
///  - 句末标点：。！？!?；;\n —— 一旦出现即切句
///  - 英文句点 `.`：后面紧跟空白或处于缓冲区末尾时切句（避免切 3.14 / v1.2）
///  - 超长句兜底：缓冲超过 [softMaxLen] 时在最近的逗号/顿号/空格处切，
///    找不到则硬切到 [hardMaxLen]，避免首包迟迟不出声
///  - [flush] 在流结束时把剩余内容作为最后一句吐出
class SentenceSplitter {
  final int softMaxLen;
  final int hardMaxLen;

  static const String _hardStops = '。！？!?；;\n';
  static const String _softStops = '，,、：: ';

  String _buffer = '';

  SentenceSplitter({this.softMaxLen = 60, this.hardMaxLen = 120});

  /// 追加增量文本，返回本次新切出的完整句子（可能为空列表）。
  List<String> add(String delta) {
    if (delta.isEmpty) return const [];
    _buffer += delta;
    final out = <String>[];

    while (true) {
      final cut = _findHardStop();
      if (cut < 0) break;
      final sentence = _buffer.substring(0, cut + 1).trim();
      _buffer = _buffer.substring(cut + 1);
      if (_speakable(sentence)) out.add(sentence);
    }

    // 超长句兜底：在软标点处切开，让合成尽早开始
    while (_buffer.length > softMaxLen) {
      final searchFrom = (_buffer.length - softMaxLen).clamp(0, _buffer.length);
      var cut = -1;
      for (var i = _buffer.length - 1; i >= searchFrom; i--) {
        if (_softStops.contains(_buffer[i])) {
          cut = i;
          break;
        }
      }
      if (cut < 0) {
        if (_buffer.length <= hardMaxLen) break;
        cut = hardMaxLen - 1;
      }
      final sentence = _buffer.substring(0, cut + 1).trim();
      _buffer = _buffer.substring(cut + 1);
      if (_speakable(sentence)) out.add(sentence);
    }
    return out;
  }

  /// 流结束时调用：把缓冲区剩余内容作为最后一句返回（并清空）。
  List<String> flush() {
    final rest = _buffer.trim();
    _buffer = '';
    if (!_speakable(rest)) return const [];
    return [rest];
  }

  void reset() {
    _buffer = '';
  }

  /// 找到第一个硬句末标点的下标（`.` 只在后跟空白/末尾时算）。
  int _findHardStop() {
    for (var i = 0; i < _buffer.length; i++) {
      final ch = _buffer[i];
      if (_hardStops.contains(ch)) return i;
      if (ch == '.') {
        final next = i + 1 < _buffer.length ? _buffer[i + 1] : null;
        final boundary = next == null || _isWhitespace(next);
        // 英文缩写/小数/域名中常见 "a.b"，只有点后是空白或缓冲区末尾才算句末；
        // 若点恰好在缓冲区末尾，先等下一个字符再决定（可能是 "3." 后接数字）。
        if (next == null) return -1;
        if (boundary) return i;
      }
    }
    return -1;
  }

  static bool _isWhitespace(String ch) => ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r';

  /// 至少含一个文字/数字字符才值得朗读（纯标点/空白跳过）。
  static bool _speakable(String s) => RegExp(r'[\w\u4e00-\u9fff]').hasMatch(s);
}
