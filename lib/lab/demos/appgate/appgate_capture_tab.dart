import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/context/colors.dart';
import '../../../design_tokens/radius.dart';
import 'appgate_capture_detail.dart';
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
      // MITM 握手失败记录：与解密卡片同色系，一眼区分「回退说明」与普通流量
      'TLS' => Colors.deepPurple,
      'HTTPS' => Colors.indigo,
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
      builder: (_) => AppGateCaptureDetailSheet(record: r),
    );
  }
}
