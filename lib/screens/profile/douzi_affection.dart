import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:rive/rive.dart' as rive;

/// 小豆子好感度「当日互动累计」持久化 + VM `affection` 双向接线。
///
/// 新 douzi.riv（12-22）的 drag.luau 在 rive_native 0.1.11 下加载即报
/// `drag:910: artboard is not a valid method of Context`（contained error），
/// 脚本侧的互动计数（addAffection）不生效；fr 侧把当日累计写进
/// VM number 属性 `affection`（Douzi VM）是好感度表情（tier 脸）
/// 唯一可靠的驱动入口——实测写入后表情分层真实变化。
///
/// 存储：SharedPreferences 两个键（当天 yyyy-MM-dd + 计数），
/// 读到非当天日期按 0 处理（按天重置）。
class DouziAffectionStore {
  /// 当天日期戳键。
  static const _dayKey = 'douzi.affection.day';

  /// 当天计数键。
  static const _countKey = 'douzi.affection.count';

  /// 读当日计数：存储日 != 今天 → 0（按天重置）。
  static Future<int> loadToday() async {
    final prefs = await SharedPreferences.getInstance();
    final today = _day(DateTime.now());
    if (prefs.getString(_dayKey) != today) return 0;
    return prefs.getInt(_countKey) ?? 0;
  }

  /// 回存当日计数（计数 + 日期一起落盘）。
  static Future<void> saveToday(int count) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_countKey, count);
    await prefs.setString(_dayKey, _day(DateTime.now()));
  }

  /// 存储日是否已是今天（resumed 时判断是否跨天）。
  static Future<bool> isToday() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_dayKey) == _day(DateTime.now());
  }

  static String _day(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}-'
      '${t.month.toString().padLeft(2, '0')}-'
      '${t.day.toString().padLeft(2, '0')}';
}

/// 好感度 VM 接线器：页面持有，随生命周期读写 VM `affection`。
///
/// - `attach`（RiveWidgetBuilder onLoaded）：绑 `number('affection')`，
///   异步把当日存量写进 VM（盘 → VM，取 max 防 overseed）；
/// - `saveToStore`（App paused/inactive/hidden、页面 dispose）：
///   同步读 VM 回存（VM → 盘）；
/// - `resetIfNewDay`（App resumed）：跨天把 VM 归零并盖章当天。
///
/// 页面 dispose 必须先 `dispose()` 本接线器（此时 VM 仍存活）
/// 再 `FileLoader.dispose()`。
class DouziAffectionBinder {
  rive.ViewModelInstanceNumber? _prop;
  bool _disposed = false;

  /// onLoaded 时接 VM：绑属性并异步播种当日存量。
  void attach(rive.ViewModelInstance? vm) {
    _prop = vm?.number('affection');
    unawaited(_seed());
  }

  Future<void> _seed() async {
    final stored = await DouziAffectionStore.loadToday();
    final prop = _prop;
    if (_disposed || prop == null) return;
    // max 写入：VM 已被脚本/运行时抬高的场合不回压
    if (prop.value < stored) {
      prop.value = stored.toDouble();
    }
  }

  /// 同步读 VM 回存（生命周期暂停 / 页面收尾时调用）。
  void saveToStore() {
    final prop = _prop;
    if (_disposed || prop == null) return;
    unawaited(DouziAffectionStore.saveToday(prop.value.round()));
  }

  /// resumed 时跨天归零（VM 与存储一起清）。
  Future<void> resetIfNewDay() async {
    final prop = _prop;
    if (_disposed || prop == null) return;
    if (await DouziAffectionStore.isToday()) return;
    prop.value = 0;
    unawaited(DouziAffectionStore.saveToday(0));
  }

  /// 收尾：回存一次并解除绑定（此后不再触碰 VM）。
  void dispose() {
    saveToStore();
    _disposed = true;
    _prop = null;
  }
}
