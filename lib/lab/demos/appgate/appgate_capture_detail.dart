import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/colors/strategy/color_strategy/color_strategy.dart'
    show ColorStrategy;
import '../../../core/theme/context/colors.dart';
import '../../../design_tokens/radius.dart';
import 'appgate_models.dart';
import 'appgate_plaintext.dart';

/// 抓包详情：明文视图 / Hex 视图双形态。
///
/// 反馈第 3 轮：解密记录新增「明文」入口（请求行 + 头部 + 正文分区展示），
/// 与原始「Hex」视图用分段控件明确区分；原始记录保持仅 Hex。
/// 从 capture_tab 提取为公共组件，供「抓包 Tab」与「应用入口 → 该应用抓包」
/// 两处复用，保持展示逻辑单一来源。
class AppGateCaptureDetailSheet extends StatefulWidget {
  final CaptureRecord record;
  const AppGateCaptureDetailSheet({super.key, required this.record});

  @override
  State<AppGateCaptureDetailSheet> createState() =>
      _AppGateCaptureDetailSheetState();
}

enum _DetailView { plaintext, hex }

class _AppGateCaptureDetailSheetState
    extends State<AppGateCaptureDetailSheet> {
  late _DetailView _view;

  @override
  void initState() {
    super.initState();
    // 有明文默认看明文；纯原始记录直接落在 Hex（原行为）
    _view = widget.record.hasPlaintext ? _DetailView.plaintext : _DetailView.hex;
  }

  bool get _hasPlain => widget.record.hasPlaintext;
  bool get _hasHex => widget.record.rawHex.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final r = widget.record;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .72,
      maxChildSize: .92,
      builder: (_, controller) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
            child: Row(
              children: [
                Icon(
                  _hasPlain ? Icons.lock_open : Icons.data_object,
                  color: _hasPlain ? Colors.green : c.accent,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${r.protocol} · ${r.appName}',
                    style: TextStyle(
                      color: c.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                _buildKindBadge(c),
                IconButton(
                  icon: const Icon(Icons.copy, size: 20),
                  tooltip: _view == _DetailView.plaintext ? '复制明文' : '复制 Hex',
                  onPressed: _copyCurrent,
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          if (_hasPlain && _hasHex) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: SegmentedButton<_DetailView>(
                segments: const [
                  ButtonSegment(
                    value: _DetailView.plaintext,
                    label: Text('明文'),
                    icon: Icon(Icons.lock_open, size: 16),
                  ),
                  ButtonSegment(
                    value: _DetailView.hex,
                    label: Text('Hex'),
                    icon: Icon(Icons.data_object, size: 16),
                  ),
                ],
                selected: {_view},
                onSelectionChanged: (s) => setState(() => _view = s.first),
                showSelectedIcon: false,
              ),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Icon(
                    _hasPlain ? Icons.lock_open : Icons.data_object,
                    size: 13,
                    color: c.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _hasPlain ? '明文 · 已解密' : '原始报文 · Hex',
                    style: TextStyle(color: c.textMuted, fontSize: 11),
                  ),
                ],
              ),
            ),
          Divider(height: 1, color: c.scheme.outlineVariant),
          Expanded(
            child: ListView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                _kv(context, '解析摘要', r.summary),
                _kv(context, '源', r.endpoint.split('→').first.trim()),
                _kv(context, '目的', r.endpoint.split('→').last.trim()),
                _kv(context, '应用 / UID', '${r.packageName} (${r.uid})'),
                _kv(context, '字节数 / 标志位', '${r.bytes}B / 0x${r.flags.toRadixString(16)}'),
                _kv(context, '时间', DateTime.fromMillisecondsSinceEpoch(r.tsMillis).toString()),
                const SizedBox(height: 12),
                if (_view == _DetailView.plaintext)
                  _buildPlaintext(context)
                else
                  _buildHex(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 「明文 · 已解密」/「原始 · 密文」徽章：与列表行同编码。
  Widget _buildKindBadge(ColorStrategy c) {
    final plain = _hasPlain;
    return Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: (plain ? Colors.green : c.textMuted).withValues(alpha: .14),
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Text(
        plain ? '明文' : '密文',
        style: TextStyle(
          color: plain ? Colors.green : c.textMuted,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  void _copyCurrent() {
    final isPlain = _view == _DetailView.plaintext;
    final text = isPlain
        ? (_hasPlain ? widget.record.plaintext : '')
        : widget.record.rawHex;
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(isPlain ? '已复制明文' : '已复制原始 Hex')),
    );
  }

  // ---------------- 明文视图 ----------------

  Widget _buildPlaintext(BuildContext context) {
    final c = context.colors;
    final p = AppGatePlaintext.parse(widget.record.plaintext);
    final pretty = p.prettyJsonBody();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, Icons.subdirectory_arrow_right, '请求 / 状态行'),
        const SizedBox(height: 6),
        _monoBlock(context, p.startLine, color: c.accent),
        if (p.headers.isNotEmpty) ...[
          const SizedBox(height: 14),
          _sectionTitle(context, Icons.list_alt, '头部（${p.headers.length}）'),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.scheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Column(
              children: [
                for (final h in p.headers)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          h.key,
                          style: TextStyle(
                            color: c.textMuted,
                            fontSize: 11,
                            fontFamily: 'monospace',
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SelectableText(
                            h.value,
                            style: TextStyle(
                              color: c.text,
                              fontSize: 11,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        _sectionTitle(
          context,
          Icons.article_outlined,
          pretty != null ? '正文（JSON 已格式化）' : '正文',
        ),
        const SizedBox(height: 6),
        if (p.body.isEmpty)
          Text('（无正文）', style: TextStyle(color: c.textMuted, fontSize: 12))
        else if (p.bodyLooksBinary) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Row(
              children: [
                Icon(Icons.image_not_supported_outlined,
                    size: 16, color: Colors.orange.shade700),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '正文疑似二进制内容（图片 / 压缩流等），按文本渲染仅为字节片段，请以内容形态为准。',
                    style: TextStyle(color: c.textMuted, fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          _monoBlock(context, p.body),
        ] else
          _monoBlock(context, pretty ?? p.body),
        if (p.bodyTruncated || p.exportTruncated) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.content_cut, size: 13, color: c.textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '内容过长，超出部分未捕获（明文记录上限 64KB 正文 / 32K 字符导出）。',
                  style: TextStyle(color: c.textMuted, fontSize: 11),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  // ---------------- Hex 视图（原行为） ----------------

  Widget _buildHex(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, Icons.data_object, '原始二进制（Hex）'),
        const SizedBox(height: 6),
        if (!_hasHex)
          Text(
            widget.record.hasPlaintext
                ? '明文记录不保存原始密文（Hex 仅原始记录可用）'
                : '未记录（当前已关闭 Hex 记录开关）',
            style: TextStyle(color: c.textMuted, fontSize: 12),
          )
        else
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.scheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: SelectableText(
              widget.record.rawHex,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 11,
                height: 1.5,
              ),
            ),
          ),
      ],
    );
  }

  Widget _sectionTitle(BuildContext context, IconData icon, String text) {
    final c = context.colors;
    return Row(
      children: [
        Icon(icon, size: 14, color: c.textMuted),
        const SizedBox(width: 6),
        Text(
          text,
          style: TextStyle(
            color: c.textMuted,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _monoBlock(BuildContext context, String text, {Color? color}) {
    final c = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: SelectableText(
        text,
        style: TextStyle(
          color: color ?? c.text,
          fontFamily: 'monospace',
          fontSize: 11,
          height: 1.5,
        ),
      ),
    );
  }

  Widget _kv(BuildContext context, String k, String v) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(k, style: TextStyle(color: c.textMuted, fontSize: 12)),
          ),
          Expanded(
            child: Text(
              v,
              style: TextStyle(color: c.text, fontSize: 12, fontFamily: 'monospace'),
            ),
          ),
        ],
      ),
    );
  }
}
