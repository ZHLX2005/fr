import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_svg/flutter_svg.dart';

/// nx-kn 笔记页的定制矢量图标（`assets/nxkn-icons/*.svg`）。
///
/// 这一套是单独为「Obsidian 笔记 + 红链修复」画的（不是 Material 通用图标）：
/// 图标稿里用两处占位色 —— 主轮廓 `#2B3445`、强调点 `#5B7CFA` —— 渲染时按页面
/// 主题替换成 [color] / [accent]（默认 `onSurfaceVariant` / `primary`），
/// 因此亮暗主题和主色切换都能跟着走。
///
/// 资产缺失或 SVG 坏掉时退回 [fallback]（默认 `Icons.image_not_supported_outlined`），
/// 不让一个图标把整页弄红屏。
class NxKnSvgIcon extends StatefulWidget {
  const NxKnSvgIcon(
    this.name, {
    super.key,
    this.size = 22,
    this.color,
    this.accent,
    this.semanticsLabel,
    this.fallback,
  });

  /// 资产基名（`assets/nxkn-icons/<name>.svg`）。
  final String name;
  final double size;

  /// 主轮廓色；null = 主题 `onSurfaceVariant`。
  final Color? color;

  /// 强调点色；null = 主题 `primary`。
  final Color? accent;

  final String? semanticsLabel;

  /// 加载 / 解析失败时的 Material 兜底图标；null = `image_not_supported_outlined`。
  final IconData? fallback;

  static String assetPath(String name) => 'assets/nxkn-icons/$name.svg';

  @override
  State<NxKnSvgIcon> createState() => _NxKnSvgIconState();
}

final Map<String, Future<String>> _nxKnSvgCache = {};

Future<String> _loadNxKnSvg(String name) {
  final cached = _nxKnSvgCache[name];
  if (cached != null) return cached;
  final future = rootBundle.loadString(NxKnSvgIcon.assetPath(name)).catchError((
    Object e,
  ) {
    // 失败不缓存：热重载 / 资产晚注册时下次还能重试
    _nxKnSvgCache.remove(name);
    throw e;
  });
  _nxKnSvgCache[name] = future;
  return future;
}

class _NxKnSvgIconState extends State<NxKnSvgIcon> {
  late Future<String> _future = _loadNxKnSvg(widget.name);

  @override
  void didUpdateWidget(covariant NxKnSvgIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name) _future = _loadNxKnSvg(widget.name);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = widget.color ?? scheme.onSurfaceVariant;
    final accent = widget.accent ?? scheme.primary;
    final fallback = Icon(
      widget.fallback ?? Icons.image_not_supported_outlined,
      size: widget.size,
      color: ink,
    );
    return FutureBuilder<String>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) return fallback;
        final svg = snap.data;
        if (svg == null) {
          return SizedBox(width: widget.size, height: widget.size);
        }
        return SvgPicture.string(
          nxKnColorizeSvg(svg, ink: ink, accent: accent),
          width: widget.size,
          height: widget.size,
          semanticsLabel: widget.semanticsLabel,
          errorBuilder: (_, _, _) => fallback,
        );
      },
    );
  }
}

/// 把图标稿里的占位色替换成主题色（供 [NxKnSvgIcon] 与单测共用）。
///
/// `#2B3445`（含小写）→ `ink`；`#5B7CFA`（含小写）→ `accent`。
/// 半透明色按 `#RRGGBBAA` 输出（flutter_svg 支持 8 位写法）。
String nxKnColorizeSvg(
  String svg, {
  required Color ink,
  required Color accent,
}) {
  return svg
      .replaceAll('#2B3445', _nxKnHex(ink))
      .replaceAll('#2b3445', _nxKnHex(ink))
      .replaceAll('#5B7CFA', _nxKnHex(accent))
      .replaceAll('#5b7cfa', _nxKnHex(accent));
}

String _nxKnHex(Color c) {
  final r = (c.r * 255.0).round() & 0xff;
  final g = (c.g * 255.0).round() & 0xff;
  final b = (c.b * 255.0).round() & 0xff;
  final a = (c.a * 255.0).round() & 0xff;
  final rgb = ((r << 16) | (g << 8) | b).toRadixString(16).padLeft(6, '0');
  return a == 0xff
      ? '#${rgb.toUpperCase()}'
      : '#${rgb.toUpperCase()}${a.toRadixString(16).padLeft(2, '0').toUpperCase()}';
}
