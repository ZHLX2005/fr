import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx_kv_lab/nx_kv_lab.dart';
import 'package:xiaodouzi_fr/api/mnws/mnws_endpoint.dart';
import 'package:xiaodouzi_fr/api/mnws/nxkv/nxkv_api.dart';
import 'package:xiaodouzi_fr/lab/demos/mnws/nxkv_lab/fr_nxkv_host.dart';

/// 面板包接入 fr 的两件事，各一条用例：
///
///   1. 适配器只是转发 —— `FrNxKvHost.transport` 必须把 method/path/query/body
///      原样交给 mnws 桥（应用前缀、令牌、基址都在桥那一层，包不该知道）。
///   2. 包提供的整页能在 fr 的依赖环境里渲染出来 —— 从 fr 的 host 建页面、
///      拉队列、打开一条任务，验证接缝在真实 Flutter 环境（主题、MediaQuery、
///      本地化）下成立，而不只是「编译过」。
void main() {
  test('FrNxKvHost 把每次请求原样交给 mnws 桥', () async {
    final api = _SpyApi();
    final host = FrNxKvHost(api: api, endpoint: _endpoint(), label: 'fr · 本机');

    final envelope = await host.transport('POST', '/api/localtasks/get', {'cwd': '/work/a'}, {'id': 42});

    expect(api.calls, ['POST /api/localtasks/get | {cwd: /work/a} | {id: 42}']);
    expect(envelope, isA<Map>());
  });

  testWidgets('fl 的 host 驱动包提供的整页面板', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: NxKvLabPage(host: FrNxKvHost(api: _SpyApi(), endpoint: _endpoint(), label: 'fr · 本机')),
    ));
    await tester.pumpAndSettle();

    expect(find.text('fr · 本机 · 0.77.0'), findsOneWidget);
    // 侧栏有两层：项目组（移动端）与项目（工程 A）
    expect(find.text('移动端'), findsOneWidget);
    expect(find.text('工程 A'), findsWidgets);

    await tester.tap(find.text('修一下登录'));
    await tester.pumpAndSettle();

    expect(find.text('#42'), findsOneWidget);
    expect(find.textContaining('复现步骤'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点项目组进的是组自己的清单（不是成员清单）', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: NxKvLabPage(host: FrNxKvHost(api: _SpyApi(), endpoint: _endpoint(), label: 'fr · 本机')),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('移动端'));
    await tester.pumpAndSettle();

    expect(find.text('组里的活'), findsOneWidget, reason: '组页列的是组任务');
    expect(find.text('在组里新建'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

MnWsEndpoint _endpoint() => MnWsEndpoint(
      baseUrl: 'http://127.0.0.1:1',
      grantReader: () async => null,
    );

Map<String, Object?> _ok(Object? data) => {'ok': true, 'data': data};

/// 假桥：只记录调用，并按路径回放一份最小可渲染数据。
class _SpyApi extends NxKvApi {
  final calls = <String>[];

  @override
  Future<Object?> sendRaw(
    MnWsEndpoint endpoint,
    String method,
    String path,
    Map<String, String> query,
    Object? body,
  ) async {
    calls.add('$method $path | $query | $body');
    switch (path) {
      case '/api/bootstrap':
        return _ok({
          'app': {'name': 'nx-kv', 'version': '0.77.0'},
          'version': '0.77.0',
          'defaultPort': 7877,
          'projectRoot': '/work',
          'commands': const [],
        });
      case '/api/contract':
        return _ok({'app': 'nx-kv', 'version': '0.77.0', 'hash': contractHash, 'actions': const []});
      case '/api/localtasks':
        return _ok({
          'topics': [
            {
              'key': 'github.com/acme/app',
              'name': '工程 A',
              'cwd': '/work/a',
              'summary': '排队中',
              'waiting': false,
              'pending': 1,
              'claimed': 0,
              'done': 3,
              'total': 4,
              'repo': {'name': '工程 A', 'key': 'github.com/acme/app'},
            },
          ],
          'waiting': 1,
          'settings': {
            'timeoutSec': 600,
            'recommendedSec': 300,
            'maxSec': 1800,
            'ackPromptList': const [],
          },
        });
      case '/api/boards':
        return _ok({
          'boards': [
            {
              'id': 'b_1',
              'key': 'group/mobile',
              'name': '移动端',
              'desc': '手机上的活',
              'repos': [
                {'key': 'github.com/acme/app', 'name': '工程 A'},
              ],
            },
          ],
        });
      case '/api/localtasks/boardtasks':
        return _ok({
          'boards': [
            {
              'id': 'b_1',
              'key': 'group/mobile',
              'name': '移动端',
              'pending': 1,
              'total': 1,
              'tasks': [
                {
                  'id': 7,
                  'status': 'pending',
                  'title': '组里的活',
                  'round': 1,
                  'ready': true,
                  'project': '工程 A',
                  'topicKey': 'github.com/acme/app',
                  'createdAt': '2026-11-30T09:00:00Z',
                  'consumedAt': '',
                  'completedAt': '',
                  'claimedByName': '',
                  'roundSummary': '',
                },
              ],
            },
          ],
        });
      case '/api/localtasks/tasks':
        return _ok({
          'key': query['key'] ?? '',
          'name': '工程 A',
          'cwd': '/work/a',
          'total': 1,
          'tasks': [
            {
              'id': 42,
              'status': 'pending',
              'title': '修一下登录',
              'round': 1,
              'board': '',
              'ready': true,
              'reopenCount': 0,
              'createdAt': '2026-11-30T10:00:00Z',
              'consumedAt': '',
              'completedAt': '',
              'claimedByName': '',
              'roundSummary': '',
            },
          ],
        });
      case '/api/localtasks/item':
        return _ok({
          'id': 42,
          'text': '## 修一下登录\n\n复现步骤：\n\n- 打开登录页\n- 点提交',
          'status': 'pending',
          'round': 1,
          'roundSummary': '',
          'reopenCount': 0,
          'childCount': 0,
          'childRoundCount': 0,
          'createdAt': '2026-11-30T10:00:00Z',
          'consumedAt': '',
          'completedAt': '',
          'doneAt': '',
          'feedback': '',
          'claimedBy': '',
          'claimedByName': '',
          'claimedFrom': 'local',
          'ready': true,
          'blocksFollowing': false,
          'blockBy': const <String>[],
          'deletedAt': '',
          'archivedAt': '',
          'archivedReason': '',
        });
      case '/api/localtasks/get':
        return _ok({'status': 'ok', 'taskId': 42, 'name': '工程 A', 'summary': '排队中'});
      case '/api/localtasks/done':
        return _ok({'status': 'ok', 'completed': true});
    }
    throw StateError('假 transport 没覆盖：$method $path');
  }
}
