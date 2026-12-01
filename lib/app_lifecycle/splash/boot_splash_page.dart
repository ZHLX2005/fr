// 启动页（Flutter 层）。
//
// 为什么还要有这一层（原生已经有图标了）：
//   Android 12+ 的系统启动页只能把图标放进直径 192dp 的圆里，而且只能固定用
//   默认（mint）配色 —— 系统在应用进程启动_之前_就画完了它，读不到用户选的
//   主题。所以系统阶段负责「点亮即见 logo」，这里负责换成用户自己的主题配色、
//   去掉圆形遮罩给出全屏构图，顺带把启动期的初始化等完再进首页。
//
// 主题接轨：
//   底色取当前 ColorScheme.surface，图形配色由 SplashPalette.of(主题) 决定，
//   与 android/res/drawable/splash_bg_<theme>.xml 的选择规则一一对应，
//   所以「原生启动窗口 → Flutter 启动页」两次交接都是零色差。
//
// 尺寸衔接：
//   画布尺寸按「内容 = 系统图标的 141dp」反算，而不是写死屏宽比例。这样
//   系统圆形图标 → Flutter 全屏图形是同一个物理尺寸，交接只差「遮罩消失 +
//   换配色」，logo 不会在首帧忽然变大或变小（早期按屏宽 0.62 取值时，
//   360dp 小屏上内容只有 116dp，会比系统图标小 18%，视觉上像缩了一下）。
//   弹跳动效由 PeaPodSplashArt 自己承担，本页不再叠入场缩放。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/state/theme_provider.dart';
import 'pea_pod_splash_art.dart';
import 'splash_palette.dart';

class BootSplashPage extends ConsumerWidget {
  const BootSplashPage({super.key});

  /// Android 12+ 系统 SplashScreen 图标的内容边长（288dp 画布 × 0.72 缩放，
  /// 豆荚 bbox 高 305 单位 × 0.72 × 0.643dp/单位 ≈ 141dp）。
  static const double _systemIconContent = 141;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeNotifierProvider);
    final palette = SplashPalette.of(mode);
    final scheme = Theme.of(context).colorScheme;
    final surface = scheme.surface;

    // ≈270.8dp 画布 → 内容 141dp，与系统图标同尺寸；clamp 仅防御极端屏幕
    final artSize = (_systemIconContent / PeaPodSplashArt.contentRatio)
        .clamp(240.0, 300.0);

    // 状态栏/导航栏与底色同色：原生 LaunchTheme 已按主题设过一遍，这里是同一套
    // 取值再声明一次 —— Android 15 起 window.statusBarColor 被强制忽略，
    // 系统栏透明、由本层底色透出；提前声明可保证两种情况观感一致，也保证用户
    // 在启动页期间切换主题时状态栏跟着变。
    final isDark = scheme.brightness == Brightness.dark;
    final iconBrightness = isDark ? Brightness.light : Brightness.dark;
    final overlay = SystemUiOverlayStyle(
      statusBarColor: surface,
      statusBarIconBrightness: iconBrightness,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: surface,
      systemNavigationBarIconBrightness: iconBrightness,
      systemNavigationBarDividerColor: surface,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay,
      child: ColoredBox(
        color: surface,
        child: Center(
          child: PeaPodSplashArt(
            key: ValueKey(mode),
            palette: palette,
            size: artSize,
          ),
        ),
      ),
    );
  }
}
