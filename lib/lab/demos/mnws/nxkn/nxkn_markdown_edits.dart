import 'package:flutter/material.dart';

import '../../../../design_tokens/spacing.dart';

/// nx-kn Markdown 编辑工具栏的纯文本操作。
///
/// 每个按钮只把 `TextEditingValue`（文本 + 选区）从旧态变成新态 —— 不碰
/// BuildContext / 焦点 —— 因此能在单测里逐条钉住（插入 / 包裹 / 解包 / 行前缀）。
/// 页面负责把结果写回 controller 并让输入框重新聚焦。
abstract final class NxKnMdEdit {
  /// 行首结构性前缀：标题 / 无序列表 / 待办 / 有序列表 / 引用。
  /// 各按钮互相切换时先剥掉旧前缀，再套新的（`- ` ↔ `1. ` ↔ `- [ ] `）。
  static final RegExp linePrefixRe = RegExp(
    r'^(#{1,6}\s+|[-*+]\s+(?:\[[ xX]\]\s+)?|\d{1,3}[.)]\s+|>\s?)',
  );

  /// 用一对标记包住选区（粗体 `**`、斜体 `*`、删除线 `~~`、行内码 `` ` ``）。
  /// 无选区时在光标处插入一对空标记并把光标放到中间。
  /// 再次点击会解开（选区本身带标记，或选区两侧紧邻标记都认）。
  static TextEditingValue toggleWrap(
    TextEditingValue value,
    String marker, {
    String? endMarker,
  }) {
    final right = endMarker ?? marker;
    final text = value.text;
    final sel = value.selection;
    final valid = sel.isValid;
    var start = (valid ? sel.start : text.length).clamp(0, text.length);
    var end = (valid ? sel.end : text.length).clamp(0, text.length);
    if (start > end) {
      final t = start;
      start = end;
      end = t;
    }

    if (end > start) {
      final selected = text.substring(start, end);
      if (start >= marker.length &&
          end + right.length <= text.length &&
          text.substring(start - marker.length, start) == marker &&
          text.substring(end, end + right.length) == right) {
        final begin = start - marker.length;
        final next = text.replaceRange(begin, end + right.length, selected);
        return TextEditingValue(
          text: next,
          selection: TextSelection(
            baseOffset: begin,
            extentOffset: begin + selected.length,
          ),
        );
      }
      if (selected.length >= marker.length + right.length &&
          selected.startsWith(marker) &&
          selected.endsWith(right)) {
        final inner = selected.substring(
          marker.length,
          selected.length - right.length,
        );
        final next = text.replaceRange(start, end, inner);
        return TextEditingValue(
          text: next,
          selection: TextSelection(
            baseOffset: start,
            extentOffset: start + inner.length,
          ),
        );
      }
      final next = text.replaceRange(start, end, '$marker$selected$right');
      return TextEditingValue(
        text: next,
        selection: TextSelection(
          baseOffset: start + marker.length,
          extentOffset: start + marker.length + selected.length,
        ),
      );
    }

    final next = text.replaceRange(start, start, '$marker$right');
    return TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + marker.length),
    );
  }

  /// 切换行首前缀：当前行已经是同类前缀 → 去掉；是别的结构性前缀 → 换成它；
  /// 都没有 → 加在缩进之后。保留原缩进与选区相对位置。
  static TextEditingValue toggleLinePrefix(
    TextEditingValue value,
    String prefix,
  ) {
    return _rewritePrefix(value, (existing) {
      if (existing == null) return prefix;
      if (existing.trimRight() == prefix.trimRight()) return '';
      return prefix;
    });
  }

  /// 标题级别循环：无 → `# ` → `## ` → `### ` → 无。
  static TextEditingValue cycleHeading(TextEditingValue value) {
    return _rewritePrefix(value, (existing) {
      if (existing == null) return '# ';
      final m = RegExp(r'^(#{1,6})\s*').firstMatch(existing);
      if (m == null) return '# ';
      final level = m.group(1)!.length;
      return level >= 3 ? '' : '${'#' * (level + 1)} ';
    });
  }

  static TextEditingValue _rewritePrefix(
    TextEditingValue value,
    String Function(String? existing) nextPrefixOf,
  ) {
    final text = value.text;
    final sel = value.selection;
    final valid = sel.isValid;
    final anchor = (valid ? sel.baseOffset : text.length).clamp(0, text.length);
    final lines = text.split('\n');
    final starts = <int>[];
    var acc = 0;
    for (final line in lines) {
      starts.add(acc);
      acc += line.length + 1;
    }

    int lineIndexOf(int off) {
      final o = off.clamp(0, text.length);
      var lo = 0;
      var hi = starts.length - 1;
      while (lo < hi) {
        final mid = (lo + hi + 1) >> 1;
        if (starts[mid] <= o) {
          lo = mid;
        } else {
          hi = mid - 1;
        }
      }
      return lo;
    }

    final startOff = (valid ? sel.start : anchor).clamp(0, text.length);
    final endOff = (valid ? sel.end : anchor).clamp(0, text.length);
    final first = lineIndexOf(startOff);
    // 选区末尾正好落在下一行行首时不波及下一行（例如整行选中含结尾换行）
    final last = endOff > startOff ? lineIndexOf(endOff - 1) : first;

    final nextLines = List<String>.from(lines);
    final oldHeaders = <int, int>{};
    final newHeaders = <int, int>{};
    final deltas = List<int>.filled(lines.length, 0);
    for (var i = first; i <= last; i++) {
      final line = lines[i];
      final indentLen = line.length - line.trimLeft().length;
      final indent = line.substring(0, indentLen);
      final body = line.substring(indentLen);
      final existing = linePrefixRe.firstMatch(body)?.group(0);
      final nextPrefix = nextPrefixOf(existing);
      final nextLine =
          '$indent$nextPrefix${existing == null ? body : body.substring(existing.length)}';
      nextLines[i] = nextLine;
      oldHeaders[i] = indentLen + (existing?.length ?? 0);
      newHeaders[i] = indentLen + nextPrefix.length;
      deltas[i] = nextLine.length - line.length;
    }
    final next = nextLines.join('\n');

    final cum = List<int>.filled(lines.length + 1, 0);
    for (var i = 0; i < lines.length; i++) {
      cum[i + 1] = cum[i] + deltas[i];
    }
    int mapOffset(int off) {
      final o = off.clamp(0, text.length);
      final i = lineIndexOf(o);
      final newLineStart = starts[i] + cum[i];
      if (i < first || i > last) return (o + cum[i]).clamp(0, next.length);
      final rel = o - starts[i];
      final oldHeader = oldHeaders[i]!;
      final newHeader = newHeaders[i]!;
      if (rel <= oldHeader) return newLineStart + newHeader;
      return newLineStart + rel - oldHeader + newHeader;
    }

    if (!valid) {
      return TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: mapOffset(anchor)),
      );
    }
    return TextEditingValue(
      text: next,
      selection: TextSelection(
        baseOffset: mapOffset(sel.baseOffset),
        extentOffset: mapOffset(sel.extentOffset),
      ),
    );
  }

  /// 在光标处/选区替换处插入片段；`selectFrom/selectTo` 相对片段起点，
  /// 用来把「占位词」选中，用户直接打字就能替换。
  static TextEditingValue insertAtCaret(
    TextEditingValue value,
    String snippet, {
    int? selectFrom,
    int? selectTo,
  }) {
    final text = value.text;
    final sel = value.selection;
    var start = (sel.isValid ? sel.start : text.length).clamp(0, text.length);
    var end = (sel.isValid ? sel.end : text.length).clamp(0, text.length);
    if (start > end) {
      final t = start;
      start = end;
      end = t;
    }
    final next = text.replaceRange(start, end, snippet);
    final base = start + (selectFrom ?? snippet.length);
    final extent = start + (selectTo ?? selectFrom ?? snippet.length);
    return TextEditingValue(
      text: next,
      selection: TextSelection(
        baseOffset: base.clamp(0, next.length),
        extentOffset: extent.clamp(0, next.length),
      ),
    );
  }

  /// 插入独立成块的片段（图片、代码块、分隔线）：前后各留一个空行，
  /// 免得图片语法和相邻段落粘在同一行不渲染。`caretOffset` 相对片段起点。
  static TextEditingValue insertBlock(
    TextEditingValue value,
    String snippet, {
    bool block = true,
    int? caretOffset,
  }) {
    final text = value.text;
    final sel = value.selection;
    var start = (sel.isValid ? sel.start : text.length).clamp(0, text.length);
    var end = (sel.isValid ? sel.end : text.length).clamp(0, text.length);
    if (start > end) {
      final t = start;
      start = end;
      end = t;
    }
    final before = text.substring(0, start);
    final after = text.substring(end);
    var lead = '';
    var tail = '';
    if (block) {
      if (before.isNotEmpty && !before.endsWith('\n\n')) {
        lead = before.endsWith('\n') ? '\n' : '\n\n';
      }
      if (after.isNotEmpty && !after.startsWith('\n\n')) {
        tail = after.startsWith('\n') ? '\n' : '\n\n';
      }
    }
    final next = '$before$lead$snippet$tail$after';
    final at = before.length + lead.length + (caretOffset ?? snippet.length);
    return TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: at.clamp(0, next.length)),
    );
  }

  /// `[文本](url)`：有选区把选区当文本，否则用占位「链接文本」；选中 `url` 方便直接粘贴。
  static TextEditingValue insertLink(TextEditingValue value) {
    final selected = value.selection.isValid
        ? value.selection.textInside(value.text)
        : '';
    final label = selected.isEmpty ? '链接文本' : selected;
    final snippet = '[$label](url)';
    final urlFrom = 3 + label.length;
    return insertAtCaret(
      value,
      snippet,
      selectFrom: urlFrom,
      selectTo: urlFrom + 3,
    );
  }

  /// `[[双链]]`：有选区包成 `[[选区]]`，否则插入 `[[目标]]` 并选中「目标」。
  static TextEditingValue insertWikilink(TextEditingValue value) {
    final selected = value.selection.isValid
        ? value.selection.textInside(value.text)
        : '';
    if (selected.isNotEmpty) {
      return insertAtCaret(value, '[[$selected]]');
    }
    const target = '目标';
    return insertAtCaret(
      value,
      '[[$target]]',
      selectFrom: 2,
      selectTo: 2 + target.length,
    );
  }

  /// 代码块：有选区用围栏包住选区内容，否则插入空围栏并把光标放中间那行。
  static TextEditingValue insertCodeBlock(TextEditingValue value) {
    final selected = value.selection.isValid
        ? value.selection.textInside(value.text)
        : '';
    if (selected.isNotEmpty) {
      return insertBlock(value, '```\n$selected\n```');
    }
    return insertBlock(value, '```\n\n```', caretOffset: 4);
  }

  static TextEditingValue insertDivider(TextEditingValue value) =>
      insertBlock(value, '---');

  /// 插入图片：http(s) 链接用标准 `![名](url)`；vault 相对路径用 `![[路径]]`
  /// （Obsidian 的嵌入写法，路径里有空格也不用转义）。
  static TextEditingValue insertImage(TextEditingValue value, String path) {
    final p = path.trim();
    if (p.isEmpty) return value;
    final lower = p.toLowerCase();
    final remote = lower.startsWith('http://') || lower.startsWith('https://');
    final snippet = remote
        ? '![${_fileNameOf(p)}]($p)'
        : '![[${p.replaceAll('\\', '/')}]]';
    return insertBlock(value, snippet);
  }

  static String _fileNameOf(String path) {
    final clean = path.split('?').first.split('#').first;
    final i = clean.lastIndexOf('/');
    return i < 0 ? clean : clean.substring(i + 1);
  }
}

/// nx-kn 正文编辑的 Markdown 工具条（横滑一排）。
///
/// 只负责「点按钮 → 对 [controller] 应用 [NxKnMdEdit] 操作 → 焦点还给输入框」；
/// 选图/插入图片的对话框属于页面（它知道 vault 在哪），走 [onInsertImage]。
class NxKnMarkdownToolbar extends StatelessWidget {
  const NxKnMarkdownToolbar({
    super.key,
    required this.controller,
    required this.focusNode,
    this.onInsertImage,
  });

  final TextEditingController controller;
  final FocusNode focusNode;

  /// 可选：页面提供「插入图片」入口（弹路径输入框后调 [NxKnMdEdit.insertImage]）。
  final Future<void> Function()? onInsertImage;

  void _apply(TextEditingValue Function(TextEditingValue) op) {
    controller.value = op(controller.value);
    focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget btn(IconData icon, String tip, VoidCallback onTap) => IconButton(
      tooltip: tip,
      iconSize: 18,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
      padding: EdgeInsets.zero,
      icon: Icon(icon, color: cs.onSurfaceVariant),
      onPressed: onTap,
    );

    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.7)),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            btn(
              Icons.format_bold,
              '粗体',
              () => _apply((v) => NxKnMdEdit.toggleWrap(v, '**')),
            ),
            btn(
              Icons.format_italic,
              '斜体',
              () => _apply((v) => NxKnMdEdit.toggleWrap(v, '*')),
            ),
            btn(
              Icons.strikethrough_s,
              '删除线',
              () => _apply((v) => NxKnMdEdit.toggleWrap(v, '~~')),
            ),
            btn(
              Icons.code,
              '行内代码',
              () => _apply((v) => NxKnMdEdit.toggleWrap(v, '`')),
            ),
            btn(
              Icons.title,
              '标题（#→##→###）',
              () => _apply(NxKnMdEdit.cycleHeading),
            ),
            btn(
              Icons.format_list_bulleted,
              '无序列表',
              () => _apply((v) => NxKnMdEdit.toggleLinePrefix(v, '- ')),
            ),
            btn(
              Icons.format_list_numbered,
              '有序列表',
              () => _apply((v) => NxKnMdEdit.toggleLinePrefix(v, '1. ')),
            ),
            btn(
              Icons.checklist_rounded,
              '待办清单',
              () => _apply((v) => NxKnMdEdit.toggleLinePrefix(v, '- [ ] ')),
            ),
            btn(
              Icons.format_quote,
              '引用',
              () => _apply((v) => NxKnMdEdit.toggleLinePrefix(v, '> ')),
            ),
            btn(
              Icons.data_object,
              '代码块',
              () => _apply(NxKnMdEdit.insertCodeBlock),
            ),
            btn(
              Icons.horizontal_rule,
              '分隔线',
              () => _apply(NxKnMdEdit.insertDivider),
            ),
            btn(Icons.link, '链接', () => _apply(NxKnMdEdit.insertLink)),
            btn(
              Icons.account_tree_outlined,
              '双链 [[ ]]',
              () => _apply(NxKnMdEdit.insertWikilink),
            ),
            if (onInsertImage != null)
              btn(Icons.image_outlined, '插入图片', () => onInsertImage!()),
          ],
        ),
      ),
    );
  }
}
