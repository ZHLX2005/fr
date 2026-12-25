import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:rive/rive.dart' as rive;

/// 小豆子衣柜自由搭配（#124 第 5 轮）：单 number `outfit` 12 套预设升级为
/// 三分类槽任意组合。
///
/// 与 rive 云端头（2026-12-24 #126r7 起，rev 51527725）Douzi Behavior 的
/// Clothes Mix / Hat Mix / Access Mix 状态机层一一对应：
/// - 衣服 [kDouziClothesCount] 档：0 原装粉裙 / 1 蓝色直筒裙 / 2 黄色蓬蓬裙 /
///   3 上衣+短裤 / 4 薄荷连帽衫 / 5 白T+牛仔背带裤 / 6 海军领裙 / 7 圣诞毛衣
/// - 帽饰 [kDouziHatCount] 档：0 无 / 1 猫耳发箍 / 2 红贝雷 / 3 圣诞帽 /
///   4 麋鹿角 / 5 草帽 / 6 蝴蝶结（5/6 为 #124 新绘）
/// - 配饰 [kDouziAccessoryCount] 档：0 无 / 1 墨镜 / 2 红围巾
///
/// 组合空间 8×7×3 = 168；旧 12 套预设全部可由组合复原（[legacyOutfitSelection]）。
/// 档位切换的 Q 弹挤压拉伸与星光特效全部在 riv 内；旧 `outfit` number、
/// Outfit 层与 Wardrobe Tour（#121）原样保留。
/// #126r7：rive 侧衣柜托盘同构扩成分层布局——帽饰(7)/配饰(3)/衣服(8)三个
/// 分层行 + 12 快捷预设行，行内单选、层间自由叠加（帽子+墨镜同戴即两个
/// 分层共存），与本文件三槽语义一一对应；VM 键与档位表不变。
/// #127r8（云端 2806550 rev 51529617）：画布 320×320 → 520×360，托盘重绘为
/// 画布右侧独立竖柜（人物居中、永不遮挡）；rive 侧按钮全部删除——衣柜开关
/// 由 fr 侧提供并走根 VM boolean `wardrobeUI`（true=展开 / false=收起，
/// rive 内含 20 帧滑入 / 300ms 滑出动效）；`tour`+`tourStart` 自动轮播通道
/// 原样保留（rive 内无入口按钮，由 fr 触发）。当前 fr 的模态底栏面板与本
/// riv 内托盘是两套并行 UI：接新 riv 后 fr 只需写 `wardrobeUI` 即可复用
/// rive 内托盘；注意新画布为 13:9，方形容器 + Fit.contain 会把人物缩小，
/// 届时 fr 侧占位框需按 520:360 拓宽。
/// 素材由 `D:\DevProjects\my\rive-projects\douzi\assets-124\gen_items_124.py`
/// （草帽/蝴蝶结）与 assets-118/120 生成脚本（既有件）确定性生成。
const int kDouziClothesCount = 8;
const int kDouziHatCount = 7;
const int kDouziAccessoryCount = 3;

/// 单次搭配选择（三槽档位，构造时夹取到合法区间）。
class DouziOutfitSelection {
  /// 衣服档（0..[kDouziClothesCount]-1）。
  final int clothes;

  /// 帽饰档（0..[kDouziHatCount]-1）。
  final int hat;

  /// 配饰档（0..[kDouziAccessoryCount]-1）。
  final int accessory;

  /// 创建选择；越界值夹取到合法区间。
  const DouziOutfitSelection({
    int clothes = 0,
    int hat = 0,
    int accessory = 0,
  })  : clothes = clothes < 0
            ? 0
            : (clothes >= kDouziClothesCount ? kDouziClothesCount - 1 : clothes),
        hat = hat < 0
            ? 0
            : (hat >= kDouziHatCount ? kDouziHatCount - 1 : hat),
        accessory = accessory < 0
            ? 0
            : (accessory >= kDouziAccessoryCount
                ? kDouziAccessoryCount - 1
                : accessory);

  @override
  bool operator ==(Object other) =>
      other is DouziOutfitSelection &&
      other.clothes == clothes &&
      other.hat == hat &&
      other.accessory == accessory;

  @override
  int get hashCode => Object.hash(clothes, hat, accessory);

  @override
  String toString() => 'DouziOutfitSelection($clothes, $hat, $accessory)';
}

/// 旧 12 套预设档位 → 三槽组合的迁移映射（#117→#120 档位语义拆解）。
///
/// 0 原装裙 / 1 蓝裙 / 2 蓬蓬裙 / 3 T恤短裤 / 4 墨镜 / 5 连帽衫 /
/// 6 背带裤 / 7 海军领 / 8 猫耳 / 9 贝雷+围巾 / 10 圣诞套装 / 11 麋鹿角。
/// 越界旧档（<0 或 >11）一律归原装全 0，与 [DouziWardrobeStore.load] 的
/// 垃圾值守卫语义一致。
DouziOutfitSelection legacyOutfitSelection(int outfit) {
  const table = <int, (int, int, int)>{
    0: (0, 0, 0),
    1: (1, 0, 0),
    2: (2, 0, 0),
    3: (3, 0, 0),
    4: (0, 0, 1),
    5: (4, 0, 0),
    6: (5, 0, 0),
    7: (6, 0, 0),
    8: (0, 1, 0),
    9: (0, 2, 2),
    10: (7, 3, 0),
    11: (0, 4, 0),
  };
  final triple = (outfit >= 0 && outfit <= 11) ? table[outfit] : null;
  if (triple == null) return const DouziOutfitSelection();
  return DouziOutfitSelection(
    clothes: triple.$1,
    hat: triple.$2,
    accessory: triple.$3,
  );
}

/// 小豆子衣柜三槽持久化（SharedPreferences 每槽单键）。
///
/// 首次读取时迁移旧单键 `douzi.outfit`（#117-#120 预设档位）：新槽键齐全则
/// 不再读旧键；否则按 [legacyOutfitSelection] 拆解旧档位回填（旧键保留
/// 不删，回滚无副作用）。
class DouziWardrobeStore {
  /// 三槽存储键与旧版单键。
  static const _keyClothes = 'douzi.clothes';
  static const _keyHat = 'douzi.hat';
  static const _keyAccessory = 'douzi.accessory';
  static const _keyLegacyOutfit = 'douzi.outfit';

  /// 读三槽选择；槽键缺失时迁移旧单键，缺省 / 越界一律归 0。
  static Future<DouziOutfitSelection> load() async {
    final prefs = await SharedPreferences.getInstance();
    final hasAll = prefs.containsKey(_keyClothes) &&
        prefs.containsKey(_keyHat) &&
        prefs.containsKey(_keyAccessory);
    if (hasAll) {
      return DouziOutfitSelection(
        clothes: prefs.getInt(_keyClothes) ?? 0,
        hat: prefs.getInt(_keyHat) ?? 0,
        accessory: prefs.getInt(_keyAccessory) ?? 0,
      );
    }
    // 迁移：旧预设档 → 三槽组合（旧档越界按 0 处理）。
    final legacy = prefs.getInt(_keyLegacyOutfit) ?? 0;
    final migrated = legacy >= 0 && legacy <= 11
        ? legacyOutfitSelection(legacy)
        : const DouziOutfitSelection();
    await save(migrated);
    return migrated;
  }

  /// 落盘三槽（越界值夹回合法区间）。
  static Future<void> save(DouziOutfitSelection selection) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
        _keyClothes, selection.clothes.clamp(0, kDouziClothesCount - 1));
    await prefs.setInt(_keyHat, selection.hat.clamp(0, kDouziHatCount - 1));
    await prefs.setInt(
        _keyAccessory, selection.accessory.clamp(0, kDouziAccessoryCount - 1));
  }
}

/// 小豆子自由搭配接线器：页面持有，把三槽档位写进 VM number
/// `clothes` / `hat` / `accessory`。
///
/// rive 云端头（#126r7 rev 51527725）的 Douzi Behavior 带 Clothes Mix /
/// Hat Mix / Access Mix 状态机层（AnyState 等值比较驱动，200ms 交叉淡入 +
/// outfit_pop Q 弹 + 星光），fr 侧只需写 VM number。旧 `outfit` /
/// tourStart 语义原样保留在 riv 内，fr 不参与。
///
/// 当前 fr runtime `assets/rive/douzi.riv` 已换 12-25 去水印版（#138r14，
/// VM 19 属性齐全）：`number('clothes')` 等全部命中、[available] true、
/// 衣柜按钮点亮；旧 riv（无新属性）时取到 null → available false、
/// setClothes 等返回 false，按钮灰置不报错（照 #110/#117 先例：旧 riv
/// 缺属性则链停用）。
///
/// #140 r6：衣柜呈现全量转 rive 内托盘——fr 不再弹底部模态面板，衣柜
/// 按钮只切换根 VM boolean `wardrobeUI`（true=托盘滑入 / false=滑出，
/// rive 内含滑入/滑出动效）。托盘内色块点击由 rive 状态机 Listener 自写
/// VM 三槽（0.1.11 实测：点帽饰/配饰色块 clothes/hat/accessory 真实变化），
/// fr 侧通过 [attach] 挂三槽 listener 把 VM 变化镜像回 SharedPreferences
/// （VM → 盘），换页 / 重启后播种恢复。fr 侧 set 系列保留：程序化改档
/// （测试 / 未来外部入口）仍走写 VM + 落盘。
class DouziWardrobe {
  rive.ViewModelInstanceNumber? _clothes;
  rive.ViewModelInstanceNumber? _hat;
  rive.ViewModelInstanceNumber? _accessory;

  /// rive 根 VM boolean `wardrobeUI`（#128：true=托盘滑入显示 /
  /// false=滑出隐藏）；旧 riv 无此属性时为 null（写入方静默降级）。
  rive.ViewModelInstanceBoolean? _wardrobeUI;
  bool _disposed = false;

  /// 三槽 VM → 盘镜像 listener（托盘点击不经过 fr，落盘靠这里）。
  final List<rive.ViewModelInstanceNumber> _mirrored = [];

  /// 托盘当前是否展开（VM `wardrobeUI` 实时值；未接线为 false）。
  bool get trayVisible => _wardrobeUI?.value ?? false;

  /// riv 是否带三槽属性（决定衣柜按钮可用性）。
  bool get available =>
      !_disposed &&
      _clothes != null &&
      _hat != null &&
      _accessory != null;

  /// 当前选择（未加载 / 不可用时全 0）。
  DouziOutfitSelection get selection {
    if (_disposed) return const DouziOutfitSelection();
    int read(rive.ViewModelInstanceNumber? prop, int max) {
      final p = prop;
      if (p == null) return 0;
      final v = p.value.round();
      return v < 0 ? 0 : (v >= max ? max - 1 : v);
    }

    return DouziOutfitSelection(
      clothes: read(_clothes, kDouziClothesCount),
      hat: read(_hat, kDouziHatCount),
      accessory: read(_accessory, kDouziAccessoryCount),
    );
  }

  /// onLoaded 时接 VM：绑三槽属性与 wardrobeUI 开关，异步播种已存选择
  /// （盘 → VM），并给三槽挂 VM → 盘镜像 listener（托盘内点击自写 VM，
  /// 落盘靠 listener 同步）。
  void attach(rive.ViewModelInstance? vm) {
    _clothes = vm?.number('clothes');
    _hat = vm?.number('hat');
    _accessory = vm?.number('accessory');
    _wardrobeUI = vm?.boolean('wardrobeUI');
    _mirrorSlots();
    unawaited(_seed());
  }

  /// 给三槽挂 listener：VM 值变化（托盘点击）→ 异步落盘镜像。
  void _mirrorSlots() {
    final clothes = _clothes;
    final hat = _hat;
    final accessory = _accessory;
    if (clothes == null || hat == null || accessory == null) return;
    for (final prop in [clothes, hat, accessory]) {
      prop.addListener((_) => _persistMirror());
      _mirrored.add(prop);
    }
  }

  /// 把当前三槽 VM 值写回 SharedPreferences（托盘点击镜像落盘）。
  void _persistMirror() {
    if (_disposed) return;
    unawaited(DouziWardrobeStore.save(selection));
  }

  Future<void> _seed() async {
    final stored = await DouziWardrobeStore.load();
    final clothes = _clothes;
    final hat = _hat;
    final accessory = _accessory;
    if (_disposed || clothes == null || hat == null || accessory == null) {
      return;
    }
    clothes.value = stored.clothes.toDouble();
    hat.value = stored.hat.toDouble();
    accessory.value = stored.accessory.toDouble();
  }

  /// 设衣服档：写 VM 并落盘；不可用返回 false（停用语义）。
  Future<bool> setClothes(int value) =>
      _set(_clothes, value.clamp(0, kDouziClothesCount - 1));

  /// 设帽饰档：写 VM 并落盘；不可用返回 false（停用语义）。
  Future<bool> setHat(int value) =>
      _set(_hat, value.clamp(0, kDouziHatCount - 1));

  /// 设配饰档：写 VM 并落盘；不可用返回 false（停用语义）。
  Future<bool> setAccessory(int value) =>
      _set(_accessory, value.clamp(0, kDouziAccessoryCount - 1));

  Future<bool> _set(rive.ViewModelInstanceNumber? prop, int clamped) async {
    final p = prop;
    if (_disposed || p == null) return false;
    p.value = clamped.toDouble();
    await DouziWardrobeStore.save(selection);
    return true;
  }

  /// 切换 rive 内托盘显隐（#140 r6：衣柜唯一入口）——写根 VM boolean
  /// `wardrobeUI`（true=托盘滑入 / false=滑出，滑行动效在 riv 内）。
  /// 返回切换后的显隐值；旧 riv 无此属性时 no-op 返回 false（静默降级）。
  bool toggleTray() {
    final prop = _wardrobeUI;
    if (_disposed || prop == null) return false;
    prop.value = !prop.value;
    return prop.value;
  }

  /// 收尾：解除绑定（此后不再触碰 VM）。选择落盘由三槽镜像 listener
  /// （托盘点击）与 set 系列（程序化改档）即时完成，dispose 无需回存。
  void dispose() {
    _disposed = true;
    for (final prop in _mirrored) {
      prop.clearListeners();
    }
    _mirrored.clear();
    _clothes = null;
    _hat = null;
    _accessory = null;
    _wardrobeUI = null;
  }
}

// #140 r6：#124 的模态底栏衣柜面板（showDouziWardrobeSheet + 三分类
// ChoiceChip + 槽位中文名表）已随「衣柜转 rive 内托盘」整体删除——托盘
// 内色块点击由 rive 状态机 Listener 自写 VM 三槽，fr 只保留按钮切换
// `wardrobeUI` 与 VM → 盘镜像落盘，Flutter 侧不再有任何衣柜 UI。
