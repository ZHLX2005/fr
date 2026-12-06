import 'package:flutter/material.dart';

import '../../../core/theme/context/colors.dart';
import '../../../design_tokens/radius.dart';
import 'appgate_app_captures.dart';
import 'appgate_models.dart';
import 'appgate_service.dart';

/// 应用联网控制 Tab：按应用设置 WiFi / 移动数据联网开关。
class AppGateAppsTab extends StatefulWidget {
  const AppGateAppsTab({super.key});

  @override
  State<AppGateAppsTab> createState() => _AppGateAppsTabState();
}

class _AppGateAppsTabState extends State<AppGateAppsTab> {
  final _svc = AppGateService.instance;
  List<AppGateApp> _apps = [];
  final Map<int, Map<GateNetwork, bool?>> _rules = {};
  bool _loading = true;
  bool _includeSystem = false;
  String _filter = '';
  bool _blockByDefault = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final apps = await _svc.listApps(includeSystem: _includeSystem);
    final blockDefault = await _svc.getBlockByDefault();
    // 并发读取每个应用的两条规则
    await Future.wait(apps.map((a) async {
      final wifi = await _svc.getRule(a.uid, GateNetwork.wifi);
      final mobile = await _svc.getRule(a.uid, GateNetwork.mobile);
      _rules[a.uid] = {GateNetwork.wifi: wifi, GateNetwork.mobile: mobile};
    }));
    if (!mounted) return;
    setState(() {
      _apps = apps;
      _blockByDefault = blockDefault;
      _loading = false;
    });
  }

  Future<void> _setRule(AppGateApp app, GateNetwork net, bool allow) async {
    setState(() {
      _rules.putIfAbsent(app.uid, () => {})[net] = allow;
    });
    await _svc.setRule(app.uid, net, allow);
  }

  Future<void> _resetApp(AppGateApp app) async {
    await _svc.clearRules(app.uid);
    setState(() {
      _rules[app.uid] = {GateNetwork.wifi: null, GateNetwork.mobile: null};
    });
  }

  List<AppGateApp> get _visible {
    if (_filter.trim().isEmpty) return _apps;
    final q = _filter.toLowerCase();
    return _apps.where((a) {
      return a.appName.toLowerCase().contains(q) ||
          a.packageName.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (_loading) return const Center(child: CircularProgressIndicator());
    return Column(
      children: [
        _buildToolbar(context),
        _buildDefaultModeBanner(context, c),
        Divider(height: 1, color: c.scheme.outlineVariant),
        Expanded(
          child: ListView.separated(
            itemCount: _visible.length,
            separatorBuilder: (_, _) => Divider(
              height: 1,
              indent: 72,
              color: c.scheme.outlineVariant.withValues(alpha: .5),
            ),
            itemBuilder: (_, i) => _buildAppRow(context, _visible[i]),
          ),
        ),
      ],
    );
  }

  Widget _buildToolbar(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              onChanged: (v) => setState(() => _filter = v),
              decoration: InputDecoration(
                hintText: '搜索应用',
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
          FilterChip(
            label: const Text('含系统'),
            selected: _includeSystem,
            onSelected: (v) => setState(() {
              _includeSystem = v;
              _load();
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildDefaultModeBanner(BuildContext context, dynamic c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: c.scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Row(
          children: [
            Icon(
              _blockByDefault ? Icons.shield_outlined : Icons.gpp_good_outlined,
              size: 18,
              color: _blockByDefault ? c.danger : c.accent,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _blockByDefault
                    ? '默认拦截：未设置的应用禁止联网'
                    : '默认放行：仅拦截明确关闭的应用',
                style: TextStyle(color: c.text, fontSize: 12),
              ),
            ),
            Switch(
              value: _blockByDefault,
              onChanged: (v) async {
                await _svc.setBlockByDefault(v);
                setState(() => _blockByDefault = v);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppRow(BuildContext context, AppGateApp app) {
    final c = context.colors;
    final rule = _rules[app.uid] ?? {};
    final wifi = rule[GateNetwork.wifi];
    final mobile = rule[GateNetwork.mobile];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          // 点击头像/名称 → 查看该应用的抓包（反馈第 2 轮）
          InkWell(
            onTap: () => _openAppCaptures(context, app),
            borderRadius: BorderRadius.circular(18),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: c.scheme.surfaceContainerHigh,
                  child: Icon(
                    app.system ? Icons.android : Icons.apps,
                    size: 18,
                    color: app.system ? c.textMuted : c.accent,
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 130,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        app.appName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        app.packageName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.textMuted, fontSize: 10),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 14, color: c.textMuted),
              ],
            ),
          ),
          const Spacer(),
          _networkToggle(
            context, app, GateNetwork.wifi, wifi, Icons.wifi,
          ),
          const SizedBox(width: 4),
          _networkToggle(
            context, app, GateNetwork.mobile, mobile, Icons.signal_cellular_4_bar,
          ),
          PopupMenuButton<String>(
            onSelected: (_) => _resetApp(app),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'reset', child: Text('恢复默认')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _networkToggle(
    BuildContext context,
    AppGateApp app,
    GateNetwork net,
    bool? value,
    IconData icon,
  ) {
    final c = context.colors;
    // 三态：null=默认（跟随全局），true=允许，false=拦截
    final effective = value ?? !_blockByDefault;
    final color = value == null
        ? c.textMuted
        : (value ? c.accent : c.danger);
    return Tooltip(
      message: '${net.label}：${value == null ? '默认' : (value ? '允许' : '拦截')}',
      child: InkWell(
        onTap: () {
          final next = !effective;
          _setRule(app, net, next);
        },
        onLongPress: () => _resetApp(app),
        child: Container(
          width: 40,
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: value == null ? .08 : .16),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: Border.all(
              color: color.withValues(alpha: value == null ? .3 : .6),
            ),
          ),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }

  /// 从应用入口进入「该应用的抓包」页面。
  void _openAppCaptures(BuildContext context, AppGateApp app) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AppGateAppCapturesPage(app: app),
      ),
    );
  }
}
