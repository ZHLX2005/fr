import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/context/colors.dart';
import '../../../design_tokens/radius.dart';
import 'appgate_models.dart';

/// 抓包详情：原始二进制 Hex + 解析字段。
///
/// 从 capture_tab 提取为公共组件，供「抓包 Tab」与「应用入口 → 该应用抓包」
/// 两处复用，保持展示逻辑单一来源。
class AppGateCaptureDetailSheet extends StatelessWidget {
  final CaptureRecord record;
  const AppGateCaptureDetailSheet({super.key, required this.record});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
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
                Icon(Icons.data_object, color: c.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${record.protocol} · ${record.appName}',
                    style: TextStyle(
                      color: c.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.copy),
                  tooltip: '复制 Hex',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: record.rawHex));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制原始 Hex')),
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                _kv(context, '解析摘要', record.summary),
                _kv(context, '源', record.endpoint.split('→').first.trim()),
                _kv(context, '目的', record.endpoint.split('→').last.trim()),
                _kv(context, '应用 / UID', '${record.packageName} (${record.uid})'),
                _kv(context, '字节数 / 标志位', '${record.bytes}B / 0x${record.flags.toRadixString(16)}'),
                _kv(context, '时间', DateTime.fromMillisecondsSinceEpoch(record.tsMillis).toString()),
                const SizedBox(height: 12),
                Text(
                  '原始二进制（Hex）',
                  style: TextStyle(
                    color: c.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                if (record.rawHex.isEmpty)
                  Text('未记录（当前已关闭 Hex 记录开关）',
                      style: TextStyle(color: c.textMuted, fontSize: 12))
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
            ),
          ),
        ],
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
