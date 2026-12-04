---
name: Ga03-Widget标签与Manifest
description: Android AppWidget 的 picker label、Manifest 注册与资源目录约定——每个 receiver 独立 android:label、appwidget-provider 补齐 description/previewLayout、widget 资源放哪、intent-filter 的真实必要性与现状、纯跳转型 widget 的最简实现、autostart 的 pending-flag 模式、编译闸门与「编译通过 ≠ launcher 能 inflate」。widget 在 picker 里分不清、资源改动不生效、新增 widget 注册时读。
---

# 桌面小组件 Picker Label、Manifest 与资源管理

> **何时读**：新增一个 widget（Provider / receiver / `appwidget-provider` / 资源）；用户反馈「picker 里全是『小豆子』分不清哪个是哪个」、「改了资源但 picker / 桌面没生效」。外观与布局见《Ga04-Widget样式规范》，数据同步见《Ga01-桌面Widget实时同步》，点击跳转见《Ga02-Widget点击深链》。

## 铁律 1：每个 widget receiver 必须有独立 `android:label`

widget picker 的 label 来自 `<receiver>` 的 `android:label`；省略就 fallback 到 application 的 `app_name`，四个 widget 全部显示「小豆子」。

```xml
<!-- ❌ picker 里全部显示「小豆子」 -->
<receiver android:name=".native.widget.ClockWidgetProvider" android:exported="true">…</receiver>

<!-- ✅ -->
<receiver
    android:name=".native.widget.ClockWidgetProvider"
    android:label="@string/widget_label_clock"
    android:exported="true">
    <intent-filter>
        <action android:name="android.appwidget.action.APPWIDGET_UPDATE" />
    </intent-filter>
    <meta-data
        android:name="android.appwidget.provider"
        android:resource="@xml/clock_widget_info" />
</receiver>
```

命名规范：**`小豆子 · <功能>`**（中点两侧各一个空格），与 `app_name` 视觉对齐；string 统一放 `android/app/src/main/res/values/strings.xml`：

```xml
<string name="widget_label_clock">小豆子 · 时钟</string>
<string name="widget_label_timetable">小豆子 · 课表</string>
<string name="widget_label_notion">小豆子 · 拍照</string>
<string name="widget_label_recorder">小豆子 · 录音</string>
<string name="widget_description_clock">桌面时钟 / 倒计时</string>
```

## 铁律 2：`appwidget-provider` 必须配齐 `description` + `previewLayout`

`android:description` 是 picker 里 label 下方的一行说明，`android:previewLayout` 是右侧预览缩略图。两者不影响功能，但决定用户对 widget 的第一印象。四个 widget 当前都已配齐（`res/xml/*_widget_info.xml`），新增时照抄。

`previewLayout` 开发期直接复用 `initialLayout`；要单独做「静态展示态」也可以（去掉运行态元素）。

## 铁律 3：widget 资源目录约定

| 资源 | 位置 | 约定 |
|---|---|---|
| 布局 | `res/layout/<slug>_widget.xml` | 只用 RemoteViews 白名单类（见《Ga04-Widget样式规范》铁律 0） |
| 图标 / 底板 / 单元格 | `res/drawable/w_*.xml` | 线性 vector；颜色引用 `@color/w_*` |
| 颜色 token | `res/values/colors.xml` + `res/values-night/colors.xml` | `w_*` 前缀，明暗两套同名 |
| 单元格样式 | `res/values/styles.xml` 的 `TimetableCell` | 课表 35 个 cell 共用 |
| picker 元数据 | `res/xml/<slug>_widget_info.xml` | min/targetCell/resizeMode/description/previewLayout |
| 文案 | `res/values/strings.xml` | `widget_label_<slug>` / `widget_description_<slug>` |

## 铁律 4：intent-filter 的必要性与现状

**显式 Intent 不需要 intent-filter**：刷新按钮用 `Intent(context, XxxWidgetProvider::class.java)` 构造 `PendingIntent`，系统按 component 直接派发。只有改用隐式广播（`Intent(ACTION)` + `sendBroadcast`）才需要 `<action>`。

现状（`AndroidManifest.xml`，2026-12 核实）——**不是全部都只声明 `APPWIDGET_UPDATE`**：

| receiver | intent-filter action |
|---|---|
| `ClockWidgetProvider` | `APPWIDGET_UPDATE` |
| `TimetableWidgetProvider` | `APPWIDGET_UPDATE` + `io.github.xiaodouzi.fr.action.TIMETABLE_WIDGET_REFRESH` |
| `NotionWidgetProvider` | `APPWIDGET_UPDATE` |
| `RecorderWidgetProvider` | `APPWIDGET_UPDATE` + `io.github.xiaodouzi.fr.action.RECORDER_WIDGET_RECORD` |

课表与录音的刷新走显式 Intent，这两个自定义 action 属于冗余声明（无害）。**新增 widget 不必加自定义 action**；要加就记住：真正生效的是显式 component Intent，不是 filter。

## 铁律 5：纯跳转型 widget 不需要三层兜底

三层兜底（L1 原生自走 / L2 状态切换推送 / L3 原生重算）是为**带实时值的 widget** 设计的。纯跳转 widget（拍照 / 录音）：

- 不需要 Timer / Provider 数据 / `ACTION_REFRESH` 广播
- 只需 `PendingIntent.getActivity(ACTION_VIEW + fr://… + FLAG_IMMUTABLE)`
- 只实现 `onUpdate`

```kotlin
internal fun updateAppWidget(context: Context, mgr: AppWidgetManager, id: Int) {
    val views = RemoteViews(context.packageName, R.layout.recorder_widget).apply {
        val openIntent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = android.net.Uri.parse("fr://lab/demo/recorder?autostart=true")
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPi = PendingIntent.getActivity(
            context, id, openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        setOnClickPendingIntent(R.id.widget_root, openPi)
        setOnClickPendingIntent(R.id.widget_record_btn, openPi)
    }
    mgr.updateAppWidget(id, views)
}
```

## 铁律 6：autostart 用 pending flag + 页面 mount 后消费

widget 点击要「进页面并立即做某事」时，handler 在 push 阶段调 controller 会踩三连坑：controller 还没 attach、UI 没 mount、权限没 probe。**现行实现是标记 + 页面消费两步**：

| 步骤 | 录音 | 时钟 toggle |
|---|---|---|
| ① 标记 pending | `markRecorderAutoStart()`（`recorder_page.dart`） | `markClockWidgetTogglePending()`（`clock_demo.dart`） |
| ② handler 只标记、不调 controller | `RecorderHandler` → `_RecorderDeepLinkPage(autostart:)` | `ClockWidgetToggleHandler.build()` 里标记后 `return const ClockDemoPage()` |
| ③ 页面就绪后消费一次 | `consumeRecorderAutoStart(_controller)`（内部清 flag，防 rebuild 重复触发） | `ClockDemoPage.didChangeDependencies` 消费 → `toggleLatestClock()` |

要点：**消费函数自己清 pending flag**，不要靠外部 bool 记账；handler 里绝不能直接 `await controller.start()`。

## 铁律 7：编译闸门 —— `flutter analyze` 查不到 Android 资源

```bash
cd android && ./gradlew :app:processDebugResources :app:compileDebugKotlin   # 快速闸门，1.5~2.5 分钟
flutter build apk --debug                                                   # 完整：资源合并 + manifest lint
```

`strings.xml` 里 `widget_label_recorder` 拼错、`appwidget-provider` 引用了不存在的 string、layout 引用了不存在的 drawable——这些只在资源合并阶段报错，analyze 一律看不见。

**但编译通过 ≠ launcher 能 inflate**：布局里用了 RemoteViews 白名单外的类（裸 `<View>` 等）时，编译与 lint 全绿，桌面照样显示「无法加载小部件」。这类问题只有装机暴露，见《Ga04-Widget样式规范》铁律 0 与「验证出口」。

## 铁律 8：改完 manifest / `appwidget-provider` / layout 必须删旧实例

launcher 缓存旧 metadata（label、min/targetCell、布局）。改完重装 APK 后，桌面上已存在的实例仍是旧的——必须**长按删除 → 从 picker 重新添加**。

## 错误案例

| 错误操作 | 实际后果 | 正确做法 |
|---|---|---|
| `<receiver>` 不写 `android:label` | picker 里全部 fallback 成「小豆子」 | 每个 receiver 独立 `widget_label_<slug>` |
| `widget_label_xxx` 拼写错 | picker 显示 app_name，不报错 | 跑资源合并闸门触发 lint |
| `appwidget-provider` 缺 `description` / `previewLayout` | picker 里无说明、缩略图空白 | 四个 widget 一次性配齐 |
| 只跑 `flutter analyze` | 资源 / manifest 错误完全查不出 | 加跑 gradle 快速闸门与 `flutter build apk --debug` |
| 以为「编译通过就没事」 | 裸 `<View>` 等白名单外类编译全绿，桌面「无法加载小部件」 | 装机重加四个 widget 逐一确认能加载 |
| 只改 manifest 不删旧实例 | launcher 用缓存 metadata，看不到新效果 | 长按删除后重新添加 |
| 给纯跳转 widget 套三层兜底 | 无谓的 Timer / 广播 / prefs 写入 | 只实现 `onUpdate` + `PendingIntent` |
| handler 直接 `await controller.start()` | controller 未 attach / UI 未 mount / 权限未 probe | pending flag + 页面消费 |
| 以为刷新广播必须加 intent-filter | 冗余声明（无害） | 显式 component Intent 不需要 filter |

## 验证出口

```bash
cd android && ./gradlew :app:processDebugResources :app:compileDebugKotlin
flutter build apk --debug
```

装机检查：

- [ ] 四个 `<receiver>` 都有独立 `android:label`
- [ ] 四个 `appwidget-provider` 都有 `android:description` + `android:previewLayout`
- [ ] picker 里显示「小豆子 · <功能>」+ 下方 description
- [ ] **删掉旧实例重新添加，四个 widget 全部能加载**（不显示「无法加载小部件」）
- [ ] 点 widget → 直达 `fr://` 命中的具体页面；带 `?autostart=true` 的在页面 mount 后自动触发动作
- [ ] 时钟 toggle 按钮触发的是 toggle，不是普通进页

## 新增 widget 的注册 SOP

1. `strings.xml` 加 `widget_label_<slug>` + `widget_description_<slug>`。
2. `res/xml/<slug>_widget_info.xml` 写 `appwidget-provider`（尺寸三条件见《Ga04-Widget样式规范》铁律 3）。
3. `AndroidManifest.xml` 加 `<receiver android:label="@string/widget_label_<slug>" android:exported="true">` + `APPWIDGET_UPDATE` filter + `appwidget.provider` meta-data。
4. `res/layout/<slug>_widget.xml` 写布局（只用白名单类），`res/drawable/w_*` 补图标与底板，颜色走 token。
5. `kotlin/.../native/widget/<Slug>WidgetProvider.kt` 写 Provider，绑 id 与 PendingIntent（跳转见《Ga02-Widget点击深链》SOP）。
6. 跑两条编译闸门 → 装机删旧实例重加 → 按上面的装机清单逐项确认。
