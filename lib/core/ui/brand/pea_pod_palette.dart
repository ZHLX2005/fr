// 豆荚图形（品牌图形）配色方案 —— 与 app 的 7 套主题一一对应。
//
// 来源：temp/splash_svg/preview.html 的 5 套平涂方案（去掉原来的粉→紫→蓝渐变，
// 豆荚改单色、加一圈同色系深一档的「豆窝」托住三颗豆）。
// 5 套方案覆盖 7 套主题：ink / purple / dark 三套偏中性的主题共用 mistgray
// （雾灰蓝）方案，靠底色差异区分调性。
//
// 约定：底色不在本文件定义，由使用方从 Theme.of(context).colorScheme 取
// （页头用 cs.surface 这类与主题成对的底色），避免图形与容器撞色。

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../theme/state/theme_provider.dart' show AppThemeMode;

@immutable
class PeaPodPalette {
  const PeaPodPalette({
    required this.pod,
    required this.hollow,
    required this.dots,
    this.highlightOpacity = 0.45,
    this.hasDotGlints = true,
    this.debugName = '',
  });

  /// 豆荚主体（平涂）
  final Color pod;

  /// 豆窝色：同色系深一档，作为三颗豆的凹槽底色
  final Color hollow;

  /// 三颗豆的填充色（从下往上）
  final List<Color> dots;

  /// 豆荚左侧白色高光条的不透明度
  final double highlightOpacity;

  /// 是否绘制每颗豆上的小白点高光（雾灰蓝方案原稿没有，改用三档明度分层次）
  final bool hasDotGlints;

  final String debugName;

  /// 天空蓝 —— 宝蓝主题（cobalt）
  static const skyblue = PeaPodPalette(
    pod: Color(0xFF7FB3F0),
    hollow: Color(0xFF619BE4),
    dots: [Color(0xFFF7A6C6), Color(0xFFB39CE9), Color(0xFF6FA8EE)],
    debugName: 'skyblue',
  );

  /// 薄荷绿 —— 茶禅主题（zen）
  static const mint = PeaPodPalette(
    pod: Color(0xFF8BD2A5),
    hollow: Color(0xFF68BD88),
    dots: [Color(0xFFF6AEC2), Color(0xFFF6D277), Color(0xFF5FC78B)],
    debugName: 'mint',
  );

  /// 樱花粉 —— 粉雾主题（rose）
  static const sakura = PeaPodPalette(
    pod: Color(0xFFF4A6BC),
    hollow: Color(0xFFEA87A5),
    dots: [Color(0xFFF48CAC), Color(0xFFBFA4EB), Color(0xFF94BDF3)],
    highlightOpacity: 0.5,
    debugName: 'sakura',
  );

  /// 奶油橙 —— 柠檬鼠尾草主题（lemon）
  static const creamOrange = PeaPodPalette(
    pod: Color(0xFFF7A269),
    hollow: Color(0xFFF0894A),
    dots: [Color(0xFFF5877A), Color(0xFFAC9AE1), Color(0xFF7FAFF0)],
    highlightOpacity: 0.5,
    debugName: 'creamorange',
  );

  /// 雾灰蓝 —— 墨白 / 暮紫 / 暗黑主题（ink / purple / dark）
  static const mistGray = PeaPodPalette(
    pod: Color(0xFFA8B7C7),
    hollow: Color(0xFF8DA0B4),
    dots: [Color(0xFF667C93), Color(0xFF4B6078), Color(0xFF32475E)],
    highlightOpacity: 0.3,
    hasDotGlints: false,
    debugName: 'mistgray',
  );

  /// 主题 → 配色。与 android/res/drawable/splash_bg_*.xml 的选择逻辑保持一致，
  /// 使冷启动图标（固定 mint）与页头品牌图形在同一主题下保持同一语义。
  static PeaPodPalette of(AppThemeMode mode) => switch (mode) {
    AppThemeMode.zen => mint,
    AppThemeMode.rose => sakura,
    AppThemeMode.lemon => creamOrange,
    AppThemeMode.cobalt => skyblue,
    AppThemeMode.ink || AppThemeMode.purple || AppThemeMode.dark => mistGray,
  };
}
