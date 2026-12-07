import 'package:flutter/material.dart';

import '../../../core/theme/context/colors.dart';
import '../../../design_tokens/radius.dart';
import 'appgate_models.dart';
import 'appgate_service.dart';

/// 「解密目标应用」选择页（反馈第 2 轮新增）。
///
/// 很多 App 的域名无法预知（动态下发、SDK 域名池），无法通过域名白名单
/// 声明解密范围——这里改为按**应用**选择：勾选即解密该应用的全部 HTTPS
/// 连接，无需填写任何域名。选择即时生效（新连接即可解密，无需重启网关）。
///
/// 注意事项随页展示：证书固定（SSL Pinning）的应用解密必然失败，
/// 原生侧会把该「应用 + 主机」自动回退为透传，避免应用断网。
class AppGateMitmAppsPage extends StatefulWidget {
  const AppGateMitmAppsPage({
    super.key,
    required this.selected,
  });

  /// 当前已选包名集合（进入页面时的快照）。
  final Set<String> selected;

  @override
  State<AppGateMitmAppsPage> createState() => _AppGateMitmAppsPageState();
}

class _AppGateMitmAppsPageState extends State<AppGateMitmAppsPage> {
  final _svc = AppGateService.instance;
  List<AppGateApp> _apps = [];
  late Set<String> _selected = {...widget.selected};
  bool _loading = true;
  bool _includeSystem = false;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final apps = await _svc.listApps(includeSystem: _includeSystem);
    if (!mounted) return;
    setState(() {
      _apps = apps;
      _loading = false;
    });
  }

  Future<void> _toggle(AppGateApp app) async {
    final next = {..._selected};
    if (!next.remove(app.packageName)) next.add(app.packageName);
    setState(() => _selected = next);
    // 即时持久化：新连接立即按新集合判定，无需重启网关。
    await _svc.setMitmPackages(next.toList());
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
    final selectedCount = _selected.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          selectedCount == 0 ? '解密目标应用' : '解密目标应用 · 已选 $selectedCount',
          style: const TextStyle(fontSize: 16),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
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
                  onSelected: (v) {
                    setState(() => _includeSystem = v); // 立即高亮，不等列表重载
                    _load();
                  },
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 14, color: c.textMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '勾选后该应用的全部 HTTPS 连接都会被解密，无需预知域名；'
                    '证书固定（SSL Pinning）的应用解密失败会自动回退透传，不影响其联网。',
                    style: TextStyle(color: c.textMuted, fontSize: 11, height: 1.45),
                  ),
                ),
              ],
            ),
          ),
          if (_selected.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  avatar: Icon(Icons.clear_all, size: 16, color: c.danger),
                  label: Text(
                    '清空选择',
                    style: TextStyle(color: c.danger, fontSize: 12),
                  ),
                  onPressed: () async {
                    setState(() => _selected = {});
                    await _svc.setMitmPackages(const []);
                  },
                ),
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
    if (_visible.isEmpty) {
      return Center(
        child: Text(
          _filter.isEmpty ? '没有可显示的应用' : '没有匹配「$_filter」的应用',
          style: TextStyle(color: c.textMuted, fontSize: 13),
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
      itemBuilder: (_, i) {
        final app = _visible[i];
        final checked = _selected.contains(app.packageName);
        return InkWell(
          onTap: () => _toggle(app),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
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
                Expanded(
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
                Checkbox(value: checked, onChanged: (_) => _toggle(app)),
              ],
            ),
          ),
        );
      },
    );
  }
}
