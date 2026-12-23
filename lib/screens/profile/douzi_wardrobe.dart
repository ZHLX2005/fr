import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:rive/rive.dart' as rive;

/// 小豆子换装档位数（Douzi VM number `outfit` 的合法取值 0..11）。
///
/// 与 rive 云端头（2026-12-24 #120r3 起）Douzi Behavior 的 Outfit
/// 状态机层一一对应：0 原装粉裙 / 1 蓝色直筒裙 / 2 黄色蓬蓬裙 /
/// 3 上衣+短裤 / 4 墨镜（原裙+饰品）/ 5 薄荷连帽衫 / 6 白T+牛仔背带裤 /
/// 7 海军领裙 / 8 猫耳发箍（原裙+饰品）/ 9 冬装：红贝雷+围巾 /
/// 10 圣诞套装：圣诞帽+圣诞毛衣 / 11 麋鹿发箍（原裙+饰品）。
/// 档位切换的 Q 弹挤压拉伸（outfit_pop 节点 squash & stretch）与
/// pop 星光特效全部在 riv 内。
/// 素材由 `D:\DevProjects\my\rive-projects\douzi\assets-120\gen_outfits_120.py`
/// （圣诞档）与 `assets-118\gen_outfits_118.py`（既有 10 档）确定性生成。
const int kDouziOutfitCount = 12;

/// 小豆子换装档位持久化（SharedPreferences 单键）。
class DouziWardrobeStore {
  /// 档位存储键。
  static const _key = 'douzi.outfit';

  /// 读已存档位；缺省 / 越界一律归 0（原装裙）。
  static Future<int> load() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getInt(_key) ?? 0;
    return (value >= 0 && value < kDouziOutfitCount) ? value : 0;
  }

  /// 落盘档位（越界值夹回合法区间）。
  static Future<void> save(int outfit) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_key, outfit.clamp(0, kDouziOutfitCount - 1));
  }
}

/// 小豆子换装接线器：页面持有，把「衣柜」点击写成 VM number `outfit`。
///
/// rive 云端头的 Douzi Behavior 带 Outfit 状态机层（12 态，`outfit`
/// 等值比较驱动，200ms 交叉淡入 + outfit_pop 整身 Q 弹 + 星光），fr 侧
/// 只需写 VM number，动画与特效全在 riv 内（编辑器原生物，无 Luau 参与）。
///
/// 当前 fr runtime `assets/rive/douzi.riv` 仍是 12-23 去水印版（无
/// `outfit` 属性）：`number('outfit')` 取到 null → [available] false、
/// [cycle] 返回 null，衣柜按钮停用且不报错（照 #110 drowse 先例：
/// 旧 riv 缺属性则链停用）。主人导出无水印新版 riv 替换 runtime 后，
/// 同一代码自动点亮。
class DouziWardrobe {
  rive.ViewModelInstanceNumber? _prop;
  bool _disposed = false;

  /// riv 是否带 outfit 属性（决定衣柜按钮可用性）。
  bool get available => !_disposed && _prop != null;

  /// 当前档位（未加载 / 不可用时 0）。
  int get outfit {
    final prop = _prop;
    if (_disposed || prop == null) return 0;
    return prop.value.round().clamp(0, kDouziOutfitCount - 1);
  }

  /// onLoaded 时接 VM：绑属性并异步播种已存档位（盘 → VM）。
  void attach(rive.ViewModelInstance? vm) {
    _prop = vm?.number('outfit');
    unawaited(_seed());
  }

  Future<void> _seed() async {
    final stored = await DouziWardrobeStore.load();
    final prop = _prop;
    if (_disposed || prop == null) return;
    prop.value = stored.toDouble();
  }

  /// 切到下一档（循环），写 VM 并落盘；不可用返回 null（停用语义）。
  int? cycle() {
    final prop = _prop;
    if (_disposed || prop == null) return null;
    final next = (outfit + 1) % kDouziOutfitCount;
    prop.value = next.toDouble();
    unawaited(DouziWardrobeStore.save(next));
    return next;
  }

  /// 收尾：解除绑定（此后不再触碰 VM）。档位在每次 cycle 时即时落盘，
  /// 无需 dispose 时回存。
  void dispose() {
    _disposed = true;
    _prop = null;
  }
}
