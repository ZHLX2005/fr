import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;

import '../../../../design_tokens/radius.dart';
import '../../../../design_tokens/spacing.dart';
import 'nxkn_markdown_image.dart';

/// Obsidian 内部双链 `[[目标]]` 在渲染层里转成的链接 scheme。
///
/// 走标准 `a` 元素而不是自定义 inline widget：flutter_markdown 自己会为 `a`
/// 生成可点击的 `TapGestureRecognizer` 并在重建/销毁时回收，点击从统一的
/// `onTapLink` 回来 —— 我们只要认出这个 scheme 再路由给 `onWikilink`。
const String kNxKnWikilinkScheme = 'nxkn-wikilink:';

/// 笔记开头的 YAML frontmatter 解析结果。
class NxKnFrontmatter {
  const NxKnFrontmatter({required this.fields, required this.body});

  /// 简单 `key: value` 字段。值可能是 String（标量）或 `List<String>`（tags 这类列表）。
  final Map<String, Object> fields;

  /// 去掉 frontmatter 之后的正文。
  final String body;

  bool get isEmpty => fields.isEmpty;
}

/// 把笔记拆成 frontmatter 字段 + 正文。
///
/// 只认开头那对 `---`（闭合的 `---` 或 `...`）；没有闭合就当整篇都是正文，
/// 不吞内容。YAML 只解析笔记里实际用得到的两种形态：标量与 `[a, b]`/块列表。
NxKnFrontmatter nxknSplitFrontmatter(String source) {
  var text = source.replaceAll('\r\n', '\n');
  if (text.startsWith('\ufeff')) text = text.substring(1);
  final lines = text.split('\n');
  if (lines.isEmpty || lines.first.trim() != '---') {
    return NxKnFrontmatter(fields: const {}, body: text);
  }
  var end = -1;
  // 常见 frontmatter 只有几行；上限 80 行是防「整篇都是 --- 开头」的误判。
  for (var i = 1; i < lines.length && i <= 80; i++) {
    final t = lines[i].trim();
    if (t == '---' || t == '...') {
      end = i;
      break;
    }
  }
  if (end < 0) return NxKnFrontmatter(fields: const {}, body: text);

  final fields = <String, Object>{};
  String? openList;
  for (final raw in lines.sublist(1, end)) {
    final line = raw.trimRight();
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final item = RegExp(r'^\s*-\s+(.*)$').firstMatch(line);
    if (item != null && openList != null) {
      final value = _unquote(item.group(1)!.trim());
      final current = fields[openList];
      if (current is List<String>) {
        current.add(value);
      } else {
        fields[openList] = <String>[value];
      }
      continue;
    }
    final kv = RegExp(r'^([^:\s][^:]*):\s*(.*)$').firstMatch(trimmed);
    if (kv == null) continue;
    final key = kv.group(1)!.trim();
    final rawValue = kv.group(2)!.trim();
    if (key.isEmpty) continue;
    openList = null;
    if (rawValue.isEmpty) {
      fields[key] = <String>[];
      openList = key;
    } else if (rawValue.startsWith('[') && rawValue.endsWith(']')) {
      final inner = rawValue.substring(1, rawValue.length - 1).trim();
      fields[key] = inner.isEmpty
          ? <String>[]
          : inner
                .split(',')
                .map((s) => _unquote(s.trim()))
                .where((s) => s.isNotEmpty)
                .toList();
    } else {
      fields[key] = _unquote(rawValue);
    }
  }
  final body = lines.sublist(end + 1).join('\n');
  return NxKnFrontmatter(fields: fields, body: body);
}

String _unquote(String s) {
  if (s.length >= 2 &&
      ((s.startsWith('"') && s.endsWith('"')) ||
          (s.startsWith("'") && s.endsWith("'")))) {
    return s.substring(1, s.length - 1);
  }
  return s;
}

/// 从 `onTapLink` 的 href 里认出双链目标；不是双链返回 null。
String? nxknWikilinkTargetOf(String? href) {
  if (href == null || !href.startsWith(kNxKnWikilinkScheme)) return null;
  final encoded = href.substring(kNxKnWikilinkScheme.length);
  try {
    return Uri.decodeComponent(encoded);
  } on Object {
    return encoded;
  }
}

/// nx-kn 笔记的 Markdown 渲染组件（预览 / 只读查看共用）。
///
/// 复用 `flutter_markdown`（标题 / 列表 / 表格 / 引用 / 代码块 / 粗体斜体都很全），
/// 只补 Obsidian 特有的三件事，不自己造解析器：
///
///   1. **frontmatter**：开头的 `---` 块单独画成「属性」卡（creatime / tags /
///      bklink …），不按水平线 + 原文糊在正文里；
///   2. **`[[双链]]` 与 `![[嵌入]]`**：自定义 `InlineSyntax` 路由到
///      `a` / `img` 元素 —— 双链可点、点回调 [onWikilink]；图片嵌入
///      （`![[a.png]]` / `![[a.png|300]]`）与标准 `![alt](path)` 都走
///      [imageLoader] 取 vault 附件字节；
///   3. **图片显示**：加载中 / 失败重试 / 点开全屏缩放，见 [NxKnMarkdownImage]。
class NxKnMarkdown extends StatelessWidget {
  const NxKnMarkdown({
    super.key,
    required this.data,
    this.imageLoader,
    this.onWikilink,
    this.onTapLink,
    this.selectable = true,
    this.styleSheet,
  });

  final String data;

  /// 本机图片字节读取器（vault 相对路径 → bytes）；网络图片不需要它。
  final NxKnImageLoader? imageLoader;

  /// 点了 `[[双链]]`（目标已解码，不含 `[[ ]]`）。
  final ValueChanged<String>? onWikilink;

  /// 点了普通 Markdown 链接（`[说明](https://…)` …）。
  final MarkdownTapLinkCallback? onTapLink;

  final bool selectable;
  final MarkdownStyleSheet? styleSheet;

  @override
  Widget build(BuildContext context) {
    final fm = nxknSplitFrontmatter(data);
    final body = fm.body;
    if (fm.fields.isEmpty && body.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (fm.fields.isNotEmpty) _NxKnPropertiesCard(fields: fm.fields),
        if (body.trim().isNotEmpty)
          MarkdownBody(
            data: body,
            selectable: selectable,
            shrinkWrap: true,
            styleSheet: styleSheet ?? nxknMarkdownStyleSheet(context),
            extensionSet: md.ExtensionSet.gitHubFlavored,
            inlineSyntaxes: [_ObsidianEmbedSyntax(), _WikilinkSyntax()],
            softLineBreak: true,
            onTapLink: _handleTap,
            sizedImageBuilder: (config) => _buildImage(config),
            checkboxBuilder: (checked) => _checkbox(context, checked),
          ),
      ],
    );
  }

  void _handleTap(String text, String? href, String title) {
    final wiki = nxknWikilinkTargetOf(href);
    if (wiki != null) {
      onWikilink?.call(wiki);
      return;
    }
    onTapLink?.call(text, href, title);
  }

  Widget _buildImage(MarkdownImageConfig config) {
    final raw = config.uri.toString();
    final remote = nxknIsRemoteSrc(raw);
    var src = raw;
    if (!remote) {
      try {
        src = Uri.decodeComponent(raw);
      } on Object {
        // 解码失败就按原样把路径交给 loader，让它去报找不到
      }
    }
    return NxKnMarkdownImage(
      src: src,
      alt: config.alt ?? '',
      width: config.width,
      height: config.height,
      loader: imageLoader,
    );
  }

  Widget _checkbox(BuildContext context, bool checked) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Icon(
        checked
            ? Icons.check_box_rounded
            : Icons.check_box_outline_blank_rounded,
        size: 18,
        color: checked ? cs.primary : cs.outline,
      ),
    );
  }
}

/// frontmatter 的「属性」卡：紧凑两列（键 / 值），列表值画成小 chip。
class _NxKnPropertiesCard extends StatelessWidget {
  const _NxKnPropertiesCard({required this.fields});

  final Map<String, Object> fields;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.xs,
        AppSpacing.sm,
        AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: AppBorderRadius.allLg,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.tune_rounded, size: 13, color: cs.outline),
              const SizedBox(width: AppSpacing.xxs),
              Text(
                '属性',
                style: textTheme.labelSmall?.copyWith(
                  color: cs.outline,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),
          for (final e in fields.entries)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 76,
                    child: Text(
                      e.key,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: cs.outline,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: _value(context, e.key, e.value)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _value(BuildContext context, String key, Object value) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    if (value is List<String>) {
      if (value.isEmpty) {
        return Text(
          '—',
          style: textTheme.bodySmall?.copyWith(color: cs.outline),
        );
      }
      return Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final item in value)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
                borderRadius: AppBorderRadius.allXs,
              ),
              child: Text(
                key == 'tags' && !item.startsWith('#') ? '#$item' : item,
                style: textTheme.labelSmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
        ],
      );
    }
    return Text(
      '$value',
      style: textTheme.bodySmall?.copyWith(
        color: cs.onSurfaceVariant,
        height: 1.45,
      ),
    );
  }
}

/// `[[目标|别名]]` / `[[目标#标题]]` → 可点击的 `a` 元素。
class _WikilinkSyntax extends md.InlineSyntax {
  _WikilinkSyntax() : super(r'\[\[([^\[\]\n]+)\]\]');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final raw = match.group(1)!.trim();
    if (raw.isEmpty) return true;
    final bar = raw.indexOf('|');
    final target = (bar < 0 ? raw : raw.substring(0, bar)).trim();
    final alias = bar < 0 ? '' : raw.substring(bar + 1).trim();
    if (target.isEmpty) return true;
    final label = alias.isNotEmpty ? alias : target;
    final el = md.Element('a', [md.Text(label)])
      ..attributes['href'] =
          '$kNxKnWikilinkScheme${Uri.encodeComponent(target)}';
    parser.addNode(el);
    return true;
  }
}

/// `![[图片.png]]` / `![[图片.png|300]]` → `img` 元素（交给 sizedImageBuilder）；
/// `![[笔记]]` → 当可点的内部链接（与 `[[笔记]]` 一样，只是带嵌入记号）。
class _ObsidianEmbedSyntax extends md.InlineSyntax {
  _ObsidianEmbedSyntax() : super(r'!\[\[([^\[\]\n]+)\]\]');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final raw = match.group(1)!.trim();
    if (raw.isEmpty) return true;
    final bar = raw.indexOf('|');
    final target = (bar < 0 ? raw : raw.substring(0, bar)).trim();
    final alias = bar < 0 ? '' : raw.substring(bar + 1).trim();
    if (target.isEmpty) return true;

    if (nxknLooksLikeImagePath(target)) {
      var dims = '';
      var alt = '';
      if (alias.isNotEmpty) {
        final wm = RegExp(r'^(\d+)(?:x(\d+))?$').firstMatch(alias);
        if (wm != null) {
          // flutter_markdown 的图片语法把 `#宽x高` 当尺寸；借它把 Obsidian
          // `|300` 的宽度写进来，省得另开一条尺寸通道。
          dims = '#${wm.group(1)}x${wm.group(2) ?? ''}';
        } else {
          alt = alias;
        }
      }
      final src = '${Uri.encodeComponent(target)}$dims';
      final el = md.Element('img', [])
        ..attributes['src'] = src
        ..attributes['alt'] = alt.isEmpty ? target.split('/').last : alt;
      parser.addNode(el);
      return true;
    }

    final label = alias.isNotEmpty ? alias : target;
    final el = md.Element('a', [md.Text(label)])
      ..attributes['href'] =
          '$kNxKnWikilinkScheme${Uri.encodeComponent(target)}';
    parser.addNode(el);
    return true;
  }
}

/// 与 nx-kn 笔记页协调的 Markdown 样式表：正文 15 / 1.72 行高，标题逐级收小，
/// 行内码 primary 淡底，代码块与引用块用 surface 层次而不是硬边框。
MarkdownStyleSheet nxknMarkdownStyleSheet(BuildContext context) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  final text = theme.textTheme;
  final p = (text.bodyMedium ?? const TextStyle(fontSize: 15)).copyWith(
    fontSize: 15,
    height: 1.72,
    color: cs.onSurface,
  );
  return MarkdownStyleSheet(
    p: p,
    pPadding: EdgeInsets.zero,
    a: TextStyle(
      color: cs.primary,
      fontWeight: FontWeight.w500,
      decoration: TextDecoration.underline,
      decorationColor: cs.primary.withValues(alpha: 0.45),
    ),
    em: const TextStyle(fontStyle: FontStyle.italic),
    strong: const TextStyle(fontWeight: FontWeight.w700),
    del: const TextStyle(decoration: TextDecoration.lineThrough),
    code: TextStyle(
      fontFamily: 'monospace',
      fontSize: 13.5,
      color: cs.primary,
      backgroundColor: cs.primary.withValues(alpha: 0.07),
    ),
    codeblockPadding: const EdgeInsets.all(AppSpacing.sm),
    codeblockDecoration: BoxDecoration(
      color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
      borderRadius: AppBorderRadius.allMd,
      border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
    ),
    blockSpacing: 12,
    h1: (text.headlineMedium ?? const TextStyle()).copyWith(
      fontSize: 24,
      fontWeight: FontWeight.w700,
      height: 1.35,
      color: cs.onSurface,
    ),
    h1Padding: const EdgeInsets.only(top: 6, bottom: 2),
    h2: (text.headlineSmall ?? const TextStyle()).copyWith(
      fontSize: 20,
      fontWeight: FontWeight.w700,
      height: 1.35,
      color: cs.onSurface,
    ),
    h2Padding: const EdgeInsets.only(top: 4, bottom: 2),
    h3: (text.titleLarge ?? const TextStyle()).copyWith(
      fontSize: 17.5,
      fontWeight: FontWeight.w600,
      height: 1.4,
      color: cs.onSurface,
    ),
    h3Padding: const EdgeInsets.only(top: 2),
    h4: (text.titleMedium ?? const TextStyle()).copyWith(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      color: cs.onSurface,
    ),
    h5: (text.titleSmall ?? const TextStyle()).copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      color: cs.onSurface,
    ),
    h6: (text.bodyMedium ?? const TextStyle()).copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      color: cs.onSurfaceVariant,
    ),
    blockquote: p.copyWith(color: cs.onSurfaceVariant, height: 1.62),
    blockquotePadding: const EdgeInsets.fromLTRB(
      AppSpacing.sm,
      6,
      AppSpacing.xs,
      6,
    ),
    blockquoteDecoration: BoxDecoration(
      color: cs.surfaceContainerLow.withValues(alpha: 0.65),
      border: Border(
        left: BorderSide(color: cs.primary.withValues(alpha: 0.55), width: 3),
      ),
      borderRadius: AppBorderRadius.allSm,
    ),
    listIndent: 22,
    listBullet: p.copyWith(
      fontSize: 15,
      height: 1.72,
      color: cs.onSurfaceVariant,
    ),
    listBulletPadding: const EdgeInsets.only(right: 6),
    horizontalRuleDecoration: BoxDecoration(
      border: Border(
        top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.7)),
      ),
    ),
    tableHead: p.copyWith(
      fontSize: 13.5,
      fontWeight: FontWeight.w700,
      height: 1.5,
    ),
    tableBody: p.copyWith(fontSize: 13.5, height: 1.55),
    tableHeadAlign: TextAlign.left,
    tableBorder: TableBorder.all(
      color: cs.outlineVariant.withValues(alpha: 0.6),
    ),
    tablePadding: const EdgeInsets.only(
      top: AppSpacing.xs,
      bottom: AppSpacing.xs,
    ),
    tableCellsPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    tableColumnWidth: const IntrinsicColumnWidth(),
    checkbox: TextStyle(fontSize: 18, color: cs.primary),
    img: p,
  );
}
