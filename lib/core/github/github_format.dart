/// GitHub 时间展示：列表里用相对时间（「3 小时前」），悬浮提示用绝对时间。
///
/// 单独成文件是为了可单测——时间文案直接决定「最新提交时间」这一核心信息
/// 是否可读，不能只靠 widget 测试覆盖。
library;

/// 相对时间：[now] 可注入，测试不依赖系统时钟。
///
/// - 60s 内：刚刚
/// - 1h 内：N 分钟前
/// - 24h 内：N 小时前
/// - 30d 内：N 天前
/// - 同年：M月d日
/// - 跨年：yyyy年M月d日
String formatRelativeTime(DateTime? time, {DateTime? now}) {
  if (time == null) return '—';
  final current = now ?? DateTime.now();
  final local = time.toLocal();
  final diff = current.difference(local);

  // 时钟偏差 / 未来时间按「刚刚」处理，避免出现「-3 分钟前」。
  if (diff.isNegative || diff.inSeconds < 60) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24) return '${diff.inHours} 小时前';
  if (diff.inDays < 30) return '${diff.inDays} 天前';
  if (local.year == current.year) return '${local.month}月${local.day}日';
  return '${local.year}年${local.month}月${local.day}日';
}

/// 绝对时间（tooltip / 详情行用），精确到分钟。
String formatAbsoluteTime(DateTime? time) {
  if (time == null) return '—';
  final d = time.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}
