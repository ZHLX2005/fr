import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/context/colors.dart';
import '../../../design_tokens/radius.dart';
import 'appgate_models.dart';
import 'appgate_palette.dart';
import 'appgate_plaintext.dart';

/// 抓包详情：明文记录看「明文」视图，原始记录看「Hex」视图。
///
/// 反馈第 3 轮：解密记录新增「明文」入口（请求行 + 头部 + 正文分区展示），
/// 与原始记录的 Hex 视图形态明确区分。两类记录互斥——明文记录不保存原始密文
/// （Kotlin `emitDecrypted` 的 `rawHex` 恒空），因此不做视图切换控件，避免
/// 出现永远不可达的分段分支；复制按钮跟随当前形态。
///
/// 从 capture_tab 提取为公共组件，供「抓包 Tab」与「应用入口 → 该应用抓包」
/// 两处复用，保持展示逻辑单一来源。
class AppGateCaptureDetailSheet extends StatelessWidget {
  final CaptureRecord record;
  const AppGateCaptureDetailSheet({super.key, required this.record});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final r = record;
    final plain = r.hasPlaintext;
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
                  plain ? Icons.lock_open : Icons.data_object,
                  color: plain ? appGatePlainColor(context) : c.accent,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${r.protocol} · ${r.appName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.copy, size: 20),
                  tooltip: plain ? '复制明文' : '复制 Hex',
                  onPressed: plain || r.rawHex.isNotEmpty
                      ? () => _copy(context)
                      : null,
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          // 形态标签：与列表行的明文 / 密文编码同源，一眼确认当前看的是哪种数据
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                Icon(
                  plain ? Icons.lock_open : Icons.data_object,
                  size: 13,
                  color: plain ? appGatePlainColor(context) : c.textMuted,
                ),
                const SizedBox(width: 6),
                Text(
                  plain ? '明文 · 已解密（不含原始密文）' : '原始报文 · Hex（未解密）',
                  style: TextStyle(
                    color: plain ? appGatePlainColor(context) : c.textMuted,
                    fontSize: 11,
                    fontWeight: plain ? FontWeight.w700 : FontWeight.w400,
                  ),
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
                _kv(
                  context,
                  '字节数 / 标志位',
                  '${r.bytes}B / 0x${r.flags.toRadixString(16)}',
                ),
                _kv(
                  context,
                  '时间',
                  DateTime.fromMillisecondsSinceEpoch(r.tsMillis).toString(),
                ),
                const SizedBox(height: 12),
                if (plain) _buildPlaintext(context) else _buildHex(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _copy(BuildContext context) {
    final plain = record.hasPlaintext;
    final text = plain ? record.plaintext : record.rawHex;
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(plain ? '已复制明文' : '已复制原始 Hex')));
  }

  // ---------------- 明文视图 ----------------

  Widget _buildPlaintext(BuildContext context) {
    final c = context.colors;
    final p = AppGatePlaintext.parse(record.plaintext);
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
                const Icon(
                  Icons.image_not_supported_outlined,
                  size: 16,
                  color: Colors.orange,
                ),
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

  // ---------------- Hex 视图（原始记录，原行为） ----------------

  Widget _buildHex(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, Icons.data_object, '原始二进制（Hex）'),
        const SizedBox(height: 6),
        if (record.rawHex.isEmpty)
          Text(
            record.protocol == 'TLS'
                ? 'TLS 失败说明记录不保存原始报文（该连接已回退透传）'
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
              record.rawHex,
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
              style: TextStyle(
                color: c.text,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
