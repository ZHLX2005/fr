// 页面 → 主壳的「切换选中页」一次性请求。
//
// 为什么需要它：主壳的选中页是 `_MainScreenState._selectedId`（私有），而
// AI 助手外壳隐藏了浮层底栏后，唯一的离开路径是回退手势——侧边栏态回退时
// 需要把主壳切回首页。页面不能直接改主壳私有状态，所以走这个请求通道：
// 页面写请求 → 主壳在下一帧消费并清空（一次性，避免常驻脏值把后续手动
// 点选顶掉）。
//
// 与 `bottomBarVisibilityProvider` 的差别：那个是「当前选中页才生效」的持续
// 状态；这个是「消费即清」的一次性动作。

import 'package:flutter_riverpod/flutter_riverpod.dart';

class _NavSelectionRequest extends Notifier<String?> {
  @override
  String? build() => null;

  /// 请求主壳把选中页切到 [navId]（必须是目录里存在的 id，否则主壳忽略）。
  void request(String navId) => state = navId;

  /// 主壳消费后清空。
  void consume() => state = null;
}

final navSelectionRequestProvider =
    NotifierProvider<_NavSelectionRequest, String?>(_NavSelectionRequest.new);
