// Lab 演示图标 —— 用 `assets/lab-demo-icons/` 的 SVG 渲染，按当前主题色着色。
//
// 设计要点：
//
// 1. SVG 资产原始硬编码为「主色 #2B3445 + 强调色 #5B7CFA」。这里在加载后
//    字符串替换这两个色值到当前主题的 `colors.text` 与 `colors.accent`，
//    再喂给 [SvgPicture.string] 渲染——完成「随主题色切换」的要求。
//
// 2. SVG 字符串加载后缓存在静态 map（含 Future），同一资产多次构建只触发
//    一次 `rootBundle.loadString`，48 个 demo 卡片网格不会重复 IO。
//
// 3. `[LabDemoIcon.prewarm]` 提供显式预热入口，`main.dart` 启动时调用一次，
//    让用户进入 Lab 前 SVGs 都已就绪——开 Lab 看不到图标从无到有的闪烁。
//
// 4. `tintLightLevel / tintDarkLevel` 控背景盒的色调亮度（lab 卡片 / 详情弹窗
//    用了同一图标但底色不同，色彩饱和度需要微调）。

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../theme/extensions/color_strategy_extension.dart';
import '../../../theme/colors/strategy/color_strategy/color_strategy.dart';
import '../../../theme/colors/strategy/color_strategy/themes/default.dart';

/// SVG 静态色（来自设计稿）。替换为当前主题的 text / accent。
const String _kSvgInkHex = '#2B3445'; // 笔触 / 主轮廓
const String _kSvgAccentHex = '#5B7CFA'; // 强调点
const String _kSvgInkAltLower = '#2b3445'; // 大小写兜底（少见但保险）
const String _kSvgAccentAltLower = '#5b7cfa';

class LabDemoIcon extends StatefulWidget {
  const LabDemoIcon({
    super.key,
    required this.assetBaseName,
    this.size,
    this.inkColor,
    this.accentColor,
    this.semanticsLabel,
  });

  /// 不含后缀的 SVG 名（与 `assets/lab-demo-icons/{assetBaseName}.svg` 对齐）。
  /// 例如 `'01-clock'`、`'42-reversi'`。
  final String assetBaseName;

  /// 渲染尺寸。null = 让父 LayoutBuilder 决定。SVG viewBox 32×32 时直接用 width/height。
  final double? size;

  /// 覆盖主轮廓色。null = `context.colors.text`（随主题明暗自适应）。
  final Color? inkColor;

  /// 覆盖强调点色。null = `context.colors.accent`（随主题强调色切换）。
  /// 传与 [inkColor] 相同的色 = 双色 SVG 压成单色（底栏选中态着色等场景）。
  final Color? accentColor;

  /// 屏幕阅读器朗读的文字。SVG 文件不携带 `<title>`，所以需要外部传入。
  final String? semanticsLabel;

  @override
  State<LabDemoIcon> createState() => _LabDemoIconState();

  /// 预热一组资产（通常是 Lab 全部 48 个），让首次构建不需要等待 IO。
  ///
  /// 只解决 IO 延迟——**不解决首帧空白**。`FutureBuilder` 与
  /// `SvgPicture.string` 各自都还有 1 帧 placeholder，要彻底消除得用
  /// [prewarmForContext] 把矢量图形也解析好。
  static Future<void> prewarm(Iterable<String> assetBaseNames) async {
    await Future.wait(assetBaseNames.map((n) => _loadSvg(n)));
  }

  /// 单一预热入口，给一个 basename。
  static Future<void> prewarmOne(String assetBaseName) =>
      _loadSvg(assetBaseName);

  /// 按给定主题色把资产解析成 [PictureInfo] 并缓存，让后续 build 走
  /// [RawPicture] 同步绘制。
  ///
  /// 主题切换后 colorize 文本变了，缓存自然未命中 → 下次调用按新色重建。
  static Future<void> prewarmPictures(
    Iterable<String> assetBaseNames, {
    required Color ink,
    required Color accent,
    required Brightness brightness,
  }) async {
    final (fg, acc) = adaptiveLabIconColors(ink, accent, brightness);
    final fgHex = _toHex(fg);
    final accentHex = _toHex(acc);
    await Future.wait(
      assetBaseNames.map((n) async {
        final svg = await _loadSvg(n);
        await _resolvePicture(
          _colorize(svg, inkHex: fgHex, accentHex: accentHex),
        );
      }),
    );
  }

  /// 从 [context] 取当前主题色后预解析。调用方应挂在能拿到主题、且早于
  /// 用户进入 Lab 的位置（`MyApp.build` 的 post-frame）。
  static Future<void> prewarmForContext(
    BuildContext context,
    Iterable<String> assetBaseNames,
  ) {
    final strategy = _resolve(context);
    final brightness = Theme.of(context).colorScheme.brightness;
    return prewarmPictures(
      assetBaseNames,
      ink: strategy.text,
      accent: strategy.accent,
      brightness: brightness,
    );
  }
}

class _LabDemoIconState extends State<LabDemoIcon> {
  @override
  Widget build(BuildContext context) {
    final strategy = _resolve(context);
    final brightness = Theme.of(context).colorScheme.brightness;
    final baseInk = widget.inkColor ?? strategy.text;
    final baseAccent = widget.accentColor ?? strategy.accent;
    final (fg, accent) = adaptiveLabIconColors(baseInk, baseAccent, brightness);
    final fgHex = _toHex(fg);
    final accentHex = _toHex(accent);

    final ready = _readySvg[widget.assetBaseName];
    if (ready != null) {
      final colored = _colorize(ready, inkHex: fgHex, accentHex: accentHex);
      final info = _pictureCache[colored];
      // 两级缓存都命中：同步绘制，首帧即有像素。
      if (info != null) return _paintPicture(info);
      // 文本就绪、图形未解析（主题刚切过）：补解析，完成后重建。
      return FutureBuilder<PictureInfo>(
        future: _resolvePicture(colored),
        builder: (context, snap) {
          if (snap.hasError) return _fallbackIcon(accent);
          if (!snap.hasData) return _placeholder();
          return _paintPicture(snap.data!);
        },
      );
    }

    // 冷启动：SVG 文本还没读回来（正常只在 prewarm 生效前出现）。
    return FutureBuilder<String>(
      future: _loadSvg(widget.assetBaseName),
      builder: (context, snap) {
        // 加载失败：Material 兜底图标 + 控制台报错，绝不静默空白。
        // 最常见根因：pubspec 新增资产后只做了热重载/热重启——资产不重新
        // 打包，rootBundle.loadString 全量 404。完整停止 + flutter run 即恢复。
        if (snap.hasError) {
          assert(() {
            debugPrint(
              'LabDemoIcon[${widget.assetBaseName}] 加载失败: ${snap.error}\n'
              '若为 Unable to load asset：pubspec 新增资产需完整停止 app 后 '
              '重新 flutter run（热重载/热重启不注册新资产）。',
            );
            return true;
          }());
          return _fallbackIcon(accent);
        }
        if (!snap.hasData) return _placeholder();
        final colored = _colorize(
          snap.data!,
          inkHex: fgHex,
          accentHex: accentHex,
        );
        return FutureBuilder<PictureInfo>(
          future: _resolvePicture(colored),
          builder: (context, ps) {
            if (ps.hasError) return _fallbackIcon(accent);
            if (!ps.hasData) return _placeholder();
            return _paintPicture(ps.data!);
          },
        );
      },
    );
  }

  /// 同步绘制已解析的矢量图形。
  ///
  /// 布局口径对齐 vector_graphics 的 `build`：先按 picture 自身尺寸等比
  /// 推出宽高，再 FittedBox 缩放——避免与旧 `SvgPicture.string` 路径出现
  /// 亚像素差异。
  Widget _paintPicture(PictureInfo info) {
    double? width = widget.size;
    double? height = widget.size;
    if (height != null && !info.size.isEmpty) {
      width = height / info.size.height * info.size.width;
    }
    Widget child = FittedBox(
      fit: BoxFit.contain,
      alignment: Alignment.center,
      clipBehavior: Clip.hardEdge,
      child: SizedBox.fromSize(
        size: info.size,
        child: CustomPaint(painter: _PicturePainter(info.picture)),
      ),
    );
    if (width != null && height != null) {
      child = SizedBox(width: width, height: height, child: child);
    }
    return Semantics(
      label: widget.semanticsLabel,
      image: true,
      child: child,
    );
  }

  /// 占一个同等尺寸的盒子，避免布局抖动。
  Widget _placeholder() =>
      SizedBox(width: widget.size, height: widget.size);

  Widget _fallbackIcon(Color accent) =>
      Icon(Icons.widgets_outlined, size: widget.size, color: accent);
}

/// 把已解析的 [ui.Picture] 直接画出来。
///
/// 不用 `SvgPicture`/`RawPicture` 是因为它们（vector_graphics 内部）首帧
/// 必然走 async 拿 PictureInfo；这里 picture 已在缓存里，同步就能画。
class _PicturePainter extends CustomPainter {
  const _PicturePainter(this.picture);

  final ui.Picture picture;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPicture(picture);
  }

  @override
  bool shouldRepaint(_PicturePainter oldDelegate) =>
      !identical(oldDelegate.picture, picture);
}

/// 单例缓存：asset basename → Future[String] 形式的字典，去重 → 一次性 loadString。
///
/// 失败的 future 不留缓存：热重载期资产未注册等瞬态 404 不应钉死整个
/// session——移除后下次构建重新 loadString，完整重启后自然恢复。
final Map<String, Future<String>> _svgCache = {};

/// 已就绪的 SVG 源文本：asset basename → 原始 SVG。
///
/// [build] 同步查它——命中就不必走 [FutureBuilder]，也就没有
/// `ConnectionState.none` 那帧空白（实测每次挂载必有 1 帧）。
final Map<String, String> _readySvg = {};

/// 已解析的矢量图形：colorize 后的 SVG 文本 → [PictureInfo]。
///
/// `SvgPicture.string` 内部（vector_graphics 的 `_loadAssetBytes`）即使命中
/// `_livePictureCache` 也要 async + setState，所以它自己必然还有 1 帧
/// placeholder。命中这里即可用 [RawPicture] 同步绘制，零异步帧。
final Map<String, PictureInfo> _pictureCache = {};

/// 解析中的请求：colorize 后的 SVG 文本 → Future。同一文本并发只解析一次。
final Map<String, Future<PictureInfo>> _pendingPictures = {};

/// [_pictureCache] 条目上限。主题切换会让 key（colorize 文本）失效，
/// 不设上限则 5 套主题 × 48 个资产会一直堆着。
const int _kPictureCacheLimit = 240;

Future<String> _loadSvg(String assetBaseName) {
  final ready = _readySvg[assetBaseName];
  if (ready != null) return Future.value(ready);
  final cached = _svgCache[assetBaseName];
  if (cached != null) return cached;
  final path = 'assets/lab-demo-icons/$assetBaseName.svg';
  final future = rootBundle.loadString(path).then((svg) {
    _readySvg[assetBaseName] = svg;
    return svg;
  }).catchError((Object e) {
    // 失败即出缓存，允许重试（未来 AssetsManifest 更新 / 重启后生效）
    _svgCache.remove(assetBaseName);
    throw e;
  });
  _svgCache[assetBaseName] = future;
  return future;
}

/// 解析 colorize 后的 SVG 文本为 [PictureInfo]，带去重与缓存。
Future<PictureInfo> _resolvePicture(String coloredSvg) {
  final cached = _pictureCache[coloredSvg];
  if (cached != null) return Future.value(cached);
  final pending = _pendingPictures[coloredSvg];
  if (pending != null) return pending;
  final future = vg
      .loadPicture(SvgStringLoader(coloredSvg), null)
      .then((info) {
        _pendingPictures.remove(coloredSvg);
        _pictureCache[coloredSvg] = info;
        if (_pictureCache.length > _kPictureCacheLimit) {
          // Map 保插入序，淘汰最早进来的那些（旧主题色）。
          final stale = _pictureCache.keys
              .take(_pictureCache.length - _kPictureCacheLimit)
              .toList();
          for (final k in stale) {
            _pictureCache.remove(k);
          }
        }
        return info;
      })
      .catchError((Object e) {
        _pendingPictures.remove(coloredSvg);
        throw e;
      });
  _pendingPictures[coloredSvg] = future;
  return future;
}


/// 把设计稿硬编码的两种颜色替换成主题色。
String _colorize(
  String svg, {
  required String inkHex,
  required String accentHex,
}) {
  return svg
      .replaceAll(_kSvgInkHex, inkHex)
      .replaceAll(_kSvgInkAltLower, inkHex)
      .replaceAll(_kSvgAccentHex, accentHex)
      .replaceAll(_kSvgAccentAltLower, accentHex);
}

/// 色值替换的可测出口：输入原始 SVG 文本，输出替换后的文本。
/// `flutter test` 里断言换色正确性用它，不走渲染管线。
@visibleForTesting
String colorizeLabSvg(String svg, {required Color ink, required Color accent}) {
  return _colorize(svg, inkHex: _toHex(ink), accentHex: _toHex(accent));
}

/// 双色图标自适应着色：在传入的 ink/accent 基础上保证与强调点的明度差，
/// 让设计稿「深轮廓 + 中高亮强调」对比关系不随主题偏色而失效。
///
/// 规则：
///  - 深色主题（暮紫/暗黑）：轮廓向黑 lerp 35%，accent 维持——让 accent
///    成为图标最亮元素（暗黑 primary 必为最亮）；策略选「暗底亮 icon」
///  - 亮色主题：明度差 ≥ 0.28 时原样；不足时把 accent 提到 L 0.62（cobalt
///    深宝蓝 / zen 深鼠尾草等暗 primary 在浅背景上提亮）
///
/// 调用方显式传 inkColor/accentColor 时同样适用——adaptive 跑在传入色对
/// 上，让 dim/lift 与底栏 / 设置 / 收藏等场景统一表现。
@visibleForTesting
(Color ink, Color accent) adaptiveLabIconColors(
  Color baseInk,
  Color baseAccent,
  Brightness brightness,
) {
  if (brightness == Brightness.dark) {
    return (Color.lerp(baseInk, Colors.black, 0.35)!, baseAccent);
  }
  final inkL = HSLColor.fromColor(baseInk).lightness;
  final accentL = HSLColor.fromColor(baseAccent).lightness;
  if ((inkL - accentL).abs() >= 0.28) return (baseInk, baseAccent);
  return (
    baseInk,
    HSLColor.fromColor(baseAccent).withLightness(0.62).toColor(),
  );
}

/// Flutter [Color] 转 `#RRGGBB` hex（半透明时 `#RRGGBBAA`，flutter_svg 支持
/// 8 位写法）。此前丢弃 alpha 导致底栏未选中态（primary@42%）渲染成全亮度
/// ——选中/未选中无区别的根因。
String _toHex(Color c) {
  final r = (c.r * 255.0).round() & 0xff;
  final g = (c.g * 255.0).round() & 0xff;
  final b = (c.b * 255.0).round() & 0xff;
  final a = (c.a * 255.0).round() & 0xff;
  final rgb = ((r << 16) | (g << 8) | b).toRadixString(16).padLeft(6, '0');
  return a == 0xff
      ? '#${rgb.toUpperCase()}'
      : '#${rgb.toUpperCase()}${a.toRadixString(16).padLeft(2, '0').toUpperCase()}';
}

ColorStrategy _resolve(BuildContext context) {
  final ext = Theme.of(context).extension<ColorStrategyExtension>();
  if (ext != null) return ext.strategy;
  return DefaultColorStrategy.of(Theme.of(context).colorScheme);
}

/// 测试钩子：清空 SVG 缓存。仅 `flutter test` 用。
///
/// 必须 dispose 掉 [ui.Picture]：它是 native 资源，只丢引用会让测试框架的
/// leak 检查在 teardown 卡住（实测多用例连续跑会 stall）。
@visibleForTesting
void debugResetLabDemoIconCache() {
  for (final info in _pictureCache.values) {
    info.picture.dispose();
  }
  _svgCache.clear();
  _readySvg.clear();
  _pictureCache.clear();
  _pendingPictures.clear();
}

/// 测试钩子：当前已同步就绪的资产数（SVG 文本 + 已解析图形）。
@visibleForTesting
int debugReadySvgCount() => _readySvg.length;

/// 测试钩子：当前已缓存的 [PictureInfo] 数。
@visibleForTesting
int debugPictureCacheCount() => _pictureCache.length;

// ── LabIconKind / slug→asset 查表 ──

class LabIconKind {
  const LabIconKind._(this._value);
  final String _value;

  /// 未登记 / 没有专属 SVG 的 demo，由调用方决定兜底。
  static const LabIconKind fallback = LabIconKind._('');

  /// SVG basename；空串 = fallback。
  String get assetBaseName => _value;

  @override
  String toString() => _value.isEmpty ? '__fallback__' : _value;

  /// 是否未登记。
  bool get isFallback => _value.isEmpty;
}

/// 把 demo slug 映射到 SVG basename（不含 `.svg` 后缀）。
///
/// 返回 [LabIconKind.fallback] 时调用方按各自约定兜底（demo card 用通用图标）。
LabIconKind labIconForDemoSlug(String demoSlug) {
  final mapped = _slugToAsset[demoSlug];
  if (mapped == null) return LabIconKind.fallback;
  return LabIconKind._(mapped);
}

/// 当前 demo 用到的全部 SVG basename（不重复），用 [LabDemoIcon.prewarm] 一次性预热。
List<String> get allLabIconAssetBaseNames =>
    _slugToAsset.values.toSet().toList()..sort();

const Map<String, String> _slugToAsset = {
  // ── 效率 · 系统 ─────────────────────────────────────────
  'clock': '01-clock',
  'calendar': '02-calendar-todo',
  'torch': '03-flashlight',
  'recorder': '04-recorder',
  'volume-decay': '05-volume-fade',
  'metronome': '06-metronome',
  'sensor': '07-sensor',
  'network': '08-network',
  'message_net': '09-message-net',
  'storage-analyze': '10-storage-analysis',
  'gallery': '11-gallery-manage',
  'pigment-palette': '12-palette',
  'overlay': '13-floating-capture',
  'word-drag': '14-word-drag',
  'price-compare': '15-price-calc',
  'body-map': '16-body-record',
  'bottom-bar': '17-bottom-nav',
  'block-editor': '18-block-editor',
  'api-test': '19-api-test',
  'schema': '20-schema-link',
  'kvcli-todo': '21-kv-list',
  'notion-image-host': '22-notion-image-host',
  'github': '23-github',
  'web-bookmark': '24-web-bookmarks',
  'novel-reader': '25-novel-reader',
  'remotetype': '26-remote-input',
  'relation-calc': '27-relation-calc',
  'rive-demo': '28-rive-demo',
  'crash-log': '29-crash-log',
  'double-time': '30-double-time',
  'auth-login': '31-auth-login',
  'line': '32-line',

  // ── 协作 ─────────────────────────────────────────────────
  'cowrite-lua': '33-collab-note',
  'reaction-test': '34-reaction-test',

  // ── 游戏 ─────────────────────────────────────────────────
  'game-2048': '35-2048',
  'tetris-lua': '36-tetris',
  'snake': '37-snake',
  'gomoku-lua': '38-gomoku',
  'go-lua': '39-go',
  'chess-online': '40-chess',
  'jungle-chess': '41-animal-chess',
  'reversi-lua': '42-reversi',
  'coup-lua': '43-coup',
  'surround-game': '44-blockade',
  'sudoku-lua': '45-sudoku',
  'team-card-lua': '46-team-cards',
  'jungle-chess-lua': '47-animal-chess-online',
  'surround-game-lua': '48-blockade-online',
  'draughts-lua': '50-draughts',
  'xiangqi-lua': '49-xiangqi',
  'notification-pull': '51-notification-pull',

  // ── 后增 demo（设计稿 48 张之外补绘的 52/53）────────────────
  'ai-gallery': '52-ai-gallery',
  'mn-ws': '53-mn-ws',

  // ── 后增 demo（fr #38 补绘的 54/55）──────────────────────────
  'timetable': '54-timetable',
  'focus': '55-pomodoro',
};

/// 测试与 lint 用：覆盖率提示。所有 48 个 asset 都应至少被一个 demo slug 引用。
@visibleForTesting
Map<String, String> debugLabIconMapping() => Map.unmodifiable(_slugToAsset);
