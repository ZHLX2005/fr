import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaodouzi_fr/api/mnws/mnws.dart';
import 'package:xiaodouzi_fr/lab/demos/mnws/nxkn/nxkn_notes_page.dart';

/// 容器页的真实装配测试：假 mn-ws 桥（MockClient 顶替 nx-kn 的 HTTP 接口）
/// → NxKnNotesPage 渲染 → 打开笔记 → 改字保存（乐观锁）→ 红链预演 → 创建 → AI 触发。
///
/// 钉的是页面与适配层的**接线**：请求真的发出去、返回真的进到界面状态；
/// 不是只测数据类。接口语义本身由 nxkn_api_test.dart 与 nx-kn 的 295 条单测覆盖。
void main() {
  testWidgets('nx-kn 笔记容器页：目录 → 编辑保存 → RPress 红链预演/创建 → AI 触发', (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final calls = <String>[];
    final bodies = <String, Map<String, dynamic>>{};
    var content = '# A\n\n[[bbb]]\n';
    var sha = 'sha-1';
    var newContent = '';
    var rev = 1;

    http.Response json(Object data, {int status = 200}) => http.Response(
      jsonEncode({'ok': true, 'data': data}),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

    final client = MockClient((req) async {
      final path = req.url.path;
      calls.add('${req.method} $path');
      Map<String, dynamic> body() =>
          (jsonDecode(req.body) as Map).cast<String, dynamic>();

      switch (path) {
        case '/api/obsidian/vaults':
          return json({
            'status': 'ok',
            'configured': true,
            'vault': r'D:\vault',
            'count': 1,
            'vaults': [
              {
                'path': r'D:\vault',
                'name': 'note',
                'source': 'store',
                'isObsidian': true,
                'current': true,
              },
            ],
          });
        case '/api/settings':
          return json({
            'status': 'ok',
            'settings': {'aiCommand': 'claude -p {prompt}'},
          });
        case '/api/obsidian/tree':
          final dir = req.url.queryParameters['dir'] ?? '';
          final entries = dir == 'A'
              ? [
                  {
                    'name': 'bbb.md',
                    'path': 'A/bbb.md',
                    'kind': 'note',
                    'ext': 'md',
                    'size': 30,
                  },
                ]
              : [
                  {
                    'name': 'A.md',
                    'path': 'A.md',
                    'kind': 'note',
                    'ext': 'md',
                    'size': content.length,
                  },
                  {
                    'name': 'A',
                    'path': 'A',
                    'kind': 'dir',
                    'ext': '',
                    'childCount': 1,
                  },
                ];
          return json({
            'status': 'ok',
            'configured': true,
            'vault': r'D:\vault',
            'dir': dir,
            'count': entries.length,
            'entries': entries,
          });
        case '/api/obsidian/note':
          if (req.method == 'GET') {
            final file = req.url.queryParameters['file'];
            if (file == 'A/bbb.md') {
              return json({
                'status': 'ok',
                'configured': true,
                'vault': r'D:\vault',
                'file': 'A/bbb.md',
                'path': r'D:\vault\A\bbb.md',
                'total': 2,
                'bytes': 30,
                'content': '# bbb\n\n',
                'sha256': 'sha-bbb',
              });
            }
            if (file == 'B.md') {
              return json({
                'status': 'ok',
                'configured': true,
                'vault': r'D:\vault',
                'file': 'B.md',
                'path': r'D:\vault\B.md',
                'total': 3,
                'bytes': newContent.length,
                'content': newContent,
                'sha256': 'sha-new-2',
              });
            }
            return json({
              'status': 'ok',
              'configured': true,
              'vault': r'D:\vault',
              'file': 'A.md',
              'path': r'D:\vault\A.md',
              'total': 2,
              'bytes': content.length,
              'content': content,
              'sha256': sha,
            });
          }
          final b = body();
          bodies['write:${b['file']}'] = b;
          if (b['file'] == 'B.md') {
            newContent = '${b['content']}';
            return json({
              'status': 'ok',
              'configured': true,
              'vault': r'D:\vault',
              'file': 'B.md',
              'path': r'D:\vault\B.md',
              'created': true,
              'bytes': newContent.length,
              'sha256': 'sha-new-1',
              'total': 3,
            });
          }
          rev++;
          sha = 'sha-$rev';
          content = '${b['content']}';
          return json({
            'status': 'ok',
            'configured': true,
            'vault': r'D:\vault',
            'file': b['file'],
            'path': 'D:\\vault\\${b['file']}',
            'created': false,
            'bytes': content.length,
            'sha256': sha,
            'total': 2,
          });
        case '/api/obsidian/repair':
          final b = body();
          bodies[b['dry-run'] == true ? 'repair-plan' : 'repair-apply'] = b;
          final dry = b['dry-run'] == true;
          return json({
            'status': 'ok',
            'configured': true,
            'vault': r'D:\vault',
            'dryRun': dry,
            'unresolved': 1,
            'count': 1,
            'created': dry ? 0 : 1,
            'planned': dry ? 1 : 0,
            'targets': [
              {
                'link': 'bbb',
                'source': 'A.md',
                'target': 'A/bbb.md',
                'created': !dry,
              },
            ],
            'skipped': <Object>[],
            'note': 'RPress 文件夹语法：A.md 的 [[bbb]] → A/bbb.md',
          });
        case '/api/obsidian/ai':
          bodies['ai'] = body();
          return json({
            'status': 'ok',
            'configured': true,
            'vault': r'D:\vault',
            'command': 'claude -p 修复红链',
            'exitCode': 0,
            'ok': true,
            'elapsedMs': 120,
            'stdout': '已创建 A/bbb.md',
            'stderr': '',
            'error': null,
            'prompt': '修复红链',
          });
      }
      return http.Response(
        jsonEncode({'ok': false, 'error': 'unexpected ${req.method} $path'}),
        404,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final endpoint = MnWsEndpoint(
      client: client,
      baseUrl: 'http://mws.test',
      grantReader: () async => const MnWsGrant(
        token: 'device-token',
        userId: '5',
        email: '',
        nickname: '管理员',
        clientId: 'fr-mn-ws',
        deviceName: 'FR',
        tokenExpiresAt: 99999999999999,
      ),
    );
    final target = MnWsAppTarget(
      pc: const MnWsPcGroup(
        bridgeId: 'pc-1',
        name: '测试电脑',
        userId: '5',
        connectedAt: '2026-12-23T00:00:00Z',
        apps: [],
      ),
      pcApp: const MnWsPcApp(
        app: 'nx-kn',
        title: 'nx-kn',
        port: 7879,
        base: null,
        bridgeId: 'pc-1',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [mnWsEndpointProvider.overrideWithValue(endpoint)],
        child: MaterialApp(home: NxKnNotesPage(target: target)),
      ),
    );
    await tester.pumpAndSettle();

    // 初始化：vaults → settings.aiCommand → tree(根)
    expect(
      calls,
      containsAllInOrder([
        'GET /api/obsidian/vaults',
        'GET /api/settings',
        'GET /api/obsidian/tree',
      ]),
    );
    expect(find.text('nx-kn 笔记'), findsWidgets);
    expect(find.text('A.md'), findsOneWidget);
    expect(find.text('选择一篇笔记开始编辑'), findsOneWidget);

    // 目录 → 打开笔记（先点菜单把侧栏拉出来，与真实操作一致）
    await tester.tap(find.byTooltip('展开目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A.md'));
    await tester.pumpAndSettle();
    expect(find.text('A.md'), findsWidgets); // 侧栏一项 + 主卡路径
    expect(find.text('# A\n\n[[bbb]]\n'), findsOneWidget);

    // 编辑正文并保存（带乐观锁 expectedSha256）
    await tester.enterText(find.byType(TextField), '# A\n\n[[bbb]]\n补一句\n');
    await tester.pump();
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();
    expect(bodies['write:A.md'], {
      'file': 'A.md',
      'content': '# A\n\n[[bbb]]\n补一句\n',
      'expectedSha256': 'sha-1',
      'vault': r'D:\vault',
    });
    expect(find.byTooltip('已保存'), findsOneWidget);

    // 红链预演：出处 A.md → 计划建 A/bbb.md
    await tester.tap(find.text('红链'));
    await tester.pumpAndSettle();
    expect(bodies['repair-plan'], {
      'source': 'A.md',
      'dry-run': true,
      'vault': r'D:\vault',
    });
    expect(find.text('红链扫描（预演）'), findsOneWidget);
    expect(find.text('[[bbb]]'), findsOneWidget);
    expect(find.text('A.md → A/bbb.md'), findsOneWidget);

    // 点「创建 1 篇」→ 真修复
    await tester.tap(find.text('创建 1 篇'));
    await tester.pumpAndSettle();
    expect(bodies['repair-apply'], {'source': 'A.md', 'vault': r'D:\vault'});
    expect(find.text('红链修复完成'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    // AI 触发：默认提示词留空 → 仍带当前文件（与 Web 页同一接口）
    await tester.tap(find.text('AI'));
    await tester.pumpAndSettle();
    expect(find.text('AI 修复红链'), findsOneWidget);
    await tester.tap(find.text('运行'));
    await tester.pumpAndSettle();
    expect(bodies['ai'], {'file': 'A.md', 'vault': r'D:\vault'});
    expect(find.text('AI 命令执行成功'), findsOneWidget);
    expect(find.text('已创建 A/bbb.md'), findsOneWidget);
    await tester.tap(find.text('好'));
    await tester.pumpAndSettle();

    // 新建笔记：内容带与 Web 一致的 frontmatter（creatime / tags / bklink）
    await tester.tap(find.byTooltip('展开目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建笔记'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'B',
    );
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    final created = bodies['write:B.md'];
    expect(created, isNotNull);
    expect(created!['file'], 'B.md');
    final createdText = '${created['content']}';
    expect(createdText, startsWith('---\ncreatime: '));
    expect(createdText, contains('\ntags: []\n'));
    expect(createdText, contains('\nbklink: []\n'));
    expect(createdText, endsWith('\n---\n\n# B\n'));
    expect(find.text('B.md'), findsWidgets);

    // 结束后没有残留异常
    expect(tester.takeException(), isNull);
  });
}
