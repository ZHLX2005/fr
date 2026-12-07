/// 非 IO 平台（web）的空实现：不初始化任何数据库工厂。
library;

/// 幂等初始化平台数据库工厂；本实现为 no-op。
void initSqliteDesktopFactory() {}
