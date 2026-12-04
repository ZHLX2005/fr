---
name: Ga02-Widget点击深链
description: 桌面 widget 点击 → 直达 Flutter 内具体页面的端到端链路：PendingIntent(Intent.data = fr:// URI) → MainActivity.handleIntent → WidgetChannel MethodChannel → FrMethodChannelTranslator → FrNavigator。覆盖「带 query 的 URI 必须 startsWith」、「更具体的 prefix 分支必须前置」、「uri.path 不含 authority」、原生 URI 与内部路由的两段式映射、PendingIntent requestCode 规则与 CLEAR_TOP 防重复堆叠。给 widget 加点击跳转、或排查点击只进首页 / 页面重复入栈时读。
---

# 桌面小组件点击 → 直达具体页面

> **何时读**：给 widget 加点击跳转；排查「点击 widget 只进 app 首页 / 进不到目标页」、「同一页面被反复 push、返回要按多次」、「带 `?autostart=true` 的 widget 深链失效」。数据同步见《Ga01-桌面Widget实时同步》，注册与 label 见《Ga03-Widget标签与Manifest》。

## 链路四段（跨 3 个 runtime，每段都有现成机制）

```
① Provider (Kotlin)          ② MainActivity (Kotlin)        ③ Flutter 桥接              ④ Flutter 路由
setOnClickPendingIntent(     handleIntent(intent)           FrMethodChannelTranslator   FrNavigator.handle(ctx, frUrl)
  R.id.xxx,                    when { uriStr.startsWith(…)    .translate(call)            ├─ frRouter.resolve(url)
  PendingIntent.getActivity(     -> widgetChannel               → 内部 fr:// URL           ├─ 栈中已有 → popUntil 上提
    Intent(ACTION_VIEW,           .notifyNavigateToXxx() }                                  └─ 否则 push(带 RouteSettings)
      data = fr://…))
```

**为什么走 `Intent.data` 而不是 Intent extra**：`fr://` 本身就是标准深链形态，`MainActivity` 已按 `intent.data` 分发，与四个 widget 完全对称；调试时 `adb shell am start -a android.intent.action.VIEW -d "fr://lab/demo/clock"` 可直接拉起。

## 两段式 URL：原生 URI ≠ 内部路由

这是最容易搞混的一点——widget 发出的 URI 只到 `MainActivity`，Flutter 侧真正路由的是**翻译后的另一个 URL**：

| widget | ① 原生 `Intent.data` | ② WidgetChannel method | ③ 翻译出的内部 `fr://` |
|---|---|---|---|
| 时钟主体 | `fr://lab/demo/clock` | `navigateToClock` | `fr://lab/demo/clock` |
| 时钟 toggle | `fr://clock/widget-toggle` | `navigateToClockWidgetToggle` | `fr://clock/widget-toggle` |
| 课表 | `fr://timetable` | `navigateToTimetable` | `fr://timetable` |
| 拍照 | `fr://notionimg?autocapture=1` | `navigateToNotionImage(bool)` | `fr://notion/image-host?autocapture=<bool>` |
| 录音 | `fr://lab/demo/recorder?autostart=true` | `navigateToRecorder(bool)` | `fr://lab/demo/recorder?autostart=<bool>` |

注意拍照：原生发 `fr://notionimg`，内部路由是 `fr://notion/image-host`——**改任何一侧都要同时看另一侧**。

## 必踩坑 1：带 query 的 URI 必须 `startsWith`，不能 `==`

`Uri.parse("fr://lab/demo/recorder?autostart=true")` 拆解后：

```
uriStr        = "fr://lab/demo/recorder?autostart=true"   // 带 query，不再等于纯 path
uri.authority = "lab"
uri.path      = "/demo/recorder"                          // 不含 authority
```

所以带 query 时任何一个 `==` 都匹配不上，`handleIntent` 静默 drop（logcat 里连 `navigateToXxx` 都没有）：

```kotlin
// ❌ 三个 == 全 miss
uriStr == "fr://recorder" || uriStr == "fr://lab/demo/recorder" ||
    uri.path == "/lab/demo/recorder" -> { … }

// ✅（MainActivity 现行写法）
uriStr == "fr://recorder" || uriStr.startsWith("fr://lab/demo/recorder") ||
    uri.path == "/demo/recorder" -> { … }
```

**`uri.path` 的第二个坑**：`Uri.path` 是 authority **之后**的段，`fr://lab/demo/recorder` 的 path 是 `/demo/recorder`，写 `"/lab/demo/recorder"` 永远匹配不到。

> 现存死条件（2026-12 核实）：clock 分支里还留着 `uri.path == "/lab/demo/clock"`，永不命中；`startsWith` 已覆盖，无害，但**不要照抄这条**。

## 必踩坑 2：更具体的 prefix 分支必须前置

`when` 是顺序匹配的，prefix 匹配会吞掉子路径：

```kotlin
// ❌ fr://clock/widget-toggle 会被下面的 startsWith("fr://clock") 抢走
uriStr.startsWith("fr://clock") -> notifyNavigateToClock()
uriStr.startsWith("fr://clock/widget-toggle") -> notifyNavigateToClockWidgetToggle()

// ✅ 具体分支在前（MainActivity 现行顺序）
uriStr.startsWith("fr://clock/widget-toggle") -> widgetChannel.notifyNavigateToClockWidgetToggle()
uriStr.startsWith("fr://clock") || uriStr.startsWith("fr://lab/demo/clock") ||
    uri.path == "/lab/demo/clock" -> widgetChannel.notifyNavigateToClock()
```

加任何带子路径的新深链时，先检查它会不会被已有的 prefix 分支吞掉。

## 必踩坑 3：防重复堆叠（CLEAR_TOP 语义）

`FrNavigator.handle()` 走 CLEAR_TOP：目标路由已在栈中（**任意深度**）→ `popUntil` 把已存在实例提到栈顶，不再 push；不在栈中 → 正常 push。栈内容由 `FrRouteStack`（NavigatorObserver，注册在 `MaterialApp.navigatorObservers`）跟踪。

```dart
final routeName = '/fr/${match.authority}/${match.path}';
if (frRouteStack.containsName(routeName)) {
  nav.popUntil((route) => route.settings.name == routeName || route.isFirst);
  return;
}
nav.push(MaterialPageRoute(
  settings: RouteSettings(name: routeName),
  builder: (_) => target,
));
```

`route.isFirst` 是保险：Observer 与栈漂移时最多 pop 到根页，不会清空调。

**为什么不能只探查栈顶**：旧实现只查栈顶——widget 交替点不同入口、或目标页之上压了其他页面时，同一页面被反复 push，「返回手势要折叠多次才能退出」。

## PendingIntent requestCode 规则

| 场景 | requestCode | 原因 |
|---|---|---|
| `getBroadcast` / `getService`（同进程内分发） | **必须** `appWidgetId`（或 `appWidgetId + 偏移`） | 否则多实例共享同一个 Intent |
| `getActivity`（走系统启动器） | 0 可用；本项目统一用 `appWidgetId` | 系统按 data + component 区分 |
| 同一 widget 内多个 `getActivity` | **必须互不相同** | 否则互相覆盖——时钟 toggle 用 `appWidgetId + 1000` 就是为此 |

一律 `PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE`（Android 12+ 漏 IMMUTABLE 直接 `IllegalArgumentException`）。

## 给新 widget 加跳转的 SOP

1. **Provider** 里写完整深链：`data = android.net.Uri.parse("fr://lab/demo/<slug>")`（slug 必须等于 `DemoPage.slug`），绑到 layout 上真实存在的 id（见《Ga04-Widget样式规范》铁律 6 的 id 契约）。
2. **WidgetChannel.kt** 加三件套，缺一就会出现「日志说 invoke 了但 Flutter 端没命中」：
   ```kotlin
   "navigateToXxx" -> { onNavigateToXxx?.invoke(); result.success(null) }   // ① when 分支
   var onNavigateToXxx: (() -> Unit)? = null                                // ② 回调字段
   fun notifyNavigateToXxx() { channel.invokeMethod("navigateToXxx", null) } // ③ 主动通知
   ```
3. **MainActivity.handleIntent** 加 `when` 分支（用 `startsWith`，注意与已有 prefix 的先后顺序），**FrMethodChannelTranslator.translate** 加一行 case 翻译成内部 `fr://` URL。`main.dart` 与 `bootstrap_routes.dart` 都不动。

## 错误案例

| 错误操作 | 实际后果 | 正确做法 |
|---|---|---|
| widget 点击 Intent data 写 `"fr://lab"` | 进 Lab 首页，用户要多点一次 | 写完整深链 `fr://lab/demo/{slug}` |
| 带 query 的 URI 用 `==` 精确匹配 | 全 miss，`handleIntent` 静默 drop，只进首页 | `startsWith(prefix)` 兜底 query |
| `uri.path == "/lab/demo/recorder"` | path 不含 authority，永不命中 | 写 `/demo/recorder` 或省略 path 分支 |
| 具体子路径分支放在宽 prefix 之后 | 被 prefix 吞掉，toggle 跳到了普通 clock 页 | 具体分支前置 |
| 改了 `WidgetChannel.kt` 忘改 `handleIntent` / translator | 三处不成套：invoke 了但 Flutter 不进栈 | 三件套 + 两处 case 一起改 |
| translator 翻成 `fr://lab` 而不是最终路由 | 命中 `LabIndexHandler`，进首页 | 翻译结果必须与 `bootstrap_routes.dart` 注册的 authority 对齐 |
| 只改原生 URI 或只改内部路由 | 一侧改了另一侧没改，深链失效 | 按「两段式 URL」表成对改 |
| 直接 `Navigator.pushNamed` 绕过 FrNavigator | 失去防重复堆叠 / 错误提示 / 与 `fr://` 体系的一致性 | 统一 `FrNavigator.handle(context, frUrl)` |
| 同一 widget 两个 `getActivity` 用同一 requestCode | 互相覆盖，点 A 触发 B | 用不同偏移（如 `appWidgetId + 1000`） |
| 漏 `FLAG_IMMUTABLE`（Android 12+） | `IllegalArgumentException`，widget 完全无法点击 | `FLAG_UPDATE_CURRENT or FLAG_IMMUTABLE` |
| 改完不删桌面旧 widget 实例 | 改 `Intent.data` 通常无需重添；但改 manifest / layout 必须删 | 见《Ga04-Widget样式规范》「改完后的强制操作」 |

## 验证出口

```bash
cd android && ./gradlew :app:compileDebugKotlin     # Kotlin 三处改动编译过
flutter analyze 2>&1 | grep -i error               # translator / handler 侧
adb shell am start -a android.intent.action.VIEW -d "fr://lab/demo/clock"   # 冷启动拉起
```

装机检查：

- [ ] `WidgetChannel.kt` 三件套齐全（when 分支 / `onNavigateToXxx` 字段 / `notifyNavigateToXxx()`）
- [ ] `handleIntent` 分支与 method name 一致；带 query 的用 `startsWith`；具体子路径分支在宽 prefix 之前
- [ ] `FrMethodChannelTranslator.translate` 有对应 case，翻译结果与 `bootstrap_routes.dart` 对齐
- [ ] **冷启动**：kill app → 点 widget → 直达目标页（不经过 Lab 首页）
- [ ] **温启动**：app 在后台 → 点 widget → 直达目标页，不堆叠新实例
- [ ] **返回手势**：进入目标页按一次 back 回到主屏，不是再 pop 一层同名页
- [ ] 时钟 toggle 按钮进的是 `fr://clock/widget-toggle` 而不是普通 clock 页
