---
name: Ga01-桌面Widget实时同步
description: Flutter + home_widget 把数据推到 Android 桌面 AppWidget 的端到端架构。实时值走原生 Chronometer 自走（app 零唤醒），Flutter 只在状态切换时推一次；快照型（课表）一次写 JSON；纯跳转型不推数据。覆盖 qualifiedAndroidName、合并链防丢帧、Chronometer 硬约束、startTimeMs 原生重算、多实例 requestCode 与 30 分钟兜底。当用户提到 home_widget 不同步、桌面小组件不刷新、widget 显示卡死、进程被杀后数据冻结、AppWidgetProvider 找不到、小组件被判后台高耗电时读。
---

# Flutter ↔ Android 桌面 Widget 数据同步

> **何时读**：新建带数据的桌面 widget；排查「widget 不刷新 / 时间停了 / 只有 30 分钟才更新一次 / 进程被杀后数据冻结 / app 被判后台高耗电 / AppWidgetProvider 收不到广播」。外观与布局见《Ga04-Widget样式规范》，点击跳转见《Ga02-Widget点击深链》，注册与 label 见《Ga03-Widget标签与Manifest》。

## 先选型：三类 widget 走三套机制

| 类型 | 代表 | 数据通道 | 刷新触发 |
|---|---|---|---|
| **实时值型** | 时钟 / 倒计时 | 6 个 prefs key + 原生 Chronometer 自走 | 状态切换时推一次；系统 30 分钟兜底；用户点刷新 |
| **快照型** | 课表 | 单个 JSON key（7×5 网格） | 课表数据变更时推一次；系统 30 分钟；用户点标题刷新 |
| **纯跳转型** | 拍照 / 录音 | 不推数据 | 只有 `PendingIntent` 跳页（见《Ga03-Widget标签与Manifest》铁律 5） |

不要给快照型/纯跳转型套实时值型的三层兜底，也不要给实时值型用 1Hz 推送（见原则 2）。

## 原则 1：永远用 `qualifiedAndroidName`

home_widget 插件源码：

```kotlin
val javaClass = Class.forName(qualifiedName ?: "${context.packageName}.${className}")
```

Provider 在 `.native.widget` 子包下时，传 `androidName` 必然 `ClassNotFoundException`。**异常被插件 catch 后静默吞掉**，表现为：`onUpdate` 永远不被 Flutter 触发、widget 只能等系统周期（最快 30 分钟）、调试看不到任何报错。

```dart
// ❌ 拼成 "${packageName}.ClockWidgetProvider" → 找不到子包下的类
HomeWidget.updateWidget(name: 'ClockWidgetProvider', androidName: 'ClockWidgetProvider');

// ✅ 本项目两个 service 都这么写
static const String _qualifiedAndroidName =
    'io.github.xiaodouzi.fr.native.widget.ClockWidgetProvider';
await HomeWidget.updateWidget(qualifiedAndroidName: _qualifiedAndroidName);
```

## 原则 2：走字交给原生 `Chronometer`，Flutter 只在状态切换时推

> ⚠️ 旧实现是「Flutter 每秒 push 一次」，已被系统判定为「后台高耗电」，**不要退回**。
> `HomeWidget.saveWidgetData` 底层是 **`commit()`（同步落盘）**，不是 `apply()`——1Hz push 等于每秒 6~10 次磁盘提交 + 一次广播唤醒桌面 host 重建 RemoteViews。

| 层 | 触发 | 数据源 | 职责 |
|---|---|---|---|
| L1 | 桌面侧 `Chronometer` 自走 | 推送时下发的 `base` 锚点 | 运行中的秒级走字，**app 零唤醒** |
| L2 | Flutter 状态切换（start/pause/reset/归零） | Provider 内存快照 | 重新下发锚点 / 切回静态文本 |
| L3 | 系统 `onUpdate` / 用户点刷新 | 原生侧基于 `startTimeMs` 重算 | Flutter 已死时的自愈 |

### Chronometer 的硬约束（都踩过）

**1. `base` 必须锚在 `SystemClock.elapsedRealtime()`，不能用 `uptimeMillis`。**

```kotlin
val remainingMs = startRemaining * 1000L - (System.currentTimeMillis() - startTimeMs)
val base = SystemClock.elapsedRealtime() + remainingMs   // 含深睡眠
```

`uptimeMillis` 不含深睡眠，息屏时倒计时会「停住」。`elapsedRealtime` 与 `currentTimeMillis` 都含深睡眠，差值自动抵消。`base` 是绝对锚点，与 host 何时 apply 无关，**不需要持久化**，每次 update 重算；但它是 boot 相对的，**重启后失效**，依赖开机后系统补发 `ACTION_APPWIDGET_UPDATE` → `onUpdate` 重算恢复。

**2. 全程 `countDown=true` + `format=null` 即可覆盖超时。** Chronometer 数到 0 不自停，越过 0 后框架自动取绝对值并套 `R.string.negative_duration`（`-%s`）渲染负号。不要 `setFormat("-%s")`，会变成 `--00:12`。

**3. action 顺序：`setChronometer` 在前，`setChronometerCountDown` 在后。**

```kotlin
setChronometer(R.id.widget_time_chrono, base, null, true)   // ← 先
setChronometerCountDown(R.id.widget_time_chrono, true)      // ← 后
```

两种顺序的稳健性不对称：若 `ChronometerAction.apply` 用自带 countDown 字段无条件 `chronometer.setCountDown(...)`（4 参重载传的是 `false`），「countDown 在前」会被随后的 `setChronometer` 覆盖 → 变成向上计数、倒计时反向走字；反过来若它不碰 countDown，两种顺序都对。所以只有「setChronometer 在前」在两种实现下都正确。中间的「向上计数」瞬时态不可见（RemoteViews 整批 action 应用完才绘制，且 `setCountDown()` 自己会调 `updateText()` 纠正文本）。

**4. `setChronometerCountDown` 是 API 24。** 仓库当前 `minSdk = flutter.minSdkVersion`，并未在 Gradle 显式锁 24；新增使用该 API 的 provider 时先确认 effective minSdk，否则加 `SDK_INT >= 24` 分支兜底。

**5. 显示格式由 `DateUtils.formatElapsedTime` 决定，补不了前导零。**

| 剩余 | Chronometer 渲染 |
|---|---|
| 330s | `05:30`（<1h 时小时段整个消失） |
| 3661s | `1:01:01`（≥1h 小时**不补零**） |
| -12s | `-00:12` |

Java `Formatter` 对字符串没有零填充，`%s` 前加 `0` 也只是字面量。静态 TextView 分支仍可用自己的 `formatHms()` 保留 `00:05:30`。

## 原则 3：并发推送要「最新帧必胜」，不要「还在写就跳过」

```dart
static Future<void> _chain = Future<void>.value();
static ClockWidgetData? _pending;

static Future<void> updateClockWidget(ClockWidgetData data) {
  _pending = data;                       // 新帧覆盖尚未写出的旧帧
  _chain = _chain.then((_) async {
    final next = _pending;
    if (next == null) return;
    _pending = null;
    try {
      await _write(next);
    } catch (e, stack) {
      debugPrint('[ClockWidgetService] failed: $e\n$stack');
    }
  });
  return _chain;
}
```

**不要用 `if (_isUpdating) return;` 去重**——那是「丢掉最新帧」：`startCountdown` 的推送还在飞时用户立刻点暂停，暂停态就永远写不出去，widget 顽固卡在「进行中」。改低频推送后单次丢失更显眼。

**只下发原生真正会读的 key**：多写一个 key 就是多一次同步磁盘提交。时钟从 10 个收敛到 6 个（删掉 `clock_duration_seconds` / `clock_color` / `clock_formatted_time` / `clock_is_overtime`——前两个原生从不读，后两个是原生自算的时变量）。新增 key 必须 Dart 与 Kotlin 两边同时改，否则静默失效。

> **现存欠账（2026-12 核实）**：`timetable_widget_service.dart` 仍在用 `if (_isUpdating) return;`，且多写一个 Kotlin 从不读的 `timetable_widget_updated_at`。与本原则冲突——课表推送频率低，暂未暴露丢帧，但改这块时应一并换成合并链并删掉多余 key。

## 原则 4：`lazy: false` 让 Provider 冷启动即同步

```dart
// lib/main.dart
classic_provider.ChangeNotifierProvider(
  lazy: false,                       // ← 否则进入页面才同步，冷启动 widget 是空的
  create: (_) => LabClockProvider(), // 构造函数里 loadClocks() → _syncToWidget()
),
```

## 原则 5：多实例用 `appWidgetId` 做 PendingIntent requestCode

```kotlin
// 广播（同进程内分发）必须用 appWidgetId 区分多实例
val refreshPi = PendingIntent.getBroadcast(
  context, appWidgetId, refreshIntent,
  PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE  // 12+ 必须 IMMUTABLE
)
```

当前实际取值：时钟主体点击 `0`、刷新 `appWidgetId`、toggle `appWidgetId + 1000`；课表主体与刷新都是 `appWidgetId`；拍照 / 录音 `appWidgetId`。`getActivity` 走系统启动器（按 data + component 区分），requestCode 写 0 无害，但本项目统一用 `appWidgetId` 也没问题——**同一 widget 内多个 `getActivity` 必须用不同 requestCode**，否则会互相覆盖（时钟的 toggle 用 `+1000` 就是为此）。

## 端到端架构（时钟）

```
┌─────────── Flutter ───────────┐         ┌─────────── Android ───────────┐
│ LabClockProvider              │         │ ClockWidgetProvider (Kotlin)  │
│  ├─ Timer.periodic(1s)        │ 仅状态  │  ├─ onUpdate(ids)             │
│  │   └─ 纯内存 tick，无 I/O    │ 切换时  │  │   └─ updateAppWidget × N   │
│  ├─ _syncToWidget()           │────────>│  ├─ onReceive(ACTION_REFRESH) │
│  │   只在 start/pause/reset/  │ 推一次  │  │   └─ updateAppWidget × N   │
│  │   归零 时调用              │         │  └─ updateAppWidget(ctx, id)  │
│  ├─ ClockWidgetService        │         │      ├─ getData(prefs)        │
│  │   └─ updateWidget(         │         │      ├─ remainingMs =         │
│  │       qualifiedAndroidName)│         │      │   startRemain*1000 -   │
│  └─ WidgetsBindingObserver    │         │      │   (now - startTimeMs)  │
│      ├─ paused: 停 tick +     │         │      │   [毫秒精度，不要 /1000] │
│      │   落盘 + 推一次         │         │      ├─ base =               │
│      └─ resumed: 补算 +       │         │      │   elapsedRealtime() +  │
│          推一次               │         │      │     remainingMs        │
└──────────────┬────────────────┘         │      └─ Chronometer 自走字     │
               │ saveWidgetData × 6       │         (app 零唤醒)           │
               ▼                          └──────────────┬────────────────┘
       ┌───────────────────┐                             │
       │ SharedPreferences │<────────────────────────────┘ getData
       │ (HomeWidgetPlugin)│
       └───────────────────┘
```

## 关键代码模式（与当前源码一致）

### A. Dart 端 service —— 只写原生会读的 6 个 key

`lib/native/home_widget/clock_widget_service.dart`：

| key | 用途 |
|---|---|
| `clock_title` | 标题 |
| `clock_remaining_seconds` | 暂停态快照值（静态 TextView 分支用） |
| `clock_is_running` | 是否在跑（`"1"` / `"0"`） |
| `clock_start_time_ms` | 起跑墙钟时间，原生重算锚点 |
| `clock_start_remaining_seconds` | 起跑时的剩余秒数 |
| `clock_is_paused_at_start` | 是否「等待开始」态 |

写入用 `Future.wait([...])` 并发（比顺序 await 快约 N 倍），最后 `HomeWidget.updateWidget(qualifiedAndroidName: …)`。

### B. Kotlin 端原生重算 —— 毫秒精度

```kotlin
val remainingMs: Long = if (isRunning && startTimeMs > 0L) {
    startRemaining * 1000L - (System.currentTimeMillis() - startTimeMs)
} else {
    savedRemaining * 1000L
}
val isOvertime = remainingMs < 0L
// 脏数据兜底：超出 ±30 天说明锚点不可信（陈旧值 / 手工改系统时间），退回静态文本
val anchorTrustworthy = abs(remainingMs) < MAX_TRUSTED_REMAINING_MS
val useChronometer = isRunning && startTimeMs > 0L && anchorTrustworthy
val base = SystemClock.elapsedRealtime() + remainingMs
```

**不要先 `/1000` 取整**——每次推送都会引入最多 1 秒的固定偏差。

### C. 刷新兜底（layout + `onReceive`）

刷新入口现在是**线性图标 `ImageView`**（`@+id/widget_refresh`，见《Ga04-Widget样式规范》铁律 2 禁 emoji），不是 emoji 文本：

```kotlin
const val ACTION_REFRESH = "io.github.xiaodouzi.fr.action.CLOCK_WIDGET_REFRESH"

override fun onReceive(context: Context, intent: Intent) {
    super.onReceive(context, intent)
    if (intent.action == ACTION_REFRESH) {
        val mgr = AppWidgetManager.getInstance(context)
        val ids = mgr.getAppWidgetIds(ComponentName(context, ClockWidgetProvider::class.java))
        for (id in ids) updateAppWidget(context, mgr, id)
    }
}
```

### D. 课表（快照型）路径

| 环节 | 位置 | 要点 |
|---|---|---|
| 触发 | `TimetableStore` 状态变更后调注入的 syncer | 不做节流，调用方负责频率 |
| 注入 | `lib/main.dart` 用 `DefaultTimetableWidgetSyncer` 覆盖 `TimetableStore.syncerProvider` | 单测注 `NoopTimetableWidgetSyncer` |
| 过滤 | `TimetableWidgetData.fromStore(currentCycleIndex: config.todayCycleIndex)` | 同一格可能有「w1,3,5」「w2,4,6」两门课，必须按当前周筛 |
| 写盘 | `timetable_widget_json`（7×5 网格整体 JSON） | Kotlin 侧 `parseData` 解析；颜色走 8 色 palette，与 `timetable_widget_colors.dart` 一一对应（Kotlin 里那份 `COURSE_PALETTE` 是**查找键**，用来选 `w_cell_0..7` drawable，不是显示色，勿 token 化） |
| 渲染 | `TimetableWidgetProvider` | 今天所在列 / 当前周次都在**原生侧**按 `startDateIso + daysPerCycle` 算，不依赖 Flutter 存活 |

## 错误案例

| 错误操作 | 实际后果 | 正确做法 |
|---|---|---|
| 用 `androidName: 'ClockWidgetProvider'` | 子包下 Provider 触发不到，异常被插件吞掉，只能等系统 30 分钟周期 | 始终 `qualifiedAndroidName` + 全限定类名 |
| 1Hz push 实时值 | 每秒 6~10 次同步磁盘提交 + 广播唤醒，被判后台高耗电 | 原生 Chronometer 自走，Flutter 只在状态切换时推 |
| 多个 `saveWidgetData` 顺序 `await` | 慢设备上写 200ms+，节奏失稳 | `Future.wait([...])` 并发写 |
| Provider 无 `lazy: false` | 冷启动后 widget 空数据，必须进页面才同步 | `ChangeNotifierProvider(lazy: false, …)` |
| 只在 Flutter 端算 remaining | 进程被系统杀后 widget 数据冻结 | 原生侧基于 `startTimeMs + startRemainingSeconds` 重算 |
| 原生重算先 `/1000` 取整 | 每次推送引入最多 1 秒固定偏差 | 毫秒精度算完再决定显示 |
| 用 `_isUpdating` flag 跳过推送 | 静默丢最新帧，widget 顽固卡旧状态 | 串行合并链保证最终态必写出 |
| 多写原生不读的 key | 每次多一次同步磁盘提交 | 只写 Kotlin 真正会读的 key |
| PendingIntent requestCode 全用 `0` | 多实例 / 同 widget 内多个 PendingIntent 互相覆盖 | 广播用 `appWidgetId`，同 widget 内多个用不同偏移 |
| Android 12+ 漏 `FLAG_IMMUTABLE` | `IllegalArgumentException`，widget 完全无法点击 | `FLAG_UPDATE_CURRENT or FLAG_IMMUTABLE` |
| 修 Kotlin 重算却不查 Flutter 触发链 | 进程死时显示对了，但正常运行时仍 30 分钟一更 | 先 grep `qualifiedAndroidName` / `Class.forName` |

## 验证出口

```bash
flutter analyze 2>&1 | grep -i error        # Dart 侧
cd android && ./gradlew :app:processDebugResources :app:compileDebugKotlin   # 原生快速闸门
flutter build apk --debug                    # 完整资源 + manifest 校验
```

装机检查（编译通过 ≠ launcher 能 inflate）：

- [ ] 运行中 widget 时间在走（验证 L1 Chronometer）
- [ ] 划掉应用 → 等 1 分钟 → 点刷新图标，时间跳到正确值（验证 L2 + L3）
- [ ] 加两个 widget 实例，各自点刷新互不干扰（验证 requestCode）
- [ ] Android 12+ 点刷新不崩溃（验证 `FLAG_IMMUTABLE`）
- [ ] 课表：改一门课 → widget 更新；跨周后今日列标记正确
- [ ] widget 显示「无法加载小部件」→ 查《Ga04-Widget样式规范》铁律 0（布局类白名单）

## 排查动线

```
widget 不刷新
├─ Flutter 端 _syncToWidget 被调用？
│   └─ 否 → Provider 没启动 → 查 lazy:false 与 main.dart 注册
├─ adb logcat | grep ClassNotFoundException
│   └─ 有 → 换 qualifiedAndroidName 全限定类名
├─ Kotlin updateAppWidget 被调用？（加 Log.d）
│   └─ 否 → 查 AndroidManifest receiver + 全限定类名
├─ getData 拿到新值？
│   └─ 否 → 写盘堆积：查 Future.wait 是否漏 await / 合并链是否生效
└─ 桌面显示「无法加载小部件」？
    └─ 不是数据问题 → 布局里有白名单外的类（裸 View 等），见《Ga04-Widget样式规范》铁律 0
```
