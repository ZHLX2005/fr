---
name: G00-Android与Native路由
description: FR Android 特殊组件与 Flutter/native 桥接的大序列路由。按 Ga 桌面 widget、Gb MediaProjection/FGS、Gc 图标处理子序列定位细节。
---

# G00 — Android 特殊组件与 Native 大序列路由

> G 是 Android/native 大序列。Ga、Gb、Gc 为子序列，均从 01 开始。本文件维护所有子序列成员路由。

## Ga — 桌面 Widget

| 文档 | 何时读取 |
|---|---|
| [[Ga01-桌面Widget实时同步]] | 新建带数据的 widget，或排查实时值不更新 / 进程被杀后冻结 / 被判后台高耗电 / Provider 收不到广播 |
| [[Ga02-Widget点击深链]] | widget 点击需打开 app 内指定页面，或排查点击只进首页 / 页面重复入栈 |
| [[Ga03-Widget标签与Manifest]] | 新增 Provider、label、picker 元数据、资源目录约定，或排查改了资源不生效 |
| [[Ga04-Widget样式规范]] | 写或改 widget 布局 / 图标 / 配色；排查 **「无法加载小部件」**、1×1 占位、launcher 兼容、塑料感 |

## Gb — MediaProjection、悬浮窗与前台服务

| 文档 | 何时读取 |
|---|---|
| [[Gb01-MediaProjection前台服务]] | Android 14+ 截屏、权限申请、FGS 初始化顺序时 |
| [[Gb02-FGS异常排查案例]] | SecurityException、服务类型不匹配或设备 APK 行为异常时 |
| [[Gb03-Android14悬浮截屏常驻模式]] | 实现或维护常驻 VirtualDisplay/截屏 service 模式时 |

## Gc — Android 图标资产

| 文档 | 何时读取 |
|---|---|
| [[Gc01-Android自适应图标处理]] | 从原图处理 adaptive icon foreground、去边色或配置图标资源时 |

**端到端动线**：新桌面 widget = [[Ga01-桌面Widget实时同步]]（选型 + 数据/刷新）→ [[Ga03-Widget标签与Manifest]]（注册 + label + 资源）→ [[Ga04-Widget样式规范]]（布局 + 视觉，注意铁律 0 类白名单）→ 需点击跳页加 [[Ga02-Widget点击深链]] → 收尾《00-工程收尾与排障动线》§1；原生改动一律过下节 build apk 闸门，运行期异常走《Gb02-FGS异常排查案例》。

**widget 排障优先级**：桌面显示「无法加载小部件」→ 先查 Ga04 铁律 0（布局用了 RemoteViews 白名单外的类，编译不会报错）；widget 不刷新 / 数据冻结 → Ga01；点了没反应 / 进错页 → Ga02；picker 里分不清 / 改了没生效 → Ga03。

## Native 工程约束

- Flutter/native bridge 工具统一放在 `lib/native/`，业务层不散落平台通道细节。
- 修改 `android/`、Kotlin、C++、Manifest、Gradle 或 Android 资源后必须执行 `flutter build apk`；`flutter analyze` 不覆盖原生配置链路。改 widget 资源时可先用快速闸门 `cd android && ./gradlew :app:processDebugResources :app:compileDebugKotlin`（1.5~2.5 分钟）自查，再跑完整 build。
- **编译通过 ≠ 运行时可用**：widget 布局里出现 RemoteViews 白名单外的类（裸 `<View>` 等）时，编译与 lint 全绿，桌面照样「无法加载小部件」——必须装机验证（见 Ga04 铁律 0 与各页「验证出口」）。
- 核验权限、Foreground Service 类型、SDK 版本分支和实际 service lifecycle，不机械复制历史修复片段。
- 图标辅助脚本在 `.claude/skills/fr-engineer-flowot/scripts/`：`flood_fill_cli.py`、`generate_android_icon.py`。
