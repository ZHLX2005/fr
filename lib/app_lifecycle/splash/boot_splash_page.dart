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
//   系统阶段（Android 12+ 的 SplashScreenView）会把启动图标统一缩进一个 108dp
//   的方框，与图标自身的 intrinsic 尺寸无关 —— splash_system_icon 的内容在那里
//   实际只有约 84dp。本页是全屏构图，不受这个方框约束，取 141dp 让动效更有
//   主角感；交接时因此会有一次约 1.7 倍的放大，作为「动效登场」接受。
//   画布尺寸按内容反算、而不是写死屏宽比例，保证不同屏宽上都是同一个物理尺寸。
//   弹跳动效由 PeaPodSplashArt 自己承担，本页不再叠入场缩放。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/state/theme_provider.dart';
import 'pea_pod_splash_art.dart';
import 'splash_palette.dart';

class BootSplashPage extends ConsumerWidget {
  const BootSplashPage({super.key});

  /// Flutter 层豆荚的内容边长（dp）。
  ///
  /// 系统阶段的 splash_system_icon 内容约 84dp（被系统 108dp 方框压小），
  /// 本页取 141dp —— 全屏构图下更有存在感，也是各主题下 artSize 的统一基准。
  static const double _contentSize = 141;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeNotifierProvider);
    final palette = SplashPalette.of(mode);
    final scheme = Theme.of(context).colorScheme;
    final surface = scheme.surface;

    // ≈270.8dp 画布 → 内容 141dp；clamp 仅防御极端屏幕
    final artSize = (_contentSize / PeaPodSplashArt.contentRatio)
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
