import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../../design_tokens/radius.dart';
import '../../../../design_tokens/spacing.dart';

/// 笔记正文图片组件（nx-kn）。
///
/// nx-kn 的笔记图片有两种写法，同一条链路渲染：
///   · Obsidian 嵌入 `![[assets/a.png]]` / `![[assets/a.png|300]]`
///   · 标准 Markdown `![说明](assets/a.png)` / `![说明](https://…)`
///
/// 本机图片不在 nx-kn 的 HTTP 面上，而是 vault 里的附件：服务端只有
/// `GET /api/obsidian/asset?file=<vault 相对路径>` 这一个按路径取字节的口子。
/// 所以这里按 [nxknAssetCandidates] 生成候选路径，由页面提供的 [NxKnImageLoader]
/// 逐个去取（列表里的 loader 已经带了缓存与 404 换下一个候选的逻辑）。
typedef NxKnImageLoader = Future<Uint8List?> Function(String src);

/// Obsidian 里当图片处理的扩展名。`![[foo.md]]` 这类不是图片，是笔记嵌入。
const Set<String> kNxKnImageExts = {
  'png',
  'jpg',
  'jpeg',
  'gif',
  'webp',
  'bmp',
  'ico',
  'svg',
  'avif',
  'tif',
  'tiff',
};

/// 写入 `![[…]]` 的目标是不是一张图片（看扩展名）。
bool nxknLooksLikeImagePath(String target) {
  final clean = target.split('|').first.split('#').first.trim();
  final ext = _extOf(clean);
  return ext.isNotEmpty && kNxKnImageExts.contains(ext);
}

/// 图片目标是网络地址吗（这类不走 vault 附件接口，直接 `Image.network`）。
bool nxknIsRemoteSrc(String src) {
  final s = src.trim().toLowerCase();
  return s.startsWith('http://') || s.startsWith('https://');
}

/// 把笔记里的图片目标解析成**按顺序尝试的 vault 相对路径**。
///
/// 口径对齐 Obsidian 的链接解析：
///   · 相对路径先按「笔记所在目录」解析（`dir/note.md` 里的 `a.png` → `dir/a.png`）；
///   · 再按「vault 根」解析（Obsidian 里根相对写法也常见）；
///   · `/` 开头只按根算；`..` 可以往上退，但退到 vault 外面直接丢弃；
///   · `%20` 这类转义还原；`#锚点` / `?查询` 剥掉。
///
/// 返回空列表：网络地址、空串、或路径逃出了 vault（调用方据此报「路径无效」）。
List<String> nxknAssetCandidates(String rawSrc, {String? noteFile}) {
  var src = rawSrc.trim();
  if (src.isEmpty) return const [];
  if (src.length >= 2 && src.startsWith('<') && src.endsWith('>')) {
    src = src.substring(1, src.length - 1).trim();
  }
  if (!nxknIsRemoteSrc(src)) {
    try {
      src = Uri.decodeFull(src);
    } on Object {
      // 非法 % 转义就按原样当路径，不因此炸掉整篇笔记
    }
  }
  if (nxknIsRemoteSrc(src)) return const [];
  src = src.replaceAll('\\', '/');
  final hash = src.indexOf('#');
  if (hash >= 0) src = src.substring(0, hash);
  final query = src.indexOf('?');
  if (query >= 0) src = src.substring(0, query);
  src = src.trim();
  if (src.isEmpty) return const [];

  final noteDir = _dirOf((noteFile ?? '').replaceAll('\\', '/'));
  final out = <String>[];
  void add(String path) {
    final normalized = _normalizeRel(path);
    if (normalized.isNotEmpty && !out.contains(normalized)) out.add(normalized);
  }

  if (src.startsWith('/')) {
    add(src.substring(1));
  } else {
    add(noteDir.isEmpty ? src : '$noteDir/$src');
    add(src);
  }
  return out;
}

String _normalizeRel(String path) {
  final out = <String>[];
  for (final part in path.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (out.isEmpty) return ''; // 逃出 vault 根 → 无效
      out.removeLast();
      continue;
    }
    out.add(part);
  }
  return out.join('/');
}

String _dirOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

String _baseNameOf(String path) {
  final clean = path.split('?').first.split('#').first;
  final i = clean.lastIndexOf('/');
  return i < 0 ? clean : clean.substring(i + 1);
}

String _extOf(String path) {
  final clean = path.split('?').first.split('#').first;
  final slash = clean.lastIndexOf('/');
  final dot = clean.lastIndexOf('.');
  if (dot <= slash || dot == clean.length - 1) return '';
  return clean.substring(dot + 1).toLowerCase();
}

/// 正文里的一张图片：加载 / 失败重试 / 点开全屏三态。
///
/// 和 nx-kv 的附件图同一套做法（取字节 → `Image.memory` → 全屏可缩放）：
/// 一张图坏了只在自己那块给「重试」，不连累正文其它段落。
class NxKnMarkdownImage extends StatefulWidget {
  const NxKnMarkdownImage({
    super.key,
    required this.src,
    this.alt = '',
    this.width,
    this.height,
    this.loader,
    this.maxHeight = 380,
  });

  /// 已解码的图片目标（vault 相对路径或 http(s) URL）。
  final String src;
  final String alt;
  final double? width;
  final double? height;

  /// 本机图片的字节读取器；null = 画不出来（探针/测试未接 loader）。
  final NxKnImageLoader? loader;
  final double maxHeight;

  @override
  State<NxKnMarkdownImage> createState() => _NxKnMarkdownImageState();
}

class _NxKnMarkdownImageState extends State<NxKnMarkdownImage> {
  late Future<Uint8List?> _future = _load();
  Object? _error;
  int _remoteAttempt = 0;

  bool get _remote => nxknIsRemoteSrc(widget.src);

  @override
  void didUpdateWidget(covariant NxKnMarkdownImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.src != widget.src || oldWidget.loader != widget.loader) {
      _future = _load();
      _remoteAttempt = 0;
    }
  }

  /// 错误必须在源头吃掉：Future 可能在 FutureBuilder 订阅之前就失败，
  /// 那样会被 Dart 当「未处理异常」报出来（线上一片红字）。
  Future<Uint8List?> _load() async {
    _error = null;
    final loader = widget.loader;
    if (loader == null) {
      _error = StateError('没有配置图片读取器');
      return null;
    }
    try {
      final bytes = await loader(widget.src);
      _error = null;
      return bytes;
    } on Object catch (e) {
      _error = e;
      return null;
    }
  }

  void _retry() {
    setState(() {
      _future = _load();
      _remoteAttempt++;
    });
  }

  String get _label => widget.alt.trim().isNotEmpty
      ? widget.alt.trim()
      : _baseNameOf(widget.src);

  @override
  Widget build(BuildContext context) {
    if (_remote) return _buildRemote(context);
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return _placeholder(context);
        }
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) return _failed(context);
        return _visual(context, bytes);
      },
    );
  }

  Widget _buildRemote(BuildContext context) {
    final isSvg = _extOf(widget.src) == 'svg';
    final Widget child;
    if (isSvg) {
      child = SvgPicture.network(
        widget.src,
        key: ValueKey('${widget.src}#$_remoteAttempt'),
        width: widget.width,
        height: widget.height,
        fit: BoxFit.contain,
        placeholderBuilder: (_) => _placeholder(context),
        errorBuilder: (_, _, _) => _failedText(context, '网络图片加载失败'),
      );
    } else {
      child = Image.network(
        widget.src,
        key: ValueKey('${widget.src}#$_remoteAttempt'),
        width: widget.width,
        height: widget.height,
        fit: BoxFit.contain,
        alignment: Alignment.centerLeft,
        loadingBuilder: (c, child, progress) =>
            progress == null ? child : _placeholder(context),
        errorBuilder: (_, _, _) => _failedText(context, '网络图片加载失败'),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      child: GestureDetector(
        onTap: () => _openViewer(context, NetworkImage(widget.src)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: widget.width ?? double.infinity,
            maxHeight: widget.maxHeight,
          ),
          child: ClipRRect(borderRadius: AppBorderRadius.allMd, child: child),
        ),
      ),
    );
  }

  Widget _visual(BuildContext context, Uint8List bytes) {
    final isSvg = _extOf(widget.src) == 'svg';
    final Widget image;
    if (isSvg) {
      image = SvgPicture.memory(
        bytes,
        width: widget.width,
        height: widget.height,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => _brokenText(context),
      );
    } else {
      image = Image.memory(
        bytes,
        width: widget.width,
        height: widget.height,
        fit: BoxFit.contain,
        alignment: Alignment.centerLeft,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _brokenText(context),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      child: GestureDetector(
        onTap: () => _openViewer(context, MemoryImage(bytes)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: widget.width ?? double.infinity,
            maxHeight: widget.maxHeight,
          ),
          child: ClipRRect(borderRadius: AppBorderRadius.allMd, child: image),
        ),
      ),
    );
  }

  Widget _placeholder(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 92,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: AppBorderRadius.allMd,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(
            '正在加载图片…',
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _brokenText(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xs),
      child: Row(
        children: [
          Icon(Icons.broken_image_outlined, size: 15, color: cs.error),
          const SizedBox(width: AppSpacing.xxs),
          Expanded(
            child: Text(
              '这张图画不出来（格式不支持）',
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  Widget _failed(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: cs.errorContainer.withValues(alpha: 0.28),
        borderRadius: AppBorderRadius.allMd,
      ),
      child: Row(
        children: [
          Icon(Icons.broken_image_outlined, size: 16, color: cs.error),
          const SizedBox(width: AppSpacing.xxs),
          Expanded(
            child: Text(
              _error is StateError
                  ? '图片加载失败：${(_error as StateError).message}'
                  : '图片加载失败：$_label（${widget.src}）',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: cs.error),
            ),
          ),
          TextButton(
            onPressed: _retry,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('重试', style: TextStyle(fontSize: 11)),
          ),
        ],
      ),
    );
  }

  Widget _failedText(BuildContext context, String text) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(Icons.broken_image_outlined, size: 16, color: cs.error),
        const SizedBox(width: AppSpacing.xxs),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 11, color: cs.error)),
        ),
        TextButton(
          onPressed: _retry,
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('重试', style: TextStyle(fontSize: 11)),
        ),
      ],
    );
  }

  void _openViewer(BuildContext context, ImageProvider provider) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => NxKnImageViewer(name: _label, image: provider),
      ),
    );
  }
}

/// 全屏看图：黑底 + 双指缩放；一行淡色文件名足够，不挂 AppBar 抢高度。
class NxKnImageViewer extends StatelessWidget {
  const NxKnImageViewer({super.key, required this.name, required this.image});

  final String name;
  final ImageProvider image;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: () => Navigator.of(context).maybePop(),
              child: InteractiveViewer(
                maxScale: 6,
                child: Center(
                  child: Image(
                    image: image,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Icon(
                      Icons.broken_image_outlined,
                      color: Colors.white54,
                      size: 48,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white70,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
