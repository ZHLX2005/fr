import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/demos/mnws/nxkn/nxkn_icons.dart';

const _icons = [
  'ai-repair',
  'link-break',
  'edit',
  'preview',
  'save',
  'settings',
  'mark',
  'empty',
];

void main() {
  group('nxKnColorizeSvg', () {
    test('把两处占位色换成主题色（含大写 / 小写）', () {
      const svg =
          '<svg><path stroke="#2B3445"/><path fill="#5B7CFA"/>'
          '<path stroke="#2b3445"/><path fill="#5b7cfa"/></svg>';
      final out = nxKnColorizeSvg(
        svg,
        ink: const Color(0xFF112233),
        accent: const Color(0x80445566),
      );
      expect(out, isNot(contains('#2B3445')));
      expect(out, isNot(contains('#5B7CFA')));
      expect('#112233'.allMatches(out).length, 2);
      expect(
        '#44556680'.allMatches(out).length,
        2,
        reason: '半透明色输出 8 位 #RRGGBBAA',
      );
    });
  });

  group('nx-kn 定制 SVG 图标资产', () {
    test('每个图标资产存在、是矢量稿且不含 <text>（flutter_svg 不支持）', () {
      for (final name in _icons) {
        final file = File('assets/nxkn-icons/$name.svg');
        expect(file.existsSync(), isTrue, reason: '缺资产 $name.svg');
        final text = file.readAsStringSync();
        expect(text, contains('<svg'));
        expect(text, contains('#2B3445'), reason: '$name 缺主轮廓占位色');
        expect(text, contains('#5B7CFA'), reason: '$name 缺强调点占位色');
        expect(text, isNot(contains('<text')));
      }
    });

    testWidgets('全部图标可按主题色渲染成 SvgPicture', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Wrap(
              children: [
                for (final name in _icons)
                  NxKnSvgIcon(name, size: 28, semanticsLabel: name),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NxKnSvgIcon), findsNWidgets(_icons.length));
      expect(find.byType(SvgPicture), findsNWidgets(_icons.length));
      expect(tester.takeException(), isNull);
    });

    testWidgets('资产缺失时退回兜底图标，不抛异常', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NxKnSvgIcon(
              'no-such-icon',
              size: 24,
              fallback: Icons.edit_note_outlined,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.edit_note_outlined), findsOneWidget);
    });
  });
}
