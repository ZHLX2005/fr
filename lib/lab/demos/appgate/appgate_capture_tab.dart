import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/context/colors.dart';
import '../../../design_tokens/radius.dart';
import 'appgate_models.dart';

/// 抓包 Tab：实时连接流 + 原始 hex / 解析摘要双视图。
class AppGateCaptureTab extends StatefulWidget {
  final Stream<CaptureRecord> captureStream;
  final bool recordRaw;
  final ValueChanged<bool> onRecordRawChanged;

  const AppGateCaptureTab({
    super.key,
    required this.captureStream,
    required this.recordRaw,
    required this.onRecordRawChanged,
  });

  @override
  State<AppGateCaptureTab> createState() => _AppGateCaptureTabState();
}

class _AppGateCaptureTabState extends State<AppGateCaptureTab> {
  final List<CaptureRecord> _records = [];
  StreamSubscription<CaptureRecord>? _sub;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _sub = widget.captureStream.listen((e) {
      if (!mounted) return;
      setState(() {
        _records.insert(0, e);
        if (_records.length > 500) _records.removeLast();
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  List<CaptureRecord> get _visible {
    if (_filter.trim().isEmpty) return _records;
    final q = _filter.toLowerCase();
    return _records.where((r) {
      return r.appName.toLowerCase().contains(q) ||
          r.summary.toLowerCase().contains(q) ||
          r.dstIp.contains(q) ||
          r.protocol.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      children: [
        _buildToolbar(context),
        Divider(height: 1, color: c.scheme.outlineVariant),
        Expanded(
          child: _records.isEmpty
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
                hintText: '过滤：应用 / 域名 / IP / 协议',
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
            tooltip: '记录原始 Hex：${widget.recordRaw ? '开' : '关'}',
            icon: Icon(
              widget.recordRaw ? Icons.memory : Icons.memory_outlined,
              color: widget.recordRaw ? c.accent : c.textMuted,
            ),
            onPressed: () => widget.onRecordRawChanged(!widget.recordRaw),
          ),
          IconButton(
            tooltip: '清空',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () => setState(() => _records.clear()),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.data_object, size: 56, color: c.textMuted),
            const SizedBox(height: 12),
            Text('暂无流量', style: TextStyle(color: c.textMuted, fontSize: 15)),
            const SizedBox(height: 6),
            Text(
              '在「网关」页启动 VPN 后，应用产生的网络连接会实时显示在这里。',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.textMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(BuildContext context, CaptureRecord r) {
    final c = context.colors;
    final protoColor = switch (r.protocol) {
      'TCP' => c.accent,
      'UDP' => Colors.teal,
      'ICMP' => Colors.orange,
      _ => c.textMuted,
    };
    return InkWell(
      onTap: () => _openDetail(r),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 44,
              padding: const EdgeInsets.symmetric(vertical: 3),
              decoration: BoxDecoration(
                color: protoColor.withValues(alpha: .14),
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
              child: Text(
                r.protocol,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: protoColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (r.blocked)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Icon(Icons.block, size: 14, color: c.danger),
                        ),
                      Expanded(
                        child: Text(
                          r.appName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.text,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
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
                    r.summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.textMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${r.endpoint} · ${r.bytes}B',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.textMuted.withValues(alpha: .75),
                      fontSize: 10,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 18),
          ],
        ),
      ),
    );
  }

  void _openDetail(CaptureRecord r) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CaptureDetailSheet(record: r),
    );
  }
}

/// 抓包详情：原始二进制 Hex + 解析字段。
class _CaptureDetailSheet extends StatelessWidget {
  final CaptureRecord record;
  const _CaptureDetailSheet({required this.record});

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
