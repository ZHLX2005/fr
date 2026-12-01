// 联调冒烟：拿本机（或经桥的）nx-kv，验证「契约生成物 + fr 的传输层」整条路。
//
// 这是个命令行脚本，输出就是它的产出物 —— print 在这里不是调试残留。
// ignore_for_file: avoid_print
//
// 用法：
//   dart run tool/nxkv_smoke.dart                       # 直连本机 nx-kv 面板（:7877）
//   dart run tool/nxkv_smoke.dart http://<bridge>/nx-kv # 经 mn-ws 桥（需真凭据，见下）
//
// 直连时不需要登录：nx-kv 自己的服务端不校验 `X-Mn-Ws-Token`（门禁在桥那层），
// 所以下面塞一个占位凭据只是为了让 [MnWsEndpoint] 肯发请求。
//
// 这个脚本故意**不碰 flutter** —— 它证明的是「契约包能在纯 Dart 环境里跑」，
// 顺带也证明 fr 的接入层没有偷偷依赖 UI 层。面板的组树 / 显示序由
// `packages/nx_kv_lab` 的单测覆盖，这里只核契约能不能通。
import 'package:nx_kv_client/nx_kv_client.dart' as kv;
import 'package:xiaodouzi_fr/api/mnws/mnws_endpoint.dart';
import 'package:xiaodouzi_fr/api/mnws/mnws_models.dart';
import 'package:xiaodouzi_fr/api/mnws/nxkv/nxkv_api.dart';

Future<void> main(List<String> args) async {
  final base = args.isNotEmpty ? args.first : 'http://127.0.0.1:7877';
  final endpoint = MnWsEndpoint(
    baseUrl: base,
    grantReader: () async => const MnWsGrant(
      token: 'smoke-placeholder',
      userId: '0',
      email: '',
      nickname: 'smoke',
      clientId: 'nxkv-smoke',
      deviceName: 'nxkv-smoke',
      tokenExpiresAt: null,
    ),
  );

  // fr 提供的只有「怎么发一次请求」；契约客户端本身就差这一个函数。
  final api = NxKvApi();
  final client = kv.NxKvClientApi(
    (method, path, query, body) => api.sendRaw(endpoint, method, path, query, body),
  );

  print('基址      $base');
  print('端侧契约  ${kv.contractHash}（nx-kv ${kv.contractVersion}）');

  final contract = await client.systemContract();
  final drift = contract.hash == kv.contractHash
      ? '一致'
      : '不一致：服务端 ${contract.hash}（nx-kv ${contract.version}）—— 升级 nx_kv_lab';
  print('契约对账  $drift');

  final tasks = await client.localtaskList();
  final boot = await client.systemBootstrap();
  print('主题      ${tasks.topics.length} 个 · 等待中 ${tasks.waiting}');
  print('命令表    ${boot.commands.length} 条 · nx-kv ${boot.version} · 端口 ${boot.defaultPort}');
  for (final t in tasks.topics.take(5)) {
    print('  · ${t.key}  pending=${t.pending} claimed=${t.claimed} done=${t.done}');
  }
  if (tasks.topics.length > 5) print('  …还有 ${tasks.topics.length - 5} 个');

  // 项目组：契约 `board.list`（1.76.9 起在契约里，不再手写读 /api/boards 的原始 JSON）。
  final boards = await client.boardList();
  print('项目组    ${boards.boards.length} 个');
  for (final b in boards.boards.take(4)) {
    final members = b.repos.map((r) => r.name).join('、');
    print('  ${b.name}（${b.key}）→ ${members.isEmpty ? '(无成员)' : members}');
  }
  if (boards.boards.length > 4) print('  …还有 ${boards.boards.length - 4} 个组');

  // 组任务：契约 `localtask.boardtasks`，侧栏徽标与组页都读这一份。
  final boardTasks = await client.localtaskBoardtasks();
  print('组任务    ${boardTasks.boards.length} 个组有统计');
  for (final b in boardTasks.boards.take(4)) {
    print('  ${b.name}  待领 ${b.pending}/${b.total}');
  }

  final withWork = tasks.topics.where((t) => t.total > 0).toList();
  if (withWork.isEmpty) {
    print('清单      跳过（没有带任务的主题）');
    return;
  }
  final topic = withWork.first;
  final list = await client.localtaskTasks(key: topic.key);
  print('清单      ${list.name} · ${list.tasks.length}/${list.total} 条');
  final row = list.tasks.isEmpty ? null : list.tasks.last;
  if (row == null) {
    print('详情      跳过（清单是空的）');
    return;
  }
  final task = await client.localtaskShow(id: row.id, key: topic.key);
  print('详情      #${task.id} ${task.status} · 第 ${task.round} 轮 · '
      '正文 ${task.text.length} 字 · 附件 ${task.attachments?.length ?? 0} 个');
  print('契约      ${contract.actions.length} 条 action（本机 ${contract.version}）');
}
