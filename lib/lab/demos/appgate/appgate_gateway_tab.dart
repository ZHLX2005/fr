import 'package:flutter/material.dart';

import '../../../core/theme/context/colors.dart';
import '../../../core/ui/global/notification/main.dart';
import '../../../design_tokens/radius.dart';
import 'appgate_models.dart';
import 'appgate_service.dart';

/// 网关 Tab：VPN 启停、实时状态、抓包统计与使用说明。
class AppGateGatewayTab extends StatefulWidget {
  final VpnStatus status;
  final Map<dynamic, dynamic> stats;
  final VoidCallback onRefreshStats;

  const AppGateGatewayTab({
    super.key,
    required this.status,
    required this.stats,
    required this.onRefreshStats,
  });

  @override
  State<AppGateGatewayTab> createState() => _AppGateGatewayTabState();
}

class _AppGateGatewayTabState extends State<AppGateGatewayTab> {
  final _svc = AppGateService.instance;
  bool _busy = false;
  bool _mitmEnabled = false;
  List<String> _mitmHosts = const [];
  bool _mitmLoading = true;

  @override
  void initState() {
    super.initState();
    _loadMitm();
  }

  Future<void> _loadMitm() async {
    final status = await _svc.mitmStatus();
    if (!mounted) return;
    setState(() {
      _mitmEnabled = status['enabled'] == true;
      _mitmHosts = (status['hosts'] as List?)?.whereType<String>().toList() ?? const [];
      _mitmLoading = false;
    });
  }

  Future<void> _toggleMitm(bool value) async {
    setState(() => _mitmEnabled = value);
    try {
      await _svc.setMitmEnabled(value);
      if (mounted) {
        AppNotification.show(
          context,
          value ? '已开启 HTTPS 解密（重启网关后生效）' : '已关闭 HTTPS 解密（重启网关后生效）',
          type: AppNotificationType.info,
        );
      }
    } catch (e) {
      setState(() => _mitmEnabled = !value);
      if (mounted) {
        AppNotification.show(context, '设置失败: $e', type: AppNotificationType.error);
      }
    }
  }

  Future<void> _editHosts() async {
    final controller = TextEditingController(text: _mitmHosts.join(', '));
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('解密目标域名'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: 'example.com, *.example.com',
            helperText: '逗号分隔；不匹配的域名始终透传',
          ),
          maxLines: 3,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('保存')),
        ],
      ),
    );
    if (saved != true) return;
    final hosts = controller.text
        .split(RegExp(r'[,;\s]+'))
        .where((e) => e.trim().isNotEmpty)
        .map((e) => e.trim())
        .toList();
    final normalized = await _svc.setMitmHosts(hosts);
    setState(() => _mitmHosts = normalized);
  }

  Future<void> _exportCa() async {
    try {
      final result = await _svc.exportCertificate();
      if (!mounted) return;
      final fingerprint = result['fingerprint'] ?? '';
      AppNotification.show(
        context,
        fingerprint.isEmpty ? '已导出 CA 证书' : '已导出 CA，指纹 $fingerprint',
        type: AppNotificationType.info,
      );
    } catch (e) {
      if (mounted) {
        AppNotification.show(context, '导出失败: $e', type: AppNotificationType.error);
      }
    }
  }

  /// 活动中（含启动中/停止中）：这些状态下主按钮都是「停止」——
  /// STARTING 时按钮若仍显示「启动网关」，重复点击无反馈，用户
  /// 既看不到已启动、也找不到停止入口（反馈第 4 轮）。
  bool get _active =>
      widget.status == VpnStatus.running || widget.status == VpnStatus.starting;

  Future<void> _toggle() async {
    if (!_svc.isSupported) {
      AppNotification.show(context, 'APPGate 仅支持 Android', type: AppNotificationType.warning);
      return;
    }
    setState(() => _busy = true);
    try {
      if (_active) {
        await _svc.stop();
      } else {
        final started = await _svc.start();
        if (!started) {
          // 需要用户授权 VPN
          final granted = await _svc.prepare();
          if (granted) {
            // prepare 返回 true = 已有权限，直接启动
            await _svc.start();
          } else {
            // 授权弹窗已由原生发起，等待 onActivityResult 回调启动
            if (mounted) {
              AppNotification.show(context, '请在系统弹窗中允许建立 VPN 连接', type: AppNotificationType.info);
            }
          }
        }
      }
      widget.onRefreshStats();
    } catch (e) {
      if (mounted) {
        AppNotification.show(context, '操作失败: $e', type: AppNotificationType.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
      children: [
        _buildHero(context, c),
        const SizedBox(height: 20),
        _buildStats(context, c),
        const SizedBox(height: 20),
        _buildMitm(context, c),
        const SizedBox(height: 20),
        _buildGuide(context, c),
      ],
    );
  }

  Widget _buildHero(BuildContext context, dynamic c) {
    final statusLabel = switch (widget.status) {
      VpnStatus.running => '运行中',
      VpnStatus.starting => '启动中…',
      VpnStatus.stopping => '停止中…',
      VpnStatus.error => '异常',
      VpnStatus.idle => '未启动',
    };
    final statusColor = switch (widget.status) {
      VpnStatus.running => c.accent,
      VpnStatus.error => c.danger,
      VpnStatus.idle => c.textMuted,
      _ => Colors.orange,
    };

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            c.scheme.primaryContainer,
            c.scheme.surface,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppRadius.xxl),
      ),
      child: Column(
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: .14),
              shape: BoxShape.circle,
            ),
            child: Icon(
              _active ? Icons.shield : Icons.shield_outlined,
              size: 40,
              color: statusColor,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'APPGate',
            style: TextStyle(
              color: c.text,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: .5,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                statusLabel,
                style: TextStyle(color: statusColor, fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton.icon(
              onPressed: _busy ? null : _toggle,
              icon: _busy
                  ? const SizedBox(
                      width: 18, height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(_active ? Icons.power_settings_new : Icons.play_arrow),
              label: Text(_active ? '停止网关' : '启动网关'),
              style: FilledButton.styleFrom(
                backgroundColor: _active ? c.danger : c.accent,
                foregroundColor: _active ? c.scheme.onError : c.scheme.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStats(BuildContext context, dynamic c) {
    final captured = (widget.stats['packetsCaptured'] as num?)?.toInt() ?? 0;
    final blocked = (widget.stats['packetsBlocked'] as num?)?.toInt() ?? 0;
    final bytes = (widget.stats['bytesTotal'] as num?)?.toInt() ?? 0;
    return _card(context, c, title: '实时统计', children: [
      _statTile(context, c, '已捕获', '$captured 个包', Icons.data_object),
      _statTile(context, c, '已拦截', '$blocked 个包', Icons.block),
      _statTile(context, c, '总流量', _formatBytes(bytes), Icons.data_usage),
    ]);
  }

  Widget _buildMitm(BuildContext context, dynamic c) {
    if (_mitmLoading || !_svc.isSupported) return const SizedBox.shrink();
    return _card(context, c, title: 'HTTPS 明文解密', children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            const Icon(Icons.enhanced_encryption_outlined, size: 20, color: Colors.teal),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _mitmEnabled ? '已开启（仅拦截目标域名）' : '关闭（原始抓包）',
                style: TextStyle(color: c.text, fontSize: 13),
              ),
            ),
            Switch(value: _mitmEnabled, onChanged: _toggleMitm),
          ],
        ),
      ),
      InkWell(
        onTap: _editHosts,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _mitmHosts.isEmpty ? '目标域名：未设置' : '目标域名：${_mitmHosts.take(3).join('，')}${_mitmHosts.length > 3 ? ' 等 ${_mitmHosts.length} 个' : ''}',
                  style: TextStyle(color: c.textMuted, fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(onPressed: _editHosts, child: const Text('编辑')),
            ],
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '需将 Root CA 安装到用户证书；Android 7+ 默认仅本 App 与信任用户证书的应用可见，SSL Pinning 无法解密。',
                style: TextStyle(color: c.textMuted, fontSize: 11, height: 1.45),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: _exportCa,
              icon: const Icon(Icons.download_outlined, size: 16),
              label: const Text('导出 CA'),
            ),
          ],
        ),
      ),
    ]);
  }

  Widget _buildGuide(BuildContext context, dynamic c) {
    return _card(context, c, title: '使用说明', children: [
      _guideRow(context, c, '1', '启动网关',
          '点击上方按钮，首次使用需在系统弹窗中授权建立 VPN 连接。'),
      _guideRow(context, c, '2', '抓包',
          '切到「抓包」页，实时查看各应用连接；点条目查看协议摘要与原始二进制 Hex。'),
      _guideRow(context, c, '3', '分应用联网控制',
          '切到「应用」页，为每个应用设置 WiFi / 移动数据开关；单击切换允许/拦截，长按恢复默认。'),
      _guideRow(context, c, '说明', '隐私与范围',
          '流量仅在本地处理，不上传任何服务器。基于 Android VpnService，无需 root。'),
    ]);
  }

  Widget _card(
    BuildContext context,
    dynamic c, {
    required String title,
    required List<Widget> children,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            title,
            style: TextStyle(
              color: c.textMuted,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: c.scheme.surface,
            borderRadius: BorderRadius.circular(AppRadius.xl),
          ),
          child: Column(children: children),
        ),
      ],
    );
  }

  Widget _statTile(BuildContext context, dynamic c, String label, String value, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(icon, size: 20, color: c.accent),
          const SizedBox(width: 12),
          Text(label, style: TextStyle(color: c.text, fontSize: 13)),
          const Spacer(),
          Text(
            value,
            style: TextStyle(
              color: c.text,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }

  Widget _guideRow(BuildContext context, dynamic c, String tag, String title, String desc) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: c.accent.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
            child: Center(
              child: Text(
                tag,
                style: TextStyle(
                  color: c.accent,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(desc, style: TextStyle(color: c.textMuted, fontSize: 12, height: 1.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
