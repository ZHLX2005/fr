// 原生功能测试 Demo —— 原「个人」页功能卡片里的「原生功能测试」入口整块迁入
//（#143 profile 页退役）。内容是搬移不是重写：四个子页
//（本地通知 / 原生媒体 / 系统功能 / 权限设置）的 UI 与实现细节原样保留，
// 本文件只把原 NativeControllerPage 的主页 ListView 接上 DemoPage 外壳。

import 'package:flutter/material.dart';

import '../../lab_container.dart';
import 'native_controller_page.dart';

class NativeTestDemo extends DemoPage {
  @override
  String get title => '原生功能测试';

  @override
  String get slug => 'native-test';

  @override
  String get iconAsset => '61-native-test';

  @override
  String get description => '测试通知、相机、麦克风等原生功能';

  @override
  bool get preferFullScreen => false;

  @override
  Widget buildPage(BuildContext context) {
    return const NativeControllerPage();
  }
}

void registerNativeTestDemo() {
  demoRegistry.register(NativeTestDemo());
}
