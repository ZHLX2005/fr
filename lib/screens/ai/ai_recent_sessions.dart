import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/ai_chat/pi/pi_chat_page.dart';
import '../../core/ai_chat/pi/pi_chat_settings.dart';
import '../../core/ai_chat/pi/pi_chat_settings_page.dart';
import '../../core/ai_chat/pi/pi_session_list_page.dart';
import '../../core/ai_chat/pi/pi_session_source.dart';
import '../../design_tokens/radius.dart';
import '../../design_tokens/spacing.dart';

enum _Phase { loading, ready, failed }

/// 侧边栏「最近」区块 —— pi 真实会话（远端 + 本地合并，最多 [maxRows] 条）。
///
/// 数据口径与 pi 会话列表页同源（[loadPiSessions]），这里只负责加载态 /
/// 未配置 / 失败 / 空态的呈现，以及点行 → 进会话、点「···」→ 刷新 / 全部会话。
class AiRecentSessions extends StatefulWidget {
  const AiRecentSessions({
    super.key,
    required this.refresh,
    this.query = '',
    this.maxRows = 8,
  });

  /// 外壳在任意整页 push 返回后 bump 一次，触发重拉（新会话 / 改配置都能反映）。
  final ValueListenable<int> refresh;

  /// 侧边栏顶部搜索框的关键词（空 = 不过滤）。
  final String query;

  /// 侧边栏最多展示几条（超出走「全部会话」）。
  final int maxRows;

  @override
  State<AiRecentSessions> createState() => _AiRecentSessionsState();
}

class _AiRecentSessionsState extends State<AiRecentSessions> {
  /// 读配置的超时：平台通道异常时 await 可能永不返回，界面会永远停在骨架屏。
  static const Duration _hydrateTimeout = Duration(seconds: 8);

  _Phase _phase = _Phase.loading;
  Object? _error;
  PiChatSettings? _settings;
  List<PiSessionRow> _rows = const [];

  /// 加载序号：连续触发（refresh bump + 手动刷新）时只认最后一次结果。
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    widget.refresh.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.refresh.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    if (mounted) {
      setState(() {
        _phase = _Phase.loading;
        _error = null;
      });
    }
    try {
      final settings =
          await PiChatSettingsPage.loadDefault().timeout(_hydrateTimeout);
      // 未配置 pi 时只读本地：拿空 baseUrl/token 打远端只会白等一次超时。
      final rows = await loadPiSessions(
        settings,
        includeRemote: settings.isConfigured,
      );
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _settings = settings;
        _rows = rows;
        _phase = _Phase.ready;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = e;
        _phase = _Phase.failed;
      });
    }
  }

  Future<void> _open(PiSessionRow row) async {
    final settings = _settings;
    if (settings == null) return;
    await settings.setLastSessionId(row.id);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PiChatPage(settings: settings, initialSessionId: row.id),
    ));
    if (mounted) await _load();
  }

  Future<void> _openAll() async {
    final settings = _settings;
    if (settings == null) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PiSessionListPage(settings: settings),
    ));
    if (mounted) await _load();
  }

  Future<void> _openPiSettings() async {
    final settings = _settings;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PiChatSettingsPage(settings: settings),
    ));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 高度紧张（小屏 / 测试面 600px）时省掉区块标题，只留会话行，
    // 避免标题行把 Expanded 挤成负空间导致 RenderFlex 溢出。
    return LayoutBuilder(
      builder: (context, constraints) {
        final showHeader = constraints.maxHeight >= 96;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showHeader) _buildHeader(theme),
            Expanded(child: _buildBody(theme)),
          ],
        );
      },
    );
  }

  Widget _buildHeader(ThemeData theme) {
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.xs,
        AppSpacing.xxs,
      ),
      child: Row(
        children: [
          Text('最近', style: theme.textTheme.bodySmall?.copyWith(color: muted)),
          const Spacer(),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz, size: 20),
            tooltip: '更多',
            padding: EdgeInsets.zero,
            onSelected: (value) {
              if (value == 'refresh') _load();
              if (value == 'all') _openAll();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'refresh', child: Text('刷新')),
              PopupMenuItem(value: 'all', child: Text('全部会话')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    switch (_phase) {
      case _Phase.loading:
        return _buildSkeleton(theme);
      case _Phase.failed:
        return _buildHint(
          theme,
          text: '无法加载最近对话',
          detail: '$_error',
          actionLabel: '重试',
          onAction: _load,
        );
      case _Phase.ready:
        return _buildReady(theme);
    }
  }

  Widget _buildReady(ThemeData theme) {
    final settings = _settings;
    final q = widget.query.trim();
    final rows = q.isEmpty
        ? _rows
        : _rows.where((r) => r.matches(q)).toList(growable: false);

    if (settings != null && !settings.isConfigured && _rows.isEmpty) {
      return _buildHint(
        theme,
        text: '配置 pi 后可在这里看到最近对话',
        actionLabel: '去设置',
        onAction: _openPiSettings,
      );
    }
    if (rows.isEmpty) {
      return _buildHint(
        theme,
        text: q.isEmpty ? '还没有对话' : '没有匹配「$q」的会话',
      );
    }
    final shown = rows.length > widget.maxRows
        ? rows.sublist(0, widget.maxRows)
        : rows;
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      itemCount: shown.length,
      itemBuilder: (context, i) => _RecentRow(row: shown[i], onTap: _open),
    );
  }

  /// 骨架屏：与真实行同构（圆形图标位 + 一条标题条），避免加载完跳版。
  Widget _buildSkeleton(ThemeData theme) {
    final fill = theme.colorScheme.onSurface.withValues(alpha: 0.06);
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      itemCount: 4,
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Container(
                height: 12,
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHint(
    ThemeData theme, {
    required String text,
    String? detail,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            if (detail != null) ...[
              const SizedBox(height: AppSpacing.xxs),
              Text(
                detail,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: AppSpacing.xs),
              TextButton(onPressed: onAction, child: Text(actionLabel)),
            ],
          ],
        ),
      ),
    );
  }
}

/// 「最近」单行：圆形会话图标 + 标题（单行省略）+ 生成中小圆点。
class _RecentRow extends StatelessWidget {
  const _RecentRow({required this.row, required this.onTap});

  final PiSessionRow row;
  final ValueChanged<PiSessionRow> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: () => onTap(row),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.chat_bubble_outline,
                  size: 18,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  row.shortTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              if (row.running) ...[
                const SizedBox(width: AppSpacing.xs),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
