// 相对时间文案：列表里「最新提交时间」可读性的唯一实现。
//
// 边界：刚刚 / 分钟 / 小时 / 天 / 同年日期 / 跨年日期；未来时间按刚刚。

import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/github/github_format.dart';

void main() {
  final now = DateTime(2026, 12, 31, 12, 0);

  test('空值 → —', () {
    expect(formatRelativeTime(null, now: now), '—');
    expect(formatAbsoluteTime(null), '—');
  });

  test('60 秒内 → 刚刚；未来时间也按刚刚', () {
    expect(
      formatRelativeTime(now.subtract(const Duration(seconds: 45)), now: now),
      '刚刚',
    );
    expect(
      formatRelativeTime(now.add(const Duration(minutes: 5)), now: now),
      '刚刚',
    );
  });

  test('分钟 / 小时 / 天 档位', () {
    expect(
      formatRelativeTime(now.subtract(const Duration(minutes: 1)), now: now),
      '1 分钟前',
    );
    expect(
      formatRelativeTime(now.subtract(const Duration(minutes: 59)), now: now),
      '59 分钟前',
    );
    expect(
      formatRelativeTime(now.subtract(const Duration(hours: 1)), now: now),
      '1 小时前',
    );
    expect(
      formatRelativeTime(now.subtract(const Duration(hours: 23)), now: now),
      '23 小时前',
    );
    expect(
      formatRelativeTime(now.subtract(const Duration(days: 1)), now: now),
      '1 天前',
    );
    expect(
      formatRelativeTime(now.subtract(const Duration(days: 29)), now: now),
      '29 天前',
    );
  });

  test('超过 30 天：同年显示月日，跨年显示年月日', () {
    expect(formatRelativeTime(DateTime(2026, 3, 5, 9), now: now), '3月5日');
    expect(
      formatRelativeTime(DateTime(2025, 11, 20, 9), now: now),
      '2025年11月20日',
    );
  });

  test('绝对时间补零到分钟', () {
    expect(formatAbsoluteTime(DateTime(2026, 1, 2, 3, 4)), '2026-01-02 03:04');
  });
}
