import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/sqlite/sqlite.dart';
import '../../core/theme/context/colors.dart';
import '../../design_tokens/radius.dart';
import '../../design_tokens/spacing.dart';

/// 存储分析的「数据库」页签：只读浏览 SQLite 的表结构与行数据。
///
/// - 表列表（含行数）→ 选中表 → 字段表头 + 分页行数据；
/// - 每页行数 10/20/50，首/上/下/末页；
/// - 点行打开字段明细（完整值，可选中复制）；
/// - 不暴露原始 SQL：全部走 [SqliteDatabaseBrowser]，SQL 收在 storage 层。
class StorageDbTab extends ConsumerStatefulWidget {
  const StorageDbTab({super.key});

  @override
  ConsumerState<StorageDbTab> createState() => _StorageDbTabState();
}

class _StorageDbTabState extends ConsumerState<StorageDbTab> {
  static const List<int> _pageSizes = <int>[10, 20, 50];

  SqliteDatabaseBrowser? _browser;
  List<SqliteTableInfo> _tables = const <SqliteTableInfo>[];
  String? _selectedTable;
  SqliteRowPage? _page;

  bool _loading = true;
  bool _loadingPage = false;
  String? _error;

  /// 惰性重试打开数据库的失败原因（与表读取错误分开显示）。
  String? _retryError;

  int _pageSize = 20;
  int _offset = 0;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  Future<void> _bootstrap() async {
    final storage = ref.read(sqliteStorageProvider);
    if (storage == null) {
      // 数据库不可用：区分「平台未启用」与「打开失败（原因注入在
      // sqliteInitErrorProvider）」，保留重试入口（notifier.retry 会
      // 真正重跑 openDatabase，而不是重读一个恒 null 的值）。
      if (mounted) {
        setState(() {
          _browser = null;
          _loading = false;
        });
      }
      return;
    }
    _browser = storage.browser;
    await _reloadTables();
  }

  /// 「重新检测」：惰性重试打开数据库（启动期失败后的第二条路）。
  Future<void> _retryOpen() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final reason = await ref.read(sqliteStorageProvider.notifier).retry();
    final storage = ref.read(sqliteStorageProvider);
    if (!mounted) return;
    setState(() {
      _browser = storage?.browser;
      _retryError = reason;
      _loading = false;
    });
    if (_browser != null) await _reloadTables();
  }

  Future<void> _reloadTables() async {
    final browser = _browser;
    if (browser == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final tables = await browser.listTables();
      if (!mounted) return;
      final previous = _selectedTable;
      final keep = tables.where((t) => t.name == previous).firstOrNull;
      final next = keep ?? tables.firstOrNull;
      setState(() {
        _tables = tables;
        _selectedTable = next?.name;
        _offset = 0;
        _page = null;
        _loading = false;
      });
      if (next != null) await _loadPage(reset: true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _loadPage({bool reset = false}) async {
    final browser = _browser;
    final table = _selectedTable;
    if (browser == null || table == null) return;
    if (reset) _offset = 0;
    final token = ++_loadToken;
    setState(() {
      _loadingPage = true;
      _error = null;
    });
    try {
      final page = await browser.readTable(
        table,
        limit: _pageSize,
        offset: _offset,
      );
      if (!mounted || token != _loadToken) return;
      // 删行后 offset 可能越界：回退到最后一页。
      if (page.totalRows > 0 && page.rows.isEmpty && page.offset > 0) {
        _offset = ((page.totalRows - 1) ~/ page.limit) * page.limit;
        setState(() => _loadingPage = false);
        await _loadPage();
        return;
      }
      setState(() {
        _page = page;
        _loadingPage = false;
      });
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _loadingPage = false;
        _error = '$error';
      });
    }
  }

  void _selectTable(SqliteTableInfo table) {
    if (_selectedTable == table.name) return;
    setState(() {
      _selectedTable = table.name;
      _offset = 0;
      _page = null;
    });
    unawaited(_loadPage(reset: true));
  }

  void _goToPage(int index) {
    final page = _page;
    if (page == null) return;
    final target = (index.clamp(0, page.pageCount - 1)) * page.limit;
    if (target == page.offset) return;
    _offset = target;
    unawaited(_loadPage());
  }

  void _setPageSize(int size) {
    if (size == _pageSize) return;
    setState(() {
      _pageSize = size;
      _offset = 0;
    });
    unawaited(_loadPage(reset: true));
  }

  Future<void> _refreshAll() async {
    await _reloadTables();
  }

  /* ───────────── 构建 ───────────── */

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors.scheme;
    if (_browser == null) return _buildUnavailable(scheme);
    if (_error != null && _page == null) return _buildError(scheme);

    final page = _page;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(scheme),
        _buildTableSelector(scheme),
        Expanded(
          child: page == null
              ? (_loading || _loadingPage
                    ? const Center(child: CircularProgressIndicator())
                    : _buildEmpty(scheme, '选择一张表查看数据'))
              : _buildDataCard(scheme, page),
        ),
      ],
    );
  }

  Widget _buildUnavailable(ColorScheme scheme) {
    // 根因显示：启动期记录的失败原因 > 惰性重试的失败原因 > 平台未启用。
    final reason =
        _retryError ??
        ref.watch(sqliteInitErrorProvider) ??
        '当前平台未启用 SQLite';
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(AppRadius.xl),
                ),
                child: Icon(
                  Icons.storage_rounded,
                  size: 30,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '数据库不可用',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                reason,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  fontFamily: 'monospace',
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Web / 不支持平台使用 Hive 本地缓存；'
                '其余平台打开失败时会在上方显示原因。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              OutlinedButton.icon(
                onPressed: _loading ? null : _retryOpen,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('重新检测'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildError(ColorScheme scheme) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 40, color: scheme.error),
              const SizedBox(height: AppSpacing.sm),
              Text('数据库读取失败', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: AppSpacing.xs),
              Text(
                _error ?? '',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              OutlinedButton.icon(
                onPressed: _refreshAll,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(ColorScheme scheme, String message) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.table_rows_outlined,
            size: 44,
            color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            message,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(ColorScheme scheme) {
    final path = _browser?.databasePath ?? '';
    final fileName = path.split(RegExp(r'[\\/]')).last;
    final totalRows = _tables.fold<int>(0, (sum, t) => sum + t.rowCount);
    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.xs,
      ),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(AppRadius.lg),
            ),
            child: Icon(Icons.storage_rounded, size: 21, color: scheme.primary),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fileName.isEmpty ? 'SQLite 数据库' : fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${_tables.length} 张表 · $totalRows 行 · 只读',
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontFamily: 'monospace',
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '刷新数据库',
            onPressed: _loading ? null : _refreshAll,
            icon: const Icon(Icons.refresh, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildTableSelector(ColorScheme scheme) {
    if (_tables.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xxs,
        ),
        itemCount: _tables.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.xs),
        itemBuilder: (context, index) {
          final table = _tables[index];
          final active = table.name == _selectedTable;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _selectTable(table),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                color: active
                    ? scheme.primaryContainer.withValues(alpha: 0.55)
                    : scheme.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: active
                      ? scheme.primary.withValues(alpha: 0.5)
                      : scheme.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.table_chart_outlined,
                    size: 15,
                    color: active ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    table.name,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: active ? scheme.primary : scheme.onSurface,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${table.rowCount}',
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDataCard(ColorScheme scheme, SqliteRowPage page) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.xxs,
        AppSpacing.sm,
        AppSpacing.sm,
      ),
      child: Material(
        color: scheme.surface,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.55),
          ),
        ),
        child: Column(
          children: [
            Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.table_chart_outlined,
                    size: 14,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      page.table,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  Text(
                    '${page.columns.length} 列',
                    style: TextStyle(
                      fontSize: 10,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  _buildDataTable(scheme, page),
                  if (_loadingPage)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      child: LinearProgressIndicator(
                        minHeight: 2,
                        color: scheme.primary,
                        backgroundColor: Colors.transparent,
                      ),
                    ),
                ],
              ),
            ),
            Divider(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
            _buildPager(scheme, page),
          ],
        ),
      ),
    );
  }

  Widget _buildDataTable(ColorScheme scheme, SqliteRowPage page) {
    final widths = <double>[
      42,
      for (final column in page.columns) _columnWidth(column),
    ];
    final totalWidth = widths.fold<double>(0, (sum, w) => sum + w);

    if (page.rows.isEmpty) {
      return _buildEmpty(scheme, '该表暂无数据');
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: totalWidth,
            height: constraints.maxHeight,
            child: Column(
              children: [
                _buildHeaderRow(scheme, page, widths),
                Expanded(
                  child: ListView.builder(
                    itemCount: page.rows.length,
                    itemBuilder: (context, index) {
                      final row = page.rows[index];
                      return _buildDataRow(scheme, page, row, index, widths);
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeaderRow(
    ColorScheme scheme,
    SqliteRowPage page,
    List<double> widths,
  ) {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: widths.first,
            child: Center(
              child: Text(
                '#',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          for (var i = 0; i < page.columns.length; i++)
            SizedBox(
              width: widths[i + 1],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      page.columns[i].name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'monospace',
                      ),
                    ),
                    if (page.columns[i].type.isNotEmpty)
                      Text(
                        page.columns[i].type +
                            (page.columns[i].primaryKey ? ' · PK' : ''),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9,
                          fontFamily: 'monospace',
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDataRow(
    ColorScheme scheme,
    SqliteRowPage page,
    Map<String, Object?> row,
    int index,
    List<double> widths,
  ) {
    final absolute = page.offset + index + 1;
    return InkWell(
      onTap: () => _showRowDetail(page, row, absolute),
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: index.isEven
              ? scheme.surface
              : scheme.surfaceContainerLow.withValues(alpha: 0.45),
          border: Border(
            bottom: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: widths.first,
              child: Center(
                child: Text(
                  '$absolute',
                  style: TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                  ),
                ),
              ),
            ),
            for (var i = 0; i < page.columns.length; i++)
              SizedBox(
                width: widths[i + 1],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _valueText(scheme, row[page.columns[i].name]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _valueText(ColorScheme scheme, Object? value) {
    final isNull = value == null;
    return Text(
      _formatValue(value),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 11.5,
        fontFamily: 'monospace',
        fontStyle: isNull ? FontStyle.italic : FontStyle.normal,
        color: isNull
            ? scheme.onSurfaceVariant.withValues(alpha: 0.55)
            : scheme.onSurface,
      ),
    );
  }

  Widget _buildPager(ColorScheme scheme, SqliteRowPage page) {
    final start = page.totalRows == 0 ? 0 : page.offset + 1;
    final end = page.offset + page.rows.length;
    return SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
        child: Row(
          children: [
            Text(
              '$start-$end / ${page.totalRows}',
              style: TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                color: scheme.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            _pagerButton(
              icon: Icons.first_page_rounded,
              tooltip: '首页',
              enabled: page.hasPrevious,
              onTap: () => _goToPage(0),
            ),
            _pagerButton(
              icon: Icons.chevron_left_rounded,
              tooltip: '上一页',
              enabled: page.hasPrevious,
              onTap: () => _goToPage(page.pageIndex - 1),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '${page.pageIndex + 1}/${page.pageCount}',
                style: const TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            _pagerButton(
              icon: Icons.chevron_right_rounded,
              tooltip: '下一页',
              enabled: page.hasNext,
              onTap: () => _goToPage(page.pageIndex + 1),
            ),
            _pagerButton(
              icon: Icons.last_page_rounded,
              tooltip: '末页',
              enabled: page.hasNext,
              onTap: () => _goToPage(page.pageCount - 1),
            ),
            const SizedBox(width: 4),
            PopupMenuButton<int>(
              tooltip: '每页行数',
              initialValue: _pageSize,
              onSelected: _setPageSize,
              itemBuilder: (context) => [
                for (final size in _pageSizes)
                  PopupMenuItem(value: size, child: Text('$size 行/页')),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$_pageSize/页',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'monospace',
                      ),
                    ),
                    Icon(
                      Icons.arrow_drop_down,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pagerButton({
    required IconData icon,
    required String tooltip,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: 30,
      height: 30,
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 30, height: 30),
        visualDensity: VisualDensity.compact,
        iconSize: 18,
        onPressed: enabled ? onTap : null,
        icon: Icon(icon),
      ),
    );
  }

  void _showRowDetail(
    SqliteRowPage page,
    Map<String, Object?> row,
    int absoluteRow,
  ) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final scheme = sheetContext.colors.scheme;
        return DraggableScrollableSheet(
          initialChildSize: 0.72,
          minChildSize: 0.42,
          maxChildSize: 0.95,
          expand: false,
          builder: (context, scrollController) {
            return Container(
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(AppRadius.xxl),
                ),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.outlineVariant,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 10, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                page.table,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  fontFamily: 'monospace',
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '第 $absoluteRow 行 · ${page.columns.length} 个字段',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: scheme.outlineVariant),
                  Expanded(
                    child: ListView.separated(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                      itemCount: page.columns.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.xs),
                      itemBuilder: (context, index) {
                        final column = page.columns[index];
                        return _FieldCard(
                          column: column,
                          value: row[column.name],
                          scheme: scheme,
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  static double _columnWidth(SqliteColumnInfo column) {
    final width = column.name.length * 8.0 + 34;
    return width.clamp(78.0, 220.0);
  }

  static String _formatValue(Object? value) {
    if (value == null) return 'NULL';
    if (value is Uint8List) return '<BLOB ${value.length} B>';
    if (value is List<int>) return '<BLOB ${value.length} B>';
    final text = value.toString();
    return text.replaceAll('\r', '').replaceAll('\n', ' ⏎ ');
  }
}

String _formatDetailValue(Object? value) {
  if (value == null) return 'NULL';
  if (value is Uint8List) return '<BLOB ${value.length} bytes>';
  if (value is List<int>) return '<BLOB ${value.length} bytes>';
  return value.toString();
}

/// 字段明细卡：字段名 + 类型 + 完整值（可选中复制）。
class _FieldCard extends StatelessWidget {
  const _FieldCard({
    required this.column,
    required this.value,
    required this.scheme,
  });

  final SqliteColumnInfo column;
  final Object? value;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final isNull = value == null;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  column.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (column.primaryKey)
                _Badge(label: 'PK', scheme: scheme, emphasized: true),
              if (column.primaryKey) const SizedBox(width: 4),
              if (column.type.isNotEmpty)
                _Badge(label: column.type, scheme: scheme),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            _formatDetailValue(value),
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              fontFamily: 'monospace',
              fontStyle: isNull ? FontStyle.italic : FontStyle.normal,
              color: isNull
                  ? scheme.onSurfaceVariant.withValues(alpha: 0.6)
                  : scheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.label,
    required this.scheme,
    this.emphasized = false,
  });

  final String label;
  final ColorScheme scheme;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: emphasized
            ? scheme.primaryContainer.withValues(alpha: 0.7)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontFamily: 'monospace',
          color: emphasized ? scheme.primary : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

extension on Iterable<SqliteTableInfo> {
  SqliteTableInfo? get firstOrNull => isEmpty ? null : first;
}
