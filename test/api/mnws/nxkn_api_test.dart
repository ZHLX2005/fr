import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaodouzi_fr/api/mnws/mnws.dart';
import 'package:xiaodouzi_fr/api/mnws/nxkn/nxkn_api.dart';
import 'package:xiaodouzi_fr/lab/demos/mnws/mnws_app_views.dart';

/// 钉住 fr 侧 **nx-kn 适配层**（`NxKnApi`）的请求形状与信封解包。
///
/// 底下打的是 nx-kn 的同一批 HTTP 接口（Web 编辑页 / CLI 也走它们）：
///   · 路由与动词（`GET /api/obsidian/tree?dir=..&vault=..`、`POST /api/obsidian/note` …）
///   · 统一信封 `{ok, data}`：成功解包、失败抛 [MnWsException]
///   · 附件走二进制通道（`assetBytes`），不会被 JSON 解析吃掉
///   · 都在 mn-ws 桥上：`X-Mn-App: nx-kn` + 目标 PC 的 `bridgeId`
void main() {
  group('NxKnApi', () {
    test('vaults / tree / note 的路径、查询参数与信封解包', () async {
      final calls = <String>[];
      final headers = <Map<String, String>>[];
      final client = MockClient((req) async {
        calls.add(
          '${req.method} ${req.url.path}${req.url.hasQuery ? '?${req.url.query}' : ''}',
        );
        headers.add(req.headers);
        final path = req.url.path;
        if (path == '/api/obsidian/vaults') {
          return _json({
            'ok': true,
            'data': {
              'vaults': [
                {
                  'path': r'D:\vault',
                  'name': 'note',
                  'source': 'store',
                  'isObsidian': true,
                  'current': true,
                },
              ],
            },
          });
        }
        if (path == '/api/obsidian/tree') {
          return _json({
            'ok': true,
            'data': {
              'entries': [
                {
                  'name': 'A.md',
                  'path': 'A.md',
                  'kind': 'note',
                  'ext': 'md',
                  'size': 12,
                  'mtime': '2026-12-23T10:00:00.000Z',
                  'childCount': null,
                },
                {'name': 'A', 'path': 'A', 'kind': 'dir', 'childCount': 1},
              ],
            },
          });
        }
        if (path == '/api/obsidian/note') {
          return _json({
            'ok': true,
            'data': {
              'file': 'A.md',
              'path': r'D:\vault\A.md',
              'content': '# A\n[[bbb]]\n',
              'sha256': 'abc123',
              'total': 3,
              'bytes': 13,
            },
          });
        }
        return _json({
          'ok': false,
          'error': 'unexpected ${req.url}',
        }, status: 404);
      });
      final endpoint = _endpoint(client);
      final api = NxKnApi(pc: 'pc-1');

      final vaults = await api.vaults(endpoint);
      expect(vaults, hasLength(1));
      expect(vaults.first.name, 'note');
      expect(vaults.first.isObsidian, isTrue);
      expect(vaults.first.current, isTrue);

      final entries = await api.tree(endpoint, dir: 'A', vault: r'D:\vault');
      expect(entries, hasLength(2));
      expect(entries[0].isNote, isTrue);
      expect(entries[0].size, 12);
      expect(entries[1].isDir, isTrue);
      expect(entries[1].childCount, 1);

      final note = await api.note(endpoint, file: 'A.md', vault: r'D:\vault');
      expect(note.content, contains('[[bbb]]'));
      expect(note.sha256, 'abc123');

      expect(calls, [
        'GET /api/obsidian/vaults',
        'GET /api/obsidian/tree?dir=A&vault=D%3A%5Cvault',
        'GET /api/obsidian/note?file=A.md&vault=D%3A%5Cvault',
      ]);
      expect(headers.every((h) => h[MnWsConfig.appHeader] == 'nx-kn'), isTrue);
      expect(headers.every((h) => h[MnWsConfig.pcHeader] == 'pc-1'), isTrue);
    });

    test('write / mkdir / move / delete 的 body 与乐观锁字段', () async {
      final bodies = <String, Map<String, dynamic>>{};
      final paths = <String>[];
      final client = MockClient((req) async {
        paths.add('${req.method} ${req.url.path}');
        final body = (jsonDecode(req.body) as Map).cast<String, dynamic>();
        bodies[req.url.path] = body;
        if (req.url.path == '/api/obsidian/note') {
          return _json({
            'ok': true,
            'data': {
              'file': 'A.md',
              'path': r'D:\vault\A.md',
              'created': false,
              'sha256': 'def456',
              'bytes': 13,
              'total': 3,
            },
          });
        }
        return _json({
          'ok': true,
          'data': {'ok': true},
        });
      });
      final endpoint = _endpoint(client);
      final api = NxKnApi(pc: 'pc-1');

      final w = await api.write(
        endpoint,
        file: 'A.md',
        content: '# A\n[[bbb]]\n',
        expectedSha256: 'abc123',
        vault: r'D:\vault',
      );
      expect(w.sha256, 'def456');
      expect(w.created, isFalse);
      expect(bodies['/api/obsidian/note'], {
        'file': 'A.md',
        'content': '# A\n[[bbb]]\n',
        'expectedSha256': 'abc123',
        'vault': r'D:\vault',
      });

      await api.mkdir(endpoint, dir: 'A', vault: r'D:\vault');
      expect(bodies['/api/obsidian/mkdir'], {'dir': 'A', 'vault': r'D:\vault'});

      await api.move(endpoint, from: 'A.md', to: 'B.md');
      expect(bodies['/api/obsidian/move'], {'from': 'A.md', 'to': 'B.md'});

      await api.delete(endpoint, path: 'A', purge: true);
      expect(bodies['/api/obsidian/delete'], {'path': 'A', 'purge': true});

      await api.delete(endpoint, path: 'B.md');
      expect(bodies['/api/obsidian/delete'], {'path': 'B.md', 'purge': false});

      expect(paths, [
        'POST /api/obsidian/note',
        'POST /api/obsidian/mkdir',
        'POST /api/obsidian/move',
        'POST /api/obsidian/delete',
        'POST /api/obsidian/delete',
      ]);
    });

    test('repair（RPress 红链修复）的 dry-run 与结果解析', () async {
      Map<String, dynamic>? sent;
      var dryRun = true;
      final client = MockClient((req) async {
        sent = (jsonDecode(req.body) as Map).cast<String, dynamic>();
        return _json({
          'ok': true,
          'data': {
            'dryRun': dryRun,
            'unresolved': 2,
            'count': 2,
            'created': dryRun ? 0 : 1,
            'targets': [
              {
                'link': 'bbb',
                'source': 'A.md',
                'target': 'A/bbb.md',
                'created': !dryRun,
              },
            ],
            'skipped': [
              {
                'link': 'ccc',
                'source': 'A.md',
                'target': 'A/ccc.md',
                'created': false,
                'reason': '已存在',
              },
            ],
            'note': 'RPress 文件夹语法：[[bbb]] → A/bbb.md',
          },
        });
      });
      final endpoint = _endpoint(client);
      final api = NxKnApi(pc: 'pc-1');

      final plan = await api.repair(
        endpoint,
        dryRun: true,
        source: 'A.md',
        vault: r'D:\vault',
      );
      expect(sent, {'source': 'A.md', 'dry-run': true, 'vault': r'D:\vault'});
      expect(plan.dryRun, isTrue);
      expect(plan.unresolved, 2);
      expect(plan.targets.single.link, 'bbb');
      expect(plan.targets.single.target, 'A/bbb.md');
      expect(plan.skipped.single.reason, '已存在');
      expect(plan.created, 0);

      dryRun = false;
      final done = await api.repair(
        endpoint,
        source: 'A.md',
        vault: r'D:\vault',
      );
      expect(sent, {'source': 'A.md', 'vault': r'D:\vault'});
      expect(done.dryRun, isFalse);
      expect(done.created, 1);
      expect(done.targets.single.created, isTrue);
    });

    test('ai / aiCommand / setAiCommand 走 settings.aiCommand', () async {
      final calls = <String>[];
      Map<String, dynamic>? body;
      final client = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.path == '/api/settings' && req.method == 'GET') {
          return _json({
            'ok': true,
            'data': {
              'settings': {'lang': 'zh', 'aiCommand': 'claude -p {prompt}'},
            },
          });
        }
        if (req.url.path == '/api/settings' && req.method == 'POST') {
          body = (jsonDecode(req.body) as Map).cast<String, dynamic>();
          return _json({
            'ok': true,
            'data': {
              'settings': {'lang': 'zh', 'aiCommand': body!['aiCommand']},
            },
          });
        }
        if (req.url.path == '/api/obsidian/ai') {
          body = (jsonDecode(req.body) as Map).cast<String, dynamic>();
          return _json({
            'ok': true,
            'data': {
              'ok': true,
              'command': 'claude -p fix [[bbb]]',
              'exitCode': 0,
              'elapsedMs': 1234,
              'stdout': 'created A/bbb.md',
              'stderr': '',
              'error': null,
            },
          });
        }
        return _json({'ok': false, 'error': 'unexpected'}, status: 404);
      });
      final endpoint = _endpoint(client);
      final api = NxKnApi(pc: 'pc-1');

      expect(await api.aiCommand(endpoint), 'claude -p {prompt}');

      await api.setAiCommand(endpoint, 'claude -p {prompt}');
      expect(body, {'aiCommand': 'claude -p {prompt}'});

      final res = await api.ai(
        endpoint,
        prompt: 'fix [[bbb]]',
        file: 'A.md',
        vault: r'D:\vault',
      );
      expect(body, {
        'prompt': 'fix [[bbb]]',
        'file': 'A.md',
        'vault': r'D:\vault',
      });
      expect(res.ok, isTrue);
      expect(res.exitCode, 0);
      expect(res.elapsedMs, 1234);
      expect(res.stdout, 'created A/bbb.md');
      expect(res.error, isNull);

      expect(calls, [
        'GET /api/settings',
        'POST /api/settings',
        'POST /api/obsidian/ai',
      ]);
    });

    test('assetBytes 走二进制通道取附件原件（不按 JSON 解析）', () async {
      String? seen;
      final bytes = <int>[137, 80, 78, 71, 1, 2, 3];
      final client = MockClient((req) async {
        seen = '${req.method} ${req.url.path}?${req.url.query}';
        return http.Response.bytes(
          bytes,
          200,
          headers: {'content-type': 'image/png'},
        );
      });
      final endpoint = _endpoint(client);
      final api = NxKnApi(pc: 'pc-1');

      final got = await api.assetBytes(
        endpoint,
        file: 'img/a.png',
        vault: r'D:\vault',
      );
      expect(got, bytes);
      expect(
        seen,
        'GET /api/obsidian/asset?file=img%2Fa.png&vault=D%3A%5Cvault',
      );

      try {
        final bad = MockClient((req) async => http.Response('nope', 404));
        await NxKnApi(
          pc: 'pc-1',
        ).assetBytes(_endpoint(bad), file: 'missing.png');
        fail('404 应该抛 MnWsException');
      } on MnWsException catch (e) {
        expect(e.kind, MnWsErrorKind.rejected);
      }
    });

    test('失败信封 {ok:false,error:...} → MnWsException.rejected 带原文', () async {
      final client = MockClient(
        (req) async => _json({
          'ok': false,
          'error': '写入冲突：文件已被其他人修改（expectedSha256 不匹配）',
        }, status: 409),
      );
      final endpoint = _endpoint(client);
      final api = NxKnApi(pc: 'pc-1');

      try {
        await api.write(
          endpoint,
          file: 'A.md',
          content: 'x',
          expectedSha256: 'stale',
        );
        fail('应该抛 MnWsException');
      } on MnWsException catch (e) {
        expect(e.kind, MnWsErrorKind.rejected);
        expect(e.status, 409);
        expect(e.message, contains('expectedSha256'));
      }
    });

    test('fr 应用识别表登记了 nx-kn 页面', () {
      final view = appViewOf('nx-kn');
      expect(view, isNotNull);
      expect(view!.title, contains('nx-kn'));
      expect(view.description, contains('红链'));
    });
  });
}

MnWsEndpoint _endpoint(http.Client client) => MnWsEndpoint(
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

http.Response _json(Object body, {int status = 200}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);
