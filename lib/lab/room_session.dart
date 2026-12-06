// lib/lab/room_session.dart
//
// 联机房间 demo 的 session 托管基座——「联机游戏迁 session」的配套件
// （docs/architecture/demo-scope-audit.md §2 迁移候选的落地）。
//
// 背景：联机 demo 的 RoomHandle 原先住在页面 State，pop 即 dispose 掉线；
// push 型流程里系统返回不触发 leave，连接挂到进程死（泄漏）。迁移后：
//
//   attach（进房时） → host 托管 handle
//   detach（页面 pop）→ 只标记 detached，连接不断，15 min 空闲回收兜底
//   drop（显式退出）  → 真正销毁（dispose 幂等，leave 内含 dispose）
//   existing（重进）  → 取回仍存活的 handle，直接回到对局，不闪回大厅表单
//
// 使用约定：
//   · slug 单一来源：demo 文件内定义 `const kXxxSlug = 'xxx';`，
//     注册 getter 与 RoomSession 共用同一常量（审计规则 §4）。
//   · demo 子类必须 `scope => DemoScope.session`——否则 host 的
//     契约 assert 当场拦截（「行为迁了、声明没跟」）。
//   · 目前全部租户共用 relay_v3 的 RoomHandle（各引擎 re-export 同一类）。

import 'dart:async';

import '../core/net_engine/relay_v3/relay_v3_transport.dart' show RoomHandle;
import 'demo_session_host.dart';

/// 一个联机 demo 的房间会话句柄。每 demo 页面 State 实例一个；
/// 托管的 handle 本体由 [DemoSessionHost] 持有，页面只引用。
class RoomSession {
  RoomSession(this.slug);

  /// demo slug（与注册 getter 同源常量）。
  final String slug;

  /// 进房时调用：把 handle 挂进 host。
  ///
  /// 若同 slug 已挂着别的 handle（旧会话存活时又开了新局），先 drop 旧的
  /// （host.drop 同步移除条目、异步对旧 handle 走 dispose 闭环），
  /// 防止旧连接变孤儿；attach 复用/新建条目并刷新钩子。
  RoomHandle attach(RoomHandle handle) {
    final old = demoSessionHost.active[slug]?.state;
    if (old is RoomHandle && !identical(old, handle)) {
      unawaited(demoSessionHost.drop(slug));
    }
    demoSessionHost.attach<RoomHandle>(
      slug,
      () => handle,
      onDispose: () => handle.dispose(),
    );
    return handle;
  }

  /// 重进页面时取回仍存活的 handle；null = 无活动会话（走正常进房流程）。
  RoomHandle? existing() => demoSessionHost.get<RoomHandle>(slug);

  /// 页面 dispose 时调用：只标记 detached，绝不销毁 handle。
  /// 15 min 空闲回收 / 重进 reattach 自愈。
  void detach() => demoSessionHost.detach(slug);

  /// 用户显式退出对局时调用：真正销毁（触发 handle.dispose）。
  /// 显式离开建议先 `await handle.leave()`（服务端出房）再 drop。
  Future<void> drop() => demoSessionHost.drop(slug);
}
