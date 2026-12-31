// Token 存取：只落 SharedPreferences，空串 = 清除。

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/core/github/github_token_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('没有保存过 → null', () async {
    expect(await const GithubTokenStore().read(), isNull);
  });

  test('保存 → 读取返回 trim 后的 token', () async {
    await const GithubTokenStore().save('  ghp_abc123  ');
    expect(await const GithubTokenStore().read(), 'ghp_abc123');
  });

  test('保存空串 = 清除', () async {
    await const GithubTokenStore().save('ghp_abc123');
    await const GithubTokenStore().save('   ');
    expect(await const GithubTokenStore().read(), isNull);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(GithubTokenStore.prefKey), isFalse);
  });

  test('clear 删除 token', () async {
    await const GithubTokenStore().save('ghp_abc123');
    await const GithubTokenStore().clear();
    expect(await const GithubTokenStore().read(), isNull);
  });
}
