// 启动门控：先播启动页，等首帧之外的必要初始化完成后原地换成真实首页。
//
// 设计取舍：
//   · 不新开 route（避免污染 frRouteStack 的 CLEAR_TOP 语义与深链行为），
//     而是在同一个 route 内切换 child，导航栈完全不变。
//   · 首页在门控打开前不构建，所以首帧只画启动页，不会出现「半成品首页一闪」。
//   · 最短展示时长 = 一次完整的弹跳 + 三颗豆依次 pop，避免初始化太快时动画被截断。

import 'dart:async';

import 'package:flutter/material.dart';

import 'boot_splash_page.dart';

class SplashGate extends StatefulWidget {
  const SplashGate({super.key, required this.deferredBoot, required this.child});

  /// 首帧不必需的初始化（Rive、APK 下载服务等），main() 里已经启动。
  final Future<void> deferredBoot;

  /// 门控打开后要显示的真正首页
  final Widget child;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  static const _minShow = Duration(milliseconds: 1200);
  static const _fade = Duration(milliseconds: 260);

  bool _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    await Future.wait<void>([
      widget.deferredBoot,
      Future<void>.delayed(_minShow),
    ]);
    if (!mounted) return;
    setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: _fade,
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      // 默认 layoutBuilder 用松散约束的 Stack，Scaffold 会塌陷成 0 高
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [...previous, if (current != null) current],
      ),
      child: _ready
          ? KeyedSubtree(key: const ValueKey('app'), child: widget.child)
          : const BootSplashPage(key: ValueKey('splash')),
    );
  }
}
