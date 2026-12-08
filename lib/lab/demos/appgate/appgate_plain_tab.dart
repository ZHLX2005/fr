import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/context/colors.dart';
import '../../../design_tokens/radius.dart';
import 'appgate_capture_detail.dart';
import 'appgate_models.dart';
import 'appgate_palette.dart';
import 'appgate_plaintext.dart';
import 'appgate_service.dart';

/// 明文 Tab：只列已解密的明文记录，正文直接在列表可见（反馈第 4 轮）。
///
/// 此前明文混在「抓包」实时流里（每条原始 TCP 包都占一行，明文记录被淹没），
/// 且必须逐条点进详情才能看到内容——表现为「看不见任何明文」。本 tab：
/// - 只收 `hasPlaintext` 记录，请求行 / 状态行 + 正文预览直接铺在行上；
/// - 空态给出「为什么没有明文」的三步排查（开关 / 目标 / CA）；
/// - 点行进入与抓包详情同源的完整明文视图。
class AppGatePlainTab extends StatefulWidget {
  final Stream<CaptureRecord> captureStream;

  const AppGatePlainTab({super.key, required this.captureStream});

  @override
  State<AppGatePlainTab> createState() => _AppGatePlainTabState();
}

class _AppGatePlainTabState extends State<AppGatePlainTab> {
  final List<CaptureRecord> _records = [];
  StreamSubscription<CaptureRecord>? _sub;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _sub = widget.captureStream.listen((e) {
      if (!e.hasPlaintext || !mounted) return;
      setState(() => _insert(e));
    });
    // 首次进入先拉原生缓存：广播流的补发只发生在最早订阅者身上，若用户先逛了
    // 「抓包」tab 再进本页，事件流里没有历史明文——这正是「看不见任何明文」
    // 的一种成因，缓存兜底让本页任何时候进入都能看到已抓到的明文。
    _loadRecent();
  }

  Future<void> _loadRecent() async {
    final List<CaptureRecord> cached;
    try {
      cached = await AppGateService.instance.recentCaptures(limit: 500);
    } catch (_) {
      return; // 通道不可用（测试环境 / 非安卓）时静默跳过，流事件仍是主通路
    }
    if (!mounted) return;
    final plain = cached.where((r) => r.hasPlaintext).toList();
    if (plain.isEmpty) return;
    setState(() {
      // 缓存是旧→新，倒序插入保持「最新在上」；与流事件按 id 去重
      for (final r in plain.reversed) {
        if (!_records.any((e) => e.id == r.id)) _insert(r);
      }
    });
  }

  void _insert(CaptureRecord e) {
    if (_records.any((r) => r.id == e.id)) return;
    _records.insert(0, e);
    if (_records.length > 500) _records.removeLast();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  List<CaptureRecord> get _visible {
    if (_filter.trim().isEmpty) return _records;
    final q = _filter.toLowerCase();
    return _records
        .where(
          (r) =>
              r.appName.toLowerCase().contains(q) ||
              r.dstIp.toLowerCase().contains(q) ||
              r.plaintext.toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      children: [
        _buildToolbar(context),
        Divider(height: 1, color: c.scheme.outlineVariant),
        Expanded(
          child: _visible.isEmpty
              ? _buildEmpty(context)
              : ListView.separated(
                  itemCount: _visible.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    indent: 16,
                    color: c.scheme.outlineVariant.withValues(alpha: .5),
                  ),
                  itemBuilder: (_, i) => _buildRow(context, _visible[i]),
                ),
        ),
      ],
    );
  }

  Widget _buildToolbar(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              onChanged: (v) => setState(() => _filter = v),
              decoration: InputDecoration(
                hintText: '过滤：应用 / 域名 / 正文内容',
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                filled: true,
                fillColor: c.scheme.surfaceContainerLowest,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: '清空',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () => setState(() => _records.clear()),
          ),
        ],
      ),
    );
  }

  /// 空态：无记录时给「为什么没有明文」排查指引；有记录但过滤无匹配时只说无匹配。
  Widget _buildEmpty(BuildContext context) {
    final c = context.colors;
    if (_records.isNotEmpty) {
      return Center(
        child: Text(
          '没有匹配「$_filter」的明文记录',
          style: TextStyle(color: c.textMuted, fontSize: 13),
        ),
      );
    }
    final plain = appGatePlainColor(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_open, size: 56, color: plain),
            const SizedBox(height: 12),
            Text('暂无明文记录', style: TextStyle(color: c.text, fontSize: 15)),
            const SizedBox(height: 10),
            Text(
              '明文只包含「HTTPS 解密命中」的请求与响应。\n'
              '看不到明文时按顺序检查：\n'
              '1. 网关页已打开「HTTPS 解密」开关；\n'
              '2. 已配置目标域名或勾选目标应用；\n'
              '3. 目标应用已信任导出的 Root CA\n'
              '   （未信任 / 证书固定会回退透传，抓包页\n'
              '   会留下 TLS 拒绝说明记录）。',
              style: TextStyle(color: c.textMuted, fontSize: 12, height: 1.6),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(BuildContext context, CaptureRecord r) {
    final c = context.colors;
    final plain = appGatePlainColor(context);
    final p = AppGatePlaintext.parse(r.plaintext);
    final bodyPreview = _bodyPreview(p);
    return InkWell(
      onTap: () => showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (_) => AppGateCaptureDetailSheet(record: r),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: plain.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                  child: Text(
                    r.protocol,
                    style: TextStyle(
                      color: plain,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    p.startLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                Text(
                  r.timeLabel,
                  style: TextStyle(color: c.textMuted, fontSize: 11),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              r.appName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.textMuted, fontSize: 11),
            ),
            if (bodyPreview != null) ...[
              const SizedBox(height: 5),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: c.scheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  bodyPreview,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.text.withValues(alpha: .85),
                    fontSize: 10.5,
                    fontFamily: 'monospace',
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 行内正文预览：前 3 行、压掉换行；无正文返回 null。
  String? _bodyPreview(AppGatePlaintext p) {
    if (p.body.isEmpty) return null;
    if (p.bodyLooksBinary) return '（二进制正文，点击查看）';
    final lines = p.body
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .take(3)
        .join(' ⏎ ');
    if (lines.isEmpty) return null;
    return lines.length > 240 ? '${lines.substring(0, 240)}…' : lines;
  }
}
