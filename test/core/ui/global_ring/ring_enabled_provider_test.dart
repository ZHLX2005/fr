import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xiaodouzi_fr/core/ui/global_ring/const_global_ring.dart';
import 'package:xiaodouzi_fr/core/ui/global_ring/ring_enabled_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('全局圆环默认关闭（未持久化过时不随启动显示）', () {
    expect(ConstGlobalRing.defaultEnabled, isFalse);
    expect(RingEnabledNotifier().state, isFalse);
  });

  test('无持久化记录时 load 保持关闭', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final notifier = RingEnabledNotifier();
    await notifier.load();
    expect(notifier.state, isFalse);
  });

  test('用户曾手动开启时 load 恢复开启', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      ConstGlobalRing.prefEnabled: true,
    });
    final notifier = RingEnabledNotifier();
    await notifier.load();
    expect(notifier.state, isTrue);
  });

  test('set 后状态切换并持久化', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final notifier = RingEnabledNotifier();
    await notifier.set(true);
    expect(notifier.state, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(ConstGlobalRing.prefEnabled), isTrue);

    await notifier.set(false);
    expect(notifier.state, isFalse);
    expect(prefs.getBool(ConstGlobalRing.prefEnabled), isFalse);
  });
}
