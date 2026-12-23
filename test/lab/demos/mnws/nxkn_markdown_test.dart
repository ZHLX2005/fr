import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/demos/mnws/nxkn/nxkn_markdown.dart';
import 'package:xiaodouzi_fr/lab/demos/mnws/nxkn/nxkn_markdown_edits.dart';
import 'package:xiaodouzi_fr/lab/demos/mnws/nxkn/nxkn_markdown_image.dart';

/// 1×1 透明 PNG —— 图片加载成功的测试用。
final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// 把预览里所有 SelectableText 的纯文本拼起来（flutter_markdown 在可选中模式下
/// 用 SelectableText 渲染段落），用来断言「渲染出来的样子」而不是内部 AST。
String _previewText(WidgetTester tester) {
  return tester
      .widgetList<SelectableText>(find.byType(SelectableText))
      .map((w) => w.textSpan?.toPlainText() ?? w.data ?? '')
      .join('\n');
}

void main() {
  group('nxknSplitFrontmatter', () {
    test('没有 frontmatter：整篇都是正文', () {
      final fm = nxknSplitFrontmatter('# 标题\n\n正文');
      expect(fm.fields, isEmpty);
      expect(fm.body, '# 标题\n\n正文');
    });

    test('标量 + 行内列表 + 空列表，正文从闭合 --- 之后开始', () {
      final fm = nxknSplitFrontmatter(
        '---\n'
        'creatime: 2026-12-23 10:00:00\n'
        'tags: [a, "b c"]\n'
        'bklink: []\n'
        'title: "Hello: world"\n'
        '---\n'
        '\n# 标题\n',
      );
      expect(fm.fields['creatime'], '2026-12-23 10:00:00');
      expect(fm.fields['tags'], ['a', 'b c']);
      expect(fm.fields['bklink'], isEmpty);
      expect(fm.fields['title'], 'Hello: world');
      expect(fm.body, '\n# 标题\n');
    });

    test('块列表写法（tags: 后跟 - 行）也认', () {
      final fm = nxknSplitFrontmatter(
        '---\ntags:\n  - a\n  - b\ncreatime: 2026-12-23\n---\nbody',
      );
      expect(fm.fields['tags'], ['a', 'b']);
      expect(fm.fields['creatime'], '2026-12-23');
      expect(fm.body, 'body');
    });

    test('CRLF 同样解析', () {
      final fm = nxknSplitFrontmatter('---\r\ntags: [x]\r\n---\r\n正文\r\n');
      expect(fm.fields['tags'], ['x']);
      expect(fm.body, '正文\n');
    });

    test('BOM 开头也能认出 frontmatter', () {
      final fm = nxknSplitFrontmatter('\ufeff---\ntags: [a]\n---\n正文');
      expect(fm.fields['tags'], ['a']);
      expect(fm.body, '正文');
    });

    test('没有闭合 --- 不当 frontmatter，不吞正文', () {
      final fm = nxknSplitFrontmatter('---\nnot frontmatter\n\n身体');
      expect(fm.fields, isEmpty);
      expect(fm.body, '---\nnot frontmatter\n\n身体');
    });
  });

  group('nxknAssetCandidates', () {
    test('先按笔记所在目录，再按 vault 根', () {
      expect(nxknAssetCandidates('img.png', noteFile: 'dir/sub/A.md'), [
        'dir/sub/img.png',
        'img.png',
      ]);
    });

    test('../ 往上退；退到 vault 外的那条被丢弃', () {
      expect(nxknAssetCandidates('../img.png', noteFile: 'dir/sub/A.md'), [
        'dir/img.png',
      ]);
      expect(
        nxknAssetCandidates('../../../../img.png', noteFile: 'dir/A.md'),
        isEmpty,
      );
    });

    test('/ 开头按 vault 根算；%20 还原；反斜杠归一', () {
      expect(nxknAssetCandidates('/assets/a.png', noteFile: 'dir/A.md'), [
        'assets/a.png',
      ]);
      expect(nxknAssetCandidates('assets/my%20a.png'), ['assets/my a.png']);
      expect(nxknAssetCandidates(r'assets\a.png'), ['assets/a.png']);
    });

    test('去掉 # 锚点与 ? 查询', () {
      expect(nxknAssetCandidates('assets/a.png#page=2?x=1'), ['assets/a.png']);
    });

    test('网络地址 / 空串不产生附件候选', () {
      expect(nxknAssetCandidates('https://example.com/a.png'), isEmpty);
      expect(nxknAssetCandidates(''), isEmpty);
    });
  });

  group('图片目标判定', () {
    test('扩展名决定 ![[…]] 是图还是笔记嵌入', () {
      expect(nxknLooksLikeImagePath('assets/a.png'), isTrue);
      expect(nxknLooksLikeImagePath('a.PNG'), isTrue);
      expect(nxknLooksLikeImagePath('a.svg'), isTrue);
      expect(nxknLooksLikeImagePath('a.md'), isFalse);
      expect(nxknLooksLikeImagePath('没有扩展名'), isFalse);
      expect(nxknLooksLikeImagePath('img.png|300'), isTrue);
    });

    test('wikilink scheme 的识别与解码', () {
      final href = '$kNxKnWikilinkScheme${Uri.encodeComponent('A/bbb#标题')}';
      expect(nxknWikilinkTargetOf(href), 'A/bbb#标题');
      expect(nxknWikilinkTargetOf('https://example.com'), isNull);
      expect(nxknWikilinkTargetOf(null), isNull);
    });
  });

  group('NxKnMdEdit：纯文本操作', () {
    TextEditingValue v(String text, {int? start, int? end}) => TextEditingValue(
      text: text,
      selection: start == null
          ? TextSelection.collapsed(offset: text.length)
          : TextSelection(baseOffset: start, extentOffset: end ?? start),
    );

    test('toggleWrap：选区包裹 → 再点解包', () {
      final wrapped = NxKnMdEdit.toggleWrap(v('hello', start: 0, end: 5), '**');
      expect(wrapped.text, '**hello**');
      expect(wrapped.selection.baseOffset, 2);
      expect(wrapped.selection.extentOffset, 7);

      final unwrapped = NxKnMdEdit.toggleWrap(wrapped, '**');
      expect(unwrapped.text, 'hello');
      expect(unwrapped.selection.baseOffset, 0);
      expect(unwrapped.selection.extentOffset, 5);
    });

    test('toggleWrap：选区本身带标记也能解包', () {
      final r = NxKnMdEdit.toggleWrap(v('**hello**', start: 0, end: 9), '**');
      expect(r.text, 'hello');
      expect(r.selection.baseOffset, 0);
      expect(r.selection.extentOffset, 5);
    });

    test('toggleWrap：无选区在光标处插一对标记，光标在中间', () {
      final r = NxKnMdEdit.toggleWrap(v('', start: 0), '*');
      expect(r.text, '**');
      expect(r.selection.baseOffset, 1);
      expect(r.selection.isCollapsed, isTrue);
    });

    test('toggleLinePrefix：加列表前缀 → 再点去掉', () {
      final on = NxKnMdEdit.toggleLinePrefix(v('hello', start: 2), '- ');
      expect(on.text, '- hello');
      expect(on.selection.baseOffset, 4, reason: '光标随前缀右移');
      final off = NxKnMdEdit.toggleLinePrefix(
        v(on.text, start: on.selection.baseOffset),
        '- ',
      );
      expect(off.text, 'hello');
      expect(off.selection.baseOffset, 2);
    });

    test('toggleLinePrefix：列表 / 待办 / 有序 / 引用互相切换而不是叠加', () {
      final todo = NxKnMdEdit.toggleLinePrefix(v('- item', start: 3), '- [ ] ');
      expect(todo.text, '- [ ] item');
      expect(todo.selection.baseOffset, 7);

      final ordered = NxKnMdEdit.toggleLinePrefix(todo, '1. ');
      expect(ordered.text, '1. item');

      final quote = NxKnMdEdit.toggleLinePrefix(ordered, '> ');
      expect(quote.text, '> item');

      final off = NxKnMdEdit.toggleLinePrefix(quote, '> ');
      expect(off.text, 'item');
    });

    test('toggleLinePrefix：保留缩进（子项）', () {
      final on = NxKnMdEdit.toggleLinePrefix(v('  sub', start: 5), '- ');
      expect(on.text, '  - sub');
      final off = NxKnMdEdit.toggleLinePrefix(v('  - sub', start: 7), '- ');
      expect(off.text, '  sub');
    });

    test('多行选区：每一行都套前缀，再点一次全部去掉', () {
      final on = NxKnMdEdit.toggleLinePrefix(
        v('a\nb\nc', start: 0, end: 5),
        '- ',
      );
      expect(on.text, '- a\n- b\n- c');
      expect(on.selection.baseOffset, 2, reason: '选区起点落在第一行前缀之后');
      expect(on.selection.extentOffset, 11);

      final off = NxKnMdEdit.toggleLinePrefix(on, '- ');
      expect(off.text, 'a\nb\nc');
      expect(off.selection.baseOffset, 0);
      expect(off.selection.extentOffset, 5);
    });

    test('cycleHeading：无 → # → ## → ### → 无', () {
      var cur = NxKnMdEdit.cycleHeading(v('title', start: 0));
      expect(cur.text, '# title');
      cur = NxKnMdEdit.cycleHeading(cur);
      expect(cur.text, '## title');
      cur = NxKnMdEdit.cycleHeading(cur);
      expect(cur.text, '### title');
      cur = NxKnMdEdit.cycleHeading(cur);
      expect(cur.text, 'title');
    });

    test('insertLink：有选区用选区当文本，并选中 url 占位', () {
      final r = NxKnMdEdit.insertLink(v('看 abc 这里', start: 2, end: 5));
      expect(r.text, '看 [abc](url) 这里');
      expect(r.selection.textInside(r.text), 'url');
    });

    test('insertWikilink：有选区包起来；空选区插 [[目标]] 并选中目标', () {
      final withSel = NxKnMdEdit.insertWikilink(v('abc', start: 0, end: 3));
      expect(withSel.text, '[[abc]]');

      final empty = NxKnMdEdit.insertWikilink(v('', start: 0));
      expect(empty.text, '[[目标]]');
      expect(empty.selection.textInside(empty.text), '目标');
    });

    test('insertBlock：前后各留空行，不跟已有空行叠成三行', () {
      final r = NxKnMdEdit.insertBlock(v('abc', start: 3), '---');
      expect(r.text, 'abc\n\n---');
      expect(r.selection.baseOffset, r.text.length);

      final mid = NxKnMdEdit.insertBlock(v('abc', start: 1), '---');
      expect(mid.text, 'a\n\n---\n\nbc');
      expect(mid.selection.baseOffset, 6);

      final already = NxKnMdEdit.insertBlock(v('a\n\n', start: 3), '---');
      expect(already.text, 'a\n\n---');
    });

    test('insertCodeBlock：空选区把光标放到围栏中间那行', () {
      final r = NxKnMdEdit.insertCodeBlock(v('', start: 0));
      expect(r.text, '```\n\n```');
      expect(r.selection.baseOffset, 4);
    });

    test('insertImage：vault 路径用 ![[…]]，网络链接用标准 Markdown', () {
      expect(
        NxKnMdEdit.insertImage(v('', start: 0), 'assets/a.png').text,
        '![[assets/a.png]]',
      );
      expect(
        NxKnMdEdit.insertImage(v('', start: 0), r'assets\a b.png').text,
        '![[assets/a b.png]]',
      );
      expect(
        NxKnMdEdit.insertImage(
          v('', start: 0),
          'https://example.com/a.png',
        ).text,
        '![a.png](https://example.com/a.png)',
      );
    });
  });

  group('NxKnMarkdown：渲染', () {
    testWidgets('frontmatter 画属性卡；标题/加粗/任务列表/双链都能渲染', (tester) async {
      String? tapped;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NxKnMarkdown(
              data:
                  '---\n'
                  'creatime: 2026-12-23 10:00:00\n'
                  'tags: [flutter, obsidian]\n'
                  '---\n'
                  '\n'
                  '# 标题\n'
                  '\n'
                  '**加粗** 和 `code`\n'
                  '\n'
                  '- [ ] 待办\n'
                  '\n'
                  '[[bbb]]\n',
              onWikilink: (t) => tapped = t,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 属性卡
      expect(find.text('属性'), findsOneWidget);
      expect(find.text('creatime'), findsOneWidget);
      expect(find.text('2026-12-23 10:00:00'), findsOneWidget);
      expect(find.text('#flutter'), findsOneWidget);
      expect(find.text('#obsidian'), findsOneWidget);

      // 正文：渲染后不应再有原始 --- / # 标记
      final body = _previewText(tester);
      expect(body, contains('标题'));
      expect(body, isNot(contains('# 标题')));
      expect(body, contains('加粗'));
      expect(body, contains('待办'));
      expect(body, contains('bbb'));
      expect(body, isNot(contains('[[bbb]]')));

      // 点双链：单独一行里点文字中心即可命中链接 span
      await tester.tap(find.text('bbb'));
      await tester.pump();
      expect(tapped, 'bbb');
    });

    testWidgets('双链别名与 Obsidian 笔记嵌入都转成可点链接', (tester) async {
      final tapped = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NxKnMarkdown(
              data: '[[目标|别名]]\n\n![[另一篇笔记]]\n',
              onWikilink: tapped.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('别名'), findsOneWidget);
      expect(find.text('另一篇笔记'), findsOneWidget);
      await tester.tap(find.text('别名'));
      await tester.pump();
      await tester.tap(find.text('另一篇笔记'));
      await tester.pump();
      expect(tapped, ['目标', '另一篇笔记']);
    });

    testWidgets('普通 Markdown 链接走 onTapLink', (tester) async {
      String? href;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NxKnMarkdown(
              data: '[官网](https://example.com)\n',
              onTapLink: (text, h, title) => href = h,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('官网'));
      await tester.pump();
      expect(href, 'https://example.com');
    });

    testWidgets('图片：![[a.png|300]] 与 ![alt](b.png) 都经 loader 取字节并画出', (
      tester,
    ) async {
      final calls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: NxKnMarkdown(
                data:
                    '![[assets/我的 图.png|300]]\n\n'
                    '![说明](assets/b.png)\n',
                imageLoader: (src) async {
                  calls.add(src);
                  return _tinyPng;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(calls, ['assets/我的 图.png', 'assets/b.png']);
      expect(find.byType(NxKnMarkdownImage), findsNWidgets(2));
      expect(find.byType(Image), findsNWidgets(2));
      final first = tester.widget<NxKnMarkdownImage>(
        find.byType(NxKnMarkdownImage).first,
      );
      expect(first.width, 300, reason: '![[…|300]] 的宽度要传给图片');
      expect(first.alt, '我的 图.png');
    });

    testWidgets('图片失败：给失败态 + 重试；点按重试会重新取（失败不连累正文）', (tester) async {
      var attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NxKnMarkdown(
              data: '正文在\n\n![截图](assets/a.png)\n\n后面的字\n',
              imageLoader: (src) async {
                attempts++;
                if (attempts == 1) throw StateError('404');
                return _tinyPng;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(attempts, 1);
      expect(find.textContaining('图片加载失败'), findsOneWidget);
      expect(_previewText(tester), contains('后面的字'));
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.byType(Image), findsOneWidget);
      expect(find.textContaining('图片加载失败'), findsNothing);
    });

    testWidgets('点图片进入全屏查看器（可缩放）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NxKnMarkdown(
              data: '![图](assets/a.png)\n',
              imageLoader: (_) async => _tinyPng,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      expect(find.byType(NxKnImageViewer), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('图'), findsOneWidget);
    });

    testWidgets('空内容不渲染空白列', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: NxKnMarkdown(data: '   \n')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownBody), findsNothing);
    });
  });

  group('NxKnMarkdownToolbar', () {
    testWidgets('工具条按钮把选区包成 Markdown 并保持焦点在输入框', (tester) async {
      final controller = TextEditingController(text: 'hello');
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextField(controller: controller, focusNode: focus),
                NxKnMarkdownToolbar(controller: controller, focusNode: focus),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('粗体'));
      await tester.pump();
      expect(controller.text, '**hello**');
      expect(focus.hasFocus, isTrue);

      // 当前行加列表前缀
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
      await tester.tap(find.byTooltip('待办清单'));
      await tester.pump();
      expect(controller.text, '- [ ] **hello**');
    });

    testWidgets('插入图片按钮把动作委托给页面', (tester) async {
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      var tapped = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NxKnMarkdownToolbar(
              controller: controller,
              focusNode: focus,
              onInsertImage: () async {
                tapped++;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('插入图片'));
      await tester.pump();
      expect(tapped, 1);
    });
  });
}
