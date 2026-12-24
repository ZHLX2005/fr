import 'dart:async';

import 'package:flutter/material.dart';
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
/// 当前 fr runtime `assets/rive/douzi.riv` 已换 12-24 去水印版（#131r12，
/// 云端 rev 51532703 导出，VM 19 属性齐全）：`number('clothes')` 等全部
/// 命中、[available] true、衣柜按钮点亮；12-23 旧 riv（无新属性）时取到
/// null → available false、setClothes 等返回 false，按钮灰置不报错
/// （照 #110/#117 先例：旧 riv 缺属性则链停用）。
/// #131r12：补 `wardrobeUI` boolean 最小接线——fr 衣柜面板开/关同步写
/// rive 根 VM `wardrobeUI`（true=rive 内托盘滑入 / false=滑出，#128 语义），
/// 见 [DouziWardrobe.setPanelVisible] 与 [showDouziWardrobeSheet]。
class DouziWardrobe {
  rive.ViewModelInstanceNumber? _clothes;
  rive.ViewModelInstanceNumber? _hat;
  rive.ViewModelInstanceNumber? _accessory;

  /// rive 根 VM boolean `wardrobeUI`（#128：true=托盘滑入显示 /
  /// false=滑出隐藏）；12-23 旧 riv 无此属性时为 null（写入方静默降级）。
  rive.ViewModelInstanceBoolean? _wardrobeUI;
  bool _disposed = false;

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

  /// onLoaded 时接 VM：绑三槽属性与 wardrobeUI 开关，并异步播种已存选择
  /// （盘 → VM）。
  void attach(rive.ViewModelInstance? vm) {
    _clothes = vm?.number('clothes');
    _hat = vm?.number('hat');
    _accessory = vm?.number('accessory');
    _wardrobeUI = vm?.boolean('wardrobeUI');
    unawaited(_seed());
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

  /// 写 rive 根 VM boolean `wardrobeUI`（#128 语义：true=托盘滑入显示 /
  /// false=滑出隐藏）。旧 riv 无此属性时为 no-op（静默降级）。
  ///
  /// #131r12 最小接线：fr 衣柜面板开/关 → VM `wardrobeUI`，让 rive 内
  /// 托盘随 fr 面板同步显隐（滑动动效在 riv 内）。
  void setPanelVisible(bool visible) {
    final prop = _wardrobeUI;
    if (_disposed || prop == null) return;
    if (prop.value != visible) {
      prop.value = visible;
    }
  }

  /// 收尾：解除绑定（此后不再触碰 VM）。选择在每次 set 时即时落盘，
  /// 无需 dispose 时回存。
  void dispose() {
    _disposed = true;
    _clothes = null;
    _hat = null;
    _accessory = null;
    _wardrobeUI = null;
  }
}

/// 各槽位的中文名（面板呈现用）。
const List<String> kDouziClothesLabels = [
  '原装裙',
  '蓝裙',
  '蓬蓬裙',
  'T恤短裤',
  '连帽衫',
  '背带裤',
  '海军领裙',
  '圣诞毛衣',
];
const List<String> kDouziHatLabels = [
  '无',
  '猫耳',
  '贝雷',
  '圣诞帽',
  '麋鹿角',
  '草帽',
  '蝴蝶结',
];
const List<String> kDouziAccessoryLabels = ['无', '墨镜', '围巾'];

/// 衣柜自由搭配面板（#124）：模态底栏，三分类区各自一组选择芯片。
///
/// 点芯片即写 VM 并落盘（Q 弹在 riv 内）；当前档高亮。旧 riv（无新属性）
/// 不会走到这里——入口按钮已按 [DouziWardrobe.available] 停用。
/// #131r12：面板开/关同步写 VM `wardrobeUI`（rive 内托盘滑入/滑出，
/// 见 [DouziWardrobe.setPanelVisible]）；三分类芯片总高超出面板半屏上限
/// （800×600 测试面 Column 溢出 39px、底部芯片点不到），改为滚动内容
/// 包裹——矮屏下溢出变可滚动，其余布局语义不变。
Future<void> showDouziWardrobeSheet(
  BuildContext context,
  DouziWardrobe wardrobe,
) {
  wardrobe.setPanelVisible(true);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      return StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final selection = wardrobe.selection;
          Widget section(
            String title,
            List<String> labels,
            int current,
            ValueChanged<int> onPicked,
          ) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: Theme.of(sheetContext).textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (var i = 0; i < labels.length; i++)
                        ChoiceChip(
                          label: Text(labels[i]),
                          selected: current == i,
                          onSelected: (_) {
                            onPicked(i);
                            setSheetState(() {});
                          },
                        ),
                    ],
                  ),
                ],
              ),
            );
          }

          return SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                Padding(
                  padding: const EdgeInsets.only(left: 16, bottom: 4),
                  child: Text(
                    '衣柜自由搭配',
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                ),
                section(
                  '衣服',
                  kDouziClothesLabels,
                  selection.clothes,
                  wardrobe.setClothes,
                ),
                section(
                  '帽饰',
                  kDouziHatLabels,
                  selection.hat,
                  wardrobe.setHat,
                ),
                section(
                  '配饰',
                  kDouziAccessoryLabels,
                  selection.accessory,
                  wardrobe.setAccessory,
                ),
                const SizedBox(height: 8),
              ],
              ),
            ),
          );
        },
      );
    },
  ).whenComplete(() => wardrobe.setPanelVisible(false));
}
