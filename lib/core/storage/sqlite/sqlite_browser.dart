import 'sqlite_store.dart';

/// 数据库浏览器的只读模型与接口。
///
/// 存储分析面板用它查看 SQLite 的表结构 / 行数据；SQL 仍然只在
/// `core/storage/sqlite` 内部执行，外部拿不到 `Database`。
class SqliteColumnInfo {
  const SqliteColumnInfo({
    required this.name,
    required this.type,
    required this.notNull,
    required this.primaryKey,
    this.defaultValue,
  });

  final String name;
  final String type;
  final bool notNull;
  final bool primaryKey;
  final String? defaultValue;

  factory SqliteColumnInfo.fromRow(Map<String, Object?> row) {
    return SqliteColumnInfo(
      name: row['name']! as String,
      type: (row['type'] as String?) ?? '',
      notNull: (row['notnull'] as int? ?? 0) != 0,
      primaryKey: (row['pk'] as int? ?? 0) != 0,
      defaultValue: row['dflt_value'] as String?,
    );
  }

  /// 字段标签：`name  type`，带主键/非空标记时追加在类型后。
  String get label {
    final parts = <String>[
      if (type.isNotEmpty) type,
      if (primaryKey) 'PK',
      if (notNull) 'NOT NULL',
    ];
    return parts.isEmpty ? name : '$name  ${parts.join(' · ')}';
  }
}

class SqliteTableInfo {
  const SqliteTableInfo({required this.name, required this.rowCount});

  final String name;
  final int rowCount;
}

/// 一页表数据。分页从 0 开始（[offset] 是行偏移）。
class SqliteRowPage {
  const SqliteRowPage({
    required this.table,
    required this.columns,
    required this.rows,
    required this.totalRows,
    required this.offset,
    required this.limit,
  });

  final String table;
  final List<SqliteColumnInfo> columns;
  final List<Map<String, Object?>> rows;
  final int totalRows;
  final int offset;
  final int limit;

  int get pageIndex => limit <= 0 ? 0 : offset ~/ limit;

  int get pageCount {
    if (totalRows <= 0) return 1;
    return ((totalRows + limit - 1) ~/ limit).clamp(1, 1 << 30);
  }

  bool get hasPrevious => offset > 0;
  bool get hasNext => offset + rows.length < totalRows;
}

/// 只读数据库浏览接口（可注入 fake 做 UI 测试）。
abstract interface class SqliteDatabaseBrowser {
  /// 数据库文件绝对路径（只用于展示/诊断）。
  String get databasePath;

  Future<List<SqliteTableInfo>> listTables();

  Future<SqliteRowPage> readTable(
    String table, {
    required int limit,
    required int offset,
  });
}

/// 基于 [SqliteStore] 的实现：所有标识符都来自 `sqlite_master` 白名单，
/// 查询值一律参数化，不拼接用户输入。
class SqliteDatabaseBrowserImpl implements SqliteDatabaseBrowser {
  SqliteDatabaseBrowserImpl(this._store);

  final SqliteStore _store;

  static const int maxPageSize = 200;

  @override
  String get databasePath => _store.databasePath;

  @override
  Future<List<SqliteTableInfo>> listTables() async {
    final rows = await _store.rawQuery(
      "SELECT name FROM sqlite_master "
      "WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
    );
    final tables = <SqliteTableInfo>[];
    for (final row in rows) {
      final name = row['name']! as String;
      final countRows = await _store.rawQuery(
        'SELECT COUNT(*) AS c FROM ${_quote(name)}',
      );
      tables.add(
        SqliteTableInfo(
          name: name,
          rowCount: (countRows.first['c'] as int?) ?? 0,
        ),
      );
    }
    return tables;
  }

  @override
  Future<SqliteRowPage> readTable(
    String table, {
    required int limit,
    required int offset,
  }) async {
    if (!await _tableExists(table)) {
      throw ArgumentError.value(table, 'table', '表不存在');
    }
    final safeTable = _quote(table);
    final pageSize = limit.clamp(1, maxPageSize);
    final pageOffset = offset < 0 ? 0 : offset;

    final columnRows = await _store.rawQuery('PRAGMA table_info($safeTable)');
    final columns = columnRows.map(SqliteColumnInfo.fromRow).toList();

    final countRows = await _store.rawQuery(
      'SELECT COUNT(*) AS c FROM $safeTable',
    );
    final total = (countRows.first['c'] as int?) ?? 0;

    List<Map<String, Object?>> rows;
    try {
      rows = await _store.rawQuery(
        'SELECT * FROM $safeTable ORDER BY rowid LIMIT ? OFFSET ?',
        [pageSize, pageOffset],
      );
    } catch (_) {
      // WITHOUT ROWID 表没有 rowid：退化为无排序分页（SQLite 按主键顺序）。
      rows = await _store.rawQuery(
        'SELECT * FROM $safeTable LIMIT ? OFFSET ?',
        [pageSize, pageOffset],
      );
    }

    return SqliteRowPage(
      table: table,
      columns: columns,
      rows: rows,
      totalRows: total,
      offset: pageOffset,
      limit: pageSize,
    );
  }

  Future<bool> _tableExists(String table) async {
    final rows = await _store.query(
      'sqlite_master',
      columns: const ['name'],
      where: 'type = ? AND name = ?',
      whereArgs: ['table', table],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// SQLite 标识符引用：双引号包裹并转义内部双引号。
  static String _quote(String identifier) =>
      '"${identifier.replaceAll('"', '""')}"';
}
