import 'package:flutter_test/flutter_test.dart';

import 'package:xiaodouzi_fr/screens/ai/ai_container.dart';
import 'package:xiaodouzi_fr/core/ai_chat/assistant_shell_scope.dart';

/// AI 外壳的「侧栏 / 正文」数据模型契约。
///
/// 外壳已迁到 SwipeRevealShell：侧栏列表与正文主卡同源于 [kAssistantEntries]，
/// 这些断言保证「哪些进侧栏列表、哪些只进正文」不会在后续加功能时走样。
void main() {
  group('kAssistantEntries 数据模型', () {
    test('id 唯一且稳定（选中态 / 菜单 / 测试都按 id 匹配）', () {
      final ids = kAssistantEntries.map((e) => e.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('侧栏列表按声明顺序给出，且不含只进正文的条目', () {
      final sidebar = kAssistantEntries
          .where((e) => e.inSidebarList)
          .map((e) => e.id)
          .toList();
      expect(sidebar, ['agent', 'format', kRealtimeCallId, kAssistantSystemId]);
      expect(sidebar, isNot(contains(kAssistantSettingsId)));
      expect(sidebar, isNot(contains(kRealtimeCallSettingsId)));
    });

    test('实时通话条目在侧栏列表里，与 format 并列，位于系统消息之前', () {
      final entry = assistantEntryById(kRealtimeCallId);
      expect(entry.id, kRealtimeCallId);
      expect(entry.inSidebarList, isTrue);
      expect(entry.title, '实时通话');
      expect(entry.menu.map((m) => m.id), ['realtime-settings', 'realtime-clear']);
      final order = kAssistantEntries
          .where((e) => e.inSidebarList)
          .map((e) => e.id)
          .toList();
      expect(order.indexOf(kRealtimeCallId), order.indexOf('format') + 1);
    });

    test('实时通话设置是隐藏条目，不在侧栏列表里', () {
      final settings = assistantEntryById(kRealtimeCallSettingsId);
      expect(settings.id, kRealtimeCallSettingsId);
      expect(settings.inSidebarList, isFalse);
      expect(settings.title, '实时通话设置');
    });

    test('设置是正文里的一页（不再 push 路由），按 id 能取到', () {
      final settings = assistantEntryById(kAssistantSettingsId);
      expect(settings.id, kAssistantSettingsId);
      expect(settings.inSidebarList, isFalse);
      expect(settings.title, '设置');
    });

    test('未知 id 退回第一项，避免外壳白屏', () {
      expect(assistantEntryById('nope').id, kAssistantEntries.first.id);
    });

    test('菜单动作 id 不重复，且每条都有文案', () {
      for (final entry in kAssistantEntries) {
        final ids = entry.menu.map((m) => m.id).toList();
        expect(ids.toSet().length, ids.length, reason: entry.id);
        for (final action in entry.menu) {
          expect(action.label, isNotEmpty, reason: '${entry.id}/${action.id}');
        }
      }
    });

    test('小助手菜单与底栏入口共用同一 id', () {
      final system = assistantEntryById(kAssistantSystemId);
      expect(system.inSidebarList, isTrue);
      expect(system.menu.map((m) => m.id), contains('clear-system'));
    });

    test('用户登录是隐藏条目，不在侧栏列表里（由底栏左下角用户入口进入）', () {
      final login = assistantEntryById(kAssistantLoginId);
      expect(login.id, kAssistantLoginId);
      expect(login.inSidebarList, isFalse);
      expect(login.title, '用户登录');
      final sidebar = kAssistantEntries
          .where((e) => e.inSidebarList)
          .map((e) => e.id)
          .toList();
      expect(sidebar, isNot(contains(kAssistantLoginId)));
    });
  });
}
