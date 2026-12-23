import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaodouzi_fr/api/mnws/mnws.dart';
import 'package:xiaodouzi_fr/lab/demos/mnws/nxkn/nxkn_markdown_image.dart';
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
    await tester.tap(find.byTooltip('AI 修复红链'));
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

  testWidgets('nx-kn 正文：编辑工具条 + 预览渲染（frontmatter / 双链 / vault 图片）', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tinyPng = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    final calls = <String>[];
    final noteGets = <String>[];
    final assetRequests = <String>[];
    const original =
        '---\n'
        'creatime: 2026-12-23 10:00:00\n'
        'tags: [demo]\n'
        '---\n'
        '\n'
        '# 标题\n'
        '\n'
        '**重点** 在这里\n'
        '\n'
        '![[assets/a.png|300]]\n'
        '\n'
        '[[bbb]]\n';
    const bbbNote = '# bbb\n\n这是 bbb 的正文\n';

    http.Response json(Object data, {int status = 200}) => http.Response(
      jsonEncode({'ok': true, 'data': data}),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    http.Response notFound(String what) => http.Response(
      jsonEncode({'ok': false, 'error': '找不到 $what'}),
      404,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

    final client = MockClient((req) async {
      final path = req.url.path;
      calls.add('${req.method} $path');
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
            'settings': {'aiCommand': ''},
          });
        case '/api/obsidian/tree':
          return json({
            'status': 'ok',
            'configured': true,
            'vault': r'D:\vault',
            'dir': '',
            'count': 2,
            'entries': [
              {
                'name': 'A.md',
                'path': 'A.md',
                'kind': 'note',
                'ext': 'md',
                'size': original.length,
              },
              {
                'name': 'cover.png',
                'path': 'cover.png',
                'kind': 'attachment',
                'ext': 'png',
                'size': 68,
              },
            ],
          });
        case '/api/obsidian/note':
          final file = req.url.queryParameters['file'] ?? '';
          noteGets.add(file);
          if (file == 'A.md') {
            return json({
              'status': 'ok',
              'configured': true,
              'vault': r'D:\vault',
              'file': 'A.md',
              'path': r'D:\vault\A.md',
              'total': original.split('\n').length,
              'bytes': original.length,
              'content': original,
              'sha256': 'sha-a',
            });
          }
          if (file == 'bbb.md') {
            return json({
              'status': 'ok',
              'configured': true,
              'vault': r'D:\vault',
              'file': 'bbb.md',
              'path': r'D:\vault\bbb.md',
              'total': bbbNote.split('\n').length,
              'bytes': bbbNote.length,
              'content': bbbNote,
              'sha256': 'sha-bbb',
            });
          }
          return notFound(file);
        case '/api/obsidian/asset':
          final file = req.url.queryParameters['file'] ?? '';
          assetRequests.add(file);
          if (file == 'assets/a.png' ||
              file == 'assets/b.png' ||
              file == 'cover.png') {
            return http.Response.bytes(
              tinyPng,
              200,
              headers: {'content-type': 'image/png'},
            );
          }
          return http.Response('not found', 404);
        case '/api/obsidian/repair':
          return json({
            'status': 'ok',
            'configured': true,
            'vault': r'D:\vault',
            'dryRun': true,
            'unresolved': 0,
            'count': 0,
            'created': 0,
            'planned': 0,
            'targets': <Object>[],
            'skipped': <Object>[],
            'note': '',
          });
      }
      return notFound('${req.method} $path');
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

    // 展开侧栏，打开 A.md
    await tester.tap(find.byTooltip('展开目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A.md'));
    await tester.pumpAndSettle();
    expect(noteGets, contains('A.md'));

    // 编辑工具条：选中「标题」→ 粗体
    final field = tester.widget<TextField>(find.byType(TextField));
    final controller = field.controller!;
    final titleAt = controller.text.indexOf('标题');
    controller.selection = TextSelection(
      baseOffset: titleAt,
      extentOffset: titleAt + '标题'.length,
    );
    await tester.pump();
    await tester.tap(find.byTooltip('粗体'));
    await tester.pump();
    expect(controller.text, contains('# **标题**'));

    // 插入图片：工具条 → 弹选图层（列出笔记目录里的图片附件）→ 点 cover.png 即插
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    await tester.tap(find.byTooltip('插入图片'));
    await tester.pumpAndSettle();
    expect(find.text('vault 根目录 里的图片（1）'), findsOneWidget);
    expect(find.text('cover.png'), findsWidgets); // 侧栏列表 + 选图层各一处
    expect(find.text('手动输入路径 / 链接'), findsOneWidget);
    await tester.tap(find.text('cover.png').last);
    await tester.pumpAndSettle();
    expect(controller.text, contains('![[cover.png]]'));

    // 切到预览：frontmatter 属性卡 + Markdown 渲染 + 两张 vault 图片经 asset 接口取回
    await tester.tap(find.byTooltip('预览'));
    await tester.pumpAndSettle();
    expect(find.text('属性'), findsOneWidget);
    expect(find.text('#demo'), findsOneWidget);
    expect(find.byType(NxKnMarkdownImage), findsNWidgets(2));
    expect(find.byType(Image), findsNWidgets(2));
    expect(assetRequests, containsAll(['assets/a.png', 'cover.png']));
    expect(
      assetRequests.where((f) => f == 'assets/a.png').length,
      1,
      reason: '同一张图在预览里只取一次',
    );
    final rendered = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((w) => w.textSpan?.toPlainText() ?? w.data ?? '')
        .join('\n');
    expect(rendered, contains('标题'));
    expect(rendered, isNot(contains('# **标题**')));
    expect(rendered, contains('重点'));
    expect(rendered, isNot(contains('creatime:')));

    // 编辑 ↔ 预览来回切：图片走缓存，不重复打 asset 接口
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.byTooltip('预览'));
    await tester.pumpAndSettle();
    expect(assetRequests.where((f) => f == 'assets/a.png').length, 1);
    expect(assetRequests.where((f) => f == 'cover.png').length, 1);

    // 点双链：A.md 的 [[bbb]] 先试 RPress 的 A/bbb.md（404），再试 bbb.md 打开
    // （前面工具条改过正文，跳转前会问是否丢弃修改）
    await tester.tap(find.text('bbb'));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的修改'), findsOneWidget);
    await tester.tap(find.text('丢弃修改'));
    await tester.pumpAndSettle();
    expect(noteGets, containsAllInOrder(['A.md', 'A/bbb.md', 'bbb.md']));
    final afterNav = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((w) => w.textSpan?.toPlainText() ?? w.data ?? '')
        .join('\n');
    expect(afterNav, contains('这是 bbb 的正文'));

    expect(tester.takeException(), isNull);
  });

  testWidgets('返回栈（正文→侧栏→退出）+ 单一 AI 触发 + 空 AI 命令进设置 + 侧栏设置入口', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final calls = <String>[];
    http.Response json(Object data, {int status = 200}) => http.Response(
      jsonEncode({'ok': true, 'data': data}),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    final client = MockClient((req) async {
      final path = req.url.path;
      calls.add('${req.method} $path');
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
            'settings': {'aiCommand': ''},
          });
        case '/api/obsidian/tree':
          return json({
            'status': 'ok',
            'configured': true,
            'vault': r'D:\vault',
            'dir': '',
            'count': 1,
            'entries': [
              {
                'name': 'A.md',
                'path': 'A.md',
                'kind': 'note',
                'ext': 'md',
                'size': 6,
              },
            ],
          });
      }
      return http.Response(
        jsonEncode({'ok': false, 'error': 'unexpected ${req.method} $path'}),
        404,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mnWsEndpointProvider.overrideWithValue(_nxknTestEndpoint(client)),
        ],
        child: MaterialApp(home: _NxKnHost(target: _nxknTestTarget())),
      ),
    );
    await tester.tap(find.text('打开笔记页'));
    await tester.pumpAndSettle();
    expect(find.byType(NxKnNotesPage), findsOneWidget);

    // 全页只留一个 AI 触发钮（顶部浮动动作）；正文头 / 底栏的 AI 配置都撤了
    expect(find.byTooltip('AI 修复红链'), findsOneWidget);
    expect(find.text('配置 AI'), findsNothing);
    expect(find.text('AI'), findsNothing);
    expect(find.textContaining('AI 命令未配置'), findsNothing);

    // 第一次系统返回：正文里按返回先拉出左侧栏，不退出本页
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(NxKnNotesPage), findsOneWidget);
    expect(find.byTooltip('收起目录'), findsOneWidget);

    // 侧栏已开时再按返回：退出本页回到宿主
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(NxKnNotesPage), findsNothing);
    expect(find.text('打开笔记页'), findsOneWidget);

    // 再进一页：AI 命令为空时点唯一触发钮 → 直接进设置页（不再弹配置对话框）
    await tester.tap(find.text('打开笔记页'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('AI 修复红链'));
    await tester.pumpAndSettle();
    expect(find.text('AI 命令模板'), findsOneWidget);
    expect(find.text('未配置'), findsOneWidget);
    expect(find.text('AI 修复红链'), findsNothing, reason: '没有弹 AI 提示词对话框');
    expect(find.text('先在设置里配置 AI 命令模板'), findsOneWidget);

    // 设置页里按返回：先退回笔记主界面
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('AI 命令模板'), findsNothing);
    expect(find.text('选择一篇笔记开始编辑'), findsOneWidget);

    // 等 SnackBar 自动收掉（它浮在底部，会挡住侧栏底部的设置按钮）
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    // 侧栏的「设置」入口：点击后右侧主卡展示配置；顶部 ✓ 完成回到主界面
    await tester.tap(find.byTooltip('展开目录'));
    await tester.pumpAndSettle();
    expect(find.text('设置'), findsOneWidget);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('展开目录'), findsOneWidget, reason: '侧栏收起露出主卡');
    expect(find.text('AI 命令模板'), findsOneWidget);
    expect(find.byTooltip('完成'), findsOneWidget);
    await tester.tap(find.byTooltip('完成'));
    await tester.pumpAndSettle();
    expect(find.text('AI 命令模板'), findsNothing);
    expect(find.text('选择一篇笔记开始编辑'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页：AI 命令预填→保存调 settings.set；vault 列表可切换', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var aiCommand = 'claude -p {prompt}';
    final settingsWrites = <Map<String, dynamic>>[];
    final treeVaults = <String?>[];
    http.Response json(Object data, {int status = 200}) => http.Response(
      jsonEncode({'ok': true, 'data': data}),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    final client = MockClient((req) async {
      final path = req.url.path;
      switch (path) {
        case '/api/obsidian/vaults':
          return json({
            'status': 'ok',
            'configured': true,
            'vault': r'D:\vault',
            'count': 2,
            'vaults': [
              {
                'path': r'D:\vault',
                'name': 'note',
                'source': 'store',
                'isObsidian': true,
                'current': true,
              },
              {
                'path': r'D:\other',
                'name': 'other',
                'source': 'kb',
                'isObsidian': false,
                'current': false,
              },
            ],
          });
        case '/api/settings':
          if (req.method == 'GET') {
            return json({
              'status': 'ok',
              'settings': {'aiCommand': aiCommand},
            });
          }
          final body = (jsonDecode(req.body) as Map).cast<String, dynamic>();
          settingsWrites.add(body);
          aiCommand = '${body['aiCommand'] ?? ''}';
          return json({
            'status': 'ok',
            'settings': {'aiCommand': aiCommand},
          });
        case '/api/obsidian/tree':
          treeVaults.add(req.url.queryParameters['vault']);
          return json({
            'status': 'ok',
            'configured': true,
            'vault': req.url.queryParameters['vault'] ?? r'D:\vault',
            'dir': '',
            'count': 0,
            'entries': <Object>[],
          });
      }
      return http.Response(
        jsonEncode({'ok': false, 'error': 'unexpected ${req.method} $path'}),
        404,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mnWsEndpointProvider.overrideWithValue(_nxknTestEndpoint(client)),
        ],
        child: MaterialApp(home: NxKnNotesPage(target: _nxknTestTarget())),
      ),
    );
    await tester.pumpAndSettle();

    // 侧栏 → 设置
    await tester.tap(find.byTooltip('展开目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('AI 命令模板'), findsOneWidget);
    expect(find.text('已配置'), findsOneWidget);
    final settingsField = tester.widget<TextField>(find.byType(TextField));
    expect(settingsField.controller!.text, 'claude -p {prompt}');

    // 改命令 → 保存：调 settings.set，提示已保存
    await tester.enterText(
      find.byType(TextField),
      'claude -p {prompt} --extra',
    );
    await tester.tap(find.text('保存 AI 命令'));
    await tester.pumpAndSettle();
    expect(settingsWrites, [
      {'aiCommand': 'claude -p {prompt} --extra'},
    ]);
    expect(find.text('AI 命令已保存'), findsOneWidget);

    // 仓库卡：列出两个 vault，当前带勾；点 other 切换（树按新 vault 重拉）
    expect(find.text('note'), findsWidgets); // 侧栏 vault 选择器 + 设置卡各一处
    expect(find.text('other'), findsOneWidget);
    await tester.tap(find.text('other'));
    await tester.pumpAndSettle();
    expect(treeVaults, contains(r'D:\other'));
    expect(find.textContaining('当前：other'), findsOneWidget);
    expect(find.text('AI 命令模板'), findsOneWidget, reason: '切 vault 后仍留在设置页');
    expect(tester.takeException(), isNull);
  });
}

/// 宿主页：点按钮把 NxKnNotesPage push 进路由栈 —— 给「系统返回键」测试留一层可退的路由。
class _NxKnHost extends StatelessWidget {
  const _NxKnHost({required this.target});

  final MnWsAppTarget target;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ElevatedButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => NxKnNotesPage(target: target),
            ),
          ),
          child: const Text('打开笔记页'),
        ),
      ),
    );
  }
}

MnWsEndpoint _nxknTestEndpoint(MockClient client) => MnWsEndpoint(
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

MnWsAppTarget _nxknTestTarget() => const MnWsAppTarget(
  pc: MnWsPcGroup(
    bridgeId: 'pc-1',
    name: '测试电脑',
    userId: '5',
    connectedAt: '2026-12-23T00:00:00Z',
    apps: [],
  ),
  pcApp: MnWsPcApp(
    app: 'nx-kn',
    title: 'nx-kn',
    port: 7879,
    base: null,
    bridgeId: 'pc-1',
  ),
);
