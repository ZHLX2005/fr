import 'package:flutter/material.dart';

import '../../../core/theme/context/colors.dart';
import '../../../design_tokens/radius.dart';
import 'appgate_capture_detail.dart';
import 'appgate_models.dart';
import 'appgate_service.dart';

/// 「应用入口 → 查看该应用的抓包」页面（反馈第 2 轮新增）。
///
/// 从 [AppGateAppsTab] 的应用行点击「抓包」进入，按 uid / packageName
/// 从原生 [AppGateService.capturesForUid] 拉取该应用的抓包历史，
/// 点击任意记录复用公共详情 sheet 查看原始 Hex 与协议解析。
class AppGateAppCapturesPage extends StatefulWidget {
  final AppGateApp app;
  const AppGateAppCapturesPage({super.key, required this.app});

  @override
  State<AppGateAppCapturesPage> createState() => _AppGateAppCapturesPageState();
}

class _AppGateAppCapturesPageState extends State<AppGateAppCapturesPage> {
  final _svc = AppGateService.instance;
  List<CaptureRecord> _records = [];
  bool _loading = true;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final records = await _svc.capturesForUid(
      uid: widget.app.uid,
      packageName: widget.app.packageName,
      limit: 500,
    );
    if (!mounted) return;
    setState(() {
      _records = records.reversed.toList(); // 最新在上
      _loading = false;
    });
  }

  List<CaptureRecord> get _visible {
    if (_filter.trim().isEmpty) return _records;
    final q = _filter.toLowerCase();
    return _records.where((r) {
      return r.summary.toLowerCase().contains(q) ||
          r.protocol.toLowerCase().contains(q) ||
          r.dstIp.contains(q) ||
          r.dstPort.toString() == q;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final app = widget.app;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(app.appName, style: const TextStyle(fontSize: 16)),
            Text(
              '${app.packageName} · UID ${app.uid}',
              style: TextStyle(color: c.textMuted, fontSize: 11),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              onChanged: (v) => setState(() => _filter = v),
              decoration: InputDecoration(
                hintText: '过滤：协议 / 域名 / IP / 端口',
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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                Icon(Icons.data_object, size: 14, color: c.textMuted),
                const SizedBox(width: 6),
                Text(
                  '共 ${_records.length} 条抓包',
                  style: TextStyle(color: c.textMuted, fontSize: 12),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: c.scheme.outlineVariant),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    final c = context.colors;
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_records.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.data_object, size: 56, color: c.textMuted),
              const SizedBox(height: 12),
              Text('该应用暂无抓包', style: TextStyle(color: c.text, fontSize: 15)),
              const SizedBox(height: 6),
              Text(
                '启动 VPN 网关后，此应用产生的网络连接会归属到这里。\n'
                '若列表为空，请确认已启动网关且应用正在联网。',
                textAlign: TextAlign.center,
                style: TextStyle(color: c.textMuted, fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      itemCount: _visible.length,
      separatorBuilder: (_, _) => Divider(
        height: 1,
        indent: 16,
        color: c.scheme.outlineVariant.withValues(alpha: .5),
      ),
      itemBuilder: (_, i) => _buildRow(context, _visible[i]),
    );
  }

  Widget _buildRow(BuildContext context, CaptureRecord r) {
    final c = context.colors;
    final protoColor = switch (r.protocol) {
      'TCP' => c.accent,
      'UDP' => Colors.teal,
      'ICMP' => Colors.orange,
      'TLS' => Colors.deepPurple,
      'HTTPS' => Colors.indigo,
      _ => c.textMuted,
    };
    return InkWell(
      onTap: () => showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (_) => AppGateCaptureDetailSheet(record: r),
      ),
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
                          r.summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.text, fontSize: 13),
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
                    '${r.endpoint} · ${r.bytes}B',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.textMuted.withValues(alpha: .8),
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
}
