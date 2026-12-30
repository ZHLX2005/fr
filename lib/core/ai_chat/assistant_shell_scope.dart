import 'package:flutter/widgets.dart';

/// 「实时通话」条目的稳定 id（侧栏、菜单、测试都按它匹配）。
const String kRealtimeCallId = 'realtime_call';

/// 「实时通话设置」条目的 id：只进正文主卡（inSidebarList: false），
/// 由「实时通话」顶栏菜单 / 页面内的「去设置」按钮切入。
const String kRealtimeCallSettingsId = 'realtime_call_settings';

/// AI 外壳的页内导航能力：让内嵌页（如实时通话页）也能切到其它正文条目
/// （如设置页），而不必各自 push 独立路由。
class AssistantShellScope extends InheritedWidget {
  const AssistantShellScope({
    super.key,
    required this.openEntry,
    required super.child,
  });

  /// 按条目 id 切换正文主卡（内部走 HomePageState._selectEntry）。
  final void Function(String id) openEntry;

  static AssistantShellScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AssistantShellScope>();

  @override
  bool updateShouldNotify(AssistantShellScope oldWidget) => false;
}