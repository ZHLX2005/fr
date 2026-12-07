// SQLite 失败可见化契约测试（任务 #53 反馈第 2 轮）。
//
// 旧版把「平台未启用」和「openDatabase 抛错」都吞成 debugPrint，UI 恒显
// 「当前平台未启用」——Android 上的真根因因此不可见。这组测试钉住修复
// 后的契约：失败原因（error）必须与「平台不支持」（双空）可区分，且能
// 经 provider 到达 UI。
//
// 不覆盖 `SqliteStorage.open()` 成功路径：那需要真实 FFI/平台通道，
// 由真机验证承担（已知限制：Android 真机错误文本待 logcat 确认）。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite_bootstrap.dart';
import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite_providers.dart';
import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite_storage.dart';

class _PreloadedStorage extends SqliteStorageNotifier {
  _PreloadedStorage(this._initial);
  final SqliteStorage? _initial;

  @override
  SqliteStorage? build() => _initial;
}

void main() {
  group('SqliteOpenOutcome 三态语义', () {
    test('平台不支持 = storage/error 双空且 platformUnsupported', () {
      const outcome = SqliteOpenOutcome();
      expect(outcome.storage, isNull);
      expect(outcome.error, isNull);
      expect(outcome.platformUnsupported, isTrue);
    });

    test('打开失败 = error 非空，不得误判为「平台未启用」', () {
      const outcome = SqliteOpenOutcome(error: 'DatabaseException(no such table)');
      expect(outcome.error, isNotNull);
      expect(outcome.platformUnsupported, isFalse,
          reason: '打开失败必须与「平台未启用」可区分——'
              '否则 Android 根因又会退回不可见');
    });
  });

  group('provider 失败可见化链路', () {
    test('默认态：无存储、无错误、仓储为 null', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(sqliteStorageProvider), isNull);
      expect(container.read(sqliteInitErrorProvider), isNull);
      expect(container.read(sqliteCalendarRepositoryProvider), isNull);
      expect(container.read(sqliteSettingsRepositoryProvider), isNull);
      expect(container.read(sqliteBrowserProvider), isNull);
    });

    test('组合根注入失败原因后，UI 能读到与「未启用」不同的真因', () {
      final container = ProviderContainer(overrides: [
        sqliteInitErrorProvider.overrideWithValue('DatabaseException(x)'),
      ]);
      addTearDown(container.dispose);
      expect(container.read(sqliteInitErrorProvider), 'DatabaseException(x)');
      // 存储保持 null：Hive 兜底路径不受影响。
      expect(container.read(sqliteStorageProvider), isNull);
    });

    test('overrideWith 预置模式（main.dart 形状）可用且默认态保持 null', () {
      // SqliteStorage 无公开构造，真实实例注入由组合根承担；此处钉住
      // 「Notifier 子类 + overrideWith」这一预置模式本身可正常构建。
      final container = ProviderContainer(overrides: [
        sqliteStorageProvider.overrideWith(() => _PreloadedStorage(null)),
      ]);
      addTearDown(container.dispose);
      expect(container.read(sqliteStorageProvider), isNull);
      expect(container.read(sqliteCalendarRepositoryProvider), isNull);
    });
  });
}
