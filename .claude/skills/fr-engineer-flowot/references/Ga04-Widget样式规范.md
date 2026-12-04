---
name: Ga04-Widget样式规范
description: Android AppWidget 的布局与视觉规范——RemoteViews 类白名单（裸 View 会让 widget 显示「无法加载小部件」）、颜色 token 化（values + values-night 双套）、禁 emoji、1×1 的 manifest 三条件、布局骨架、去色块的视觉基线、layout id 与 Kotlin R.id 的契约，以及改完必删旧实例。写或改 widget 布局/图标/配色、排查 widget 显示异常或 launcher 兼容问题时读。
---

# 桌面小组件样式与布局规范

> **何时读**：要写或改 widget 的 layout / drawable / 配色 / 图标；要新增一个 widget；或排查「无法加载小部件」、「widget 太大 / 不支持 1×1」、「某些 launcher 看不到」、「widget 塑料感 / 太白 / 太花」。本页是 widget 外观与布局的唯一事实源，数据同步见《Ga01-桌面Widget实时同步》，注册与 label 见《Ga03-Widget标签与Manifest》。

## 铁律 0：layout 里只能用 RemoteViews 白名单内的类

**裸 `<View>` 不在白名单里。** 用它的 widget 在部分 OEM launcher 上 inflate 直接失败，桌面表现为「无法加载小部件」/「Problem loading widget」——而且是**部分** widget 坏、另一些正常（取决于哪个布局用了它），极易误判成资源或 Kotlin 问题。

白名单（官方 "Supported Views"）：

| 类别 | 可用 |
|---|---|
| 布局 | `FrameLayout` `LinearLayout` `RelativeLayout` `GridLayout` |
| 控件 | `AnalogClock` `Button` `Chronometer` `ImageButton` `ImageView` `ProgressBar` `TextView` `ViewFlipper` `ListView` `GridView` `StackView` `AdapterViewFlipper` `ViewStub` |

**要「纯色块 / 圆点 / 分隔线」**：用 `ImageView` + `android:background="@drawable/xxx"`，不要用 `<View>`、`<Space>`、`CheckBox` 等。

```xml
<!-- ❌ 部分 launcher 直接「无法加载小部件」 -->
<View android:layout_width="6dp" android:layout_height="6dp"
      android:background="@drawable/w_dot" />

<!-- ✅ 圆点 -->
<ImageView android:layout_width="6dp" android:layout_height="6dp"
           android:scaleType="fitCenter"
           android:background="@drawable/w_dot" />

<!-- ✅ 1dp 分隔线 -->
<ImageView android:layout_width="match_parent" android:layout_height="1dp"
           android:scaleType="fitXY"
           android:background="@drawable/w_row_divider" />
```

同理，`RemoteViews.setInt/setString` 反射调用的**方法名必须真实存在于该 View 上**，否则 apply 时抛 `ActionException`，症状同样是「无法加载小部件」。`setInt(id, "setBackgroundColor", …)` / `setInt(id, "setBackgroundResource", …)` 是可行的（`View` 上的方法，`ImageView` 继承）。

> 2026-12 实战：时钟 widget 的状态圆点与课表 widget 的行分隔线最初写成 `<View>`，两个 widget 同时「无法加载小部件」，而只用 `ImageView`/`TextView` 的拍照、录音 widget 正常——换成 `ImageView` 后恢复。**编译通过不代表 launcher 能 inflate，这类问题只有装机才暴露。**

## 铁律 1：颜色只走 token，禁硬编码 hex

widget 颜色统一放两处，layout / drawable / Kotlin 全部引用它们：

| 文件 | 作用 |
|---|---|
| `android/app/src/main/res/values/colors.xml` | 浅色 token（`w_*` 前缀） |
| `android/app/src/main/res/values-night/colors.xml` | 深色覆盖，同名 |

```xml
<!-- values/colors.xml -->
<color name="w_surface">#F7F7F5</color>          <!-- widget 底：暖灰白，不用纯白 -->
<color name="w_surface_sunken">#EFEFEC</color>   <!-- 凹陷区 / 按钮底 -->
<color name="w_stroke">#14000000</color>          <!-- 8% 黑，极细描边 -->
<color name="w_divider">#0F000000</color>         <!-- 6% 黑，分隔线 -->
<color name="w_text_primary">#1B1C1E</color>
<color name="w_text_secondary">#5A5E63</color>
<color name="w_text_tertiary">#8E9196</color>
<color name="w_accent">#2F5D8A</color>            <!-- 唯一强调色 -->
<color name="w_state_running">#2E7D5B</color>    <!-- 状态色只落在圆点/文字上 -->
```

- **Kotlin 侧用 `ContextCompat.getColor(context, R.color.w_xxx)`**，不要写 `0xFF……toInt()`——否则深色模式下不会跟着切。
- 旧代码里的硬编码**显示色**（`0xFFEEEEEE`、`0xFF1976D2`、`0xFF4CAF50` 等）已全部替换，新增颜色一律先加 token。
- 深色 token 不是「把浅色加黑」，而是整体降一层表面 + 提亮文字与强调色以保对比度。
- **例外：查找键不是显示色**。`TimetableWidgetProvider` 里的 `COURSE_PALETTE`（8 个 `0xFF……toInt()`）必须与 Dart 端 `timetable_widget_colors.dart` 的 hex 逐字一致——它只用来把 Dart 传来的颜色**映射到** `w_cell_0..7` drawable，真正上屏的颜色在 drawable 里。这段不要"顺手 token 化"，改了两端对不上就全回退成空格。

## 铁律 2：永远不要在 widget 内用 emoji

OEM 字体不一致会让同一 emoji 在不同设备渲染成完全不同的图形，严重的显示为豆腐块（□）。

| 需求 | 做法 |
|---|---|
| 图形 icon | vector drawable（自己控色与线宽） |
| 文字说明 | 直接写中文/英文文字 |
| 状态符号 | `w_state_*` 色的圆点，或 vector |

本项目图标统一线性风格：24dp 画布、`strokeWidth` 1.6~1.9、圆头圆角、颜色引用 `@color/w_text_*`。

## 铁律 3：支持 1×1 必须满足 manifest 三条件（三个一起改）

单独改一个没用（Google Issue Tracker #296924921）：

```xml
<appwidget-provider xmlns:android="http://schemas.android.com/apk/res/android"
    android:minWidth="40dp"              <!-- ① 系统硬下限，不要再大 -->
    android:minHeight="40dp"
    android:minResizeWidth="40dp"
    android:minResizeHeight="40dp"
    android:targetCellWidth="1"          <!-- ② 明确告诉 launcher 默认 1×1 -->
    android:targetCellHeight="1"
    android:updatePeriodMillis="1800000"
    android:initialLayout="@layout/xxx_widget"
    android:previewLayout="@layout/xxx_widget"
    android:resizeMode="horizontal"      <!-- ③ 只允许横向 resize -->
    android:description="@string/widget_description_xxx"
    android:widgetCategory="home_screen">
</appwidget-provider>
```

- `minWidth/minHeight` 设 70dp 会在小 cell launcher（48~65dp）上被算成 2×1。
- `resizeMode` 含 `vertical` 会让 launcher 对高度做「最低 2 row」判定，直接过滤掉 1×1 候选。
- **已知硬约束**：即使三条件全满足，MIUI / OneUI 仍会判定为 1×2 占位，Pixel / Nova 才完美 1×1。工程上接受 1×2 占位，layout 内元素居中、贴底留白，视觉上「看起来小」。

## 铁律 4：布局骨架 —— 撑满 + 权重，禁 wrap_content 堆叠

| 场景 | 骨架 |
|---|---|
| 单交互元素（1×1 拍照 / 录音） | `FrameLayout` + `match_parent`，元素 `layout_gravity="center"` |
| 多元素（时钟 / 课表） | 根 `LinearLayout` `match_parent` + `orientation`，内容区 `layout_height="0dp"` + `layout_weight="1"`，内部用 `gravity` 定位 |

**绝不能用 `LinearLayout` + 一堆 `wrap_content` 子项**：小尺寸下被裁掉的部分**仍占行高**，widget 看起来偏大且内容被挤。行/列等分一律用 `layout_weight`（课表网格：`weightSum="7.4"`，首列节数 `0.4`，7 个课程列各 `1`）。

## 铁律 5：视觉基线 —— 去色块，靠留白与灰阶分层

塑料感的根因不是底色，而是**叠在浅底上的高饱和实心块**。当前基线：

| 元素 | 做法 | 不要 |
|---|---|---|
| widget 底 | `w_surface` 暖灰白 + `w_stroke` 1dp 描边 + 20dp 圆角 | 纯白 / 大圆角 + 粗描边 |
| 状态 | 6dp 圆点取状态色 + 次级灰文字 | tint 底 + 同色描边 + 同色字的彩色 pill |
| 课程格 | 课程色 22% alpha 的 tinted 底 + 深色字 | 实心色块 + 白字 |
| 空单元格 | 全透明，靠 1dp 行分隔线给结构 | 满屏 `#EEEEEE` 灰格 |
| 今日列 | 5% 强调色底 + 表头强调色文字 | 整列蓝底 + 表头蓝底白字 |
| 主操作 | 胶囊「图标 + 文字」按钮（`w_surface_sunken` 底） | 圆形纯图标按钮（点击后果不可读） |
| 次要操作 | 20dp 线性图标，退到 `w_text_tertiary` | 拿状态图标兼做刷新键（语义混用） |

两条容易踩的量化边界：

- **tinted 底与今日列必须拉开量级**：课程格 22%、今日列 5%。10% 时今日列会被误读成「这格有课」（课程色里本身有灰蓝）。
- **圆角 ≥ 20dp**：Android 12+ launcher 会按系统圆角裁切 widget，自绘圆角小于系统值会露出方角。

## 铁律 6：id 契约 —— layout 与 Provider 必须成对

`RemoteViews` 靠 `R.id.*` 定位，layout 改了 id 而 Provider 没改（或反之）就是静默失效或 `ActionException`。

| widget | layout | Provider 绑定的 id |
|---|---|---|
| 时钟 | `clock_widget.xml` | `widget_container`（主体点击）、`widget_title`、`widget_time` / `widget_time_chrono`（二选一）、`widget_status`、`widget_status_dot`、`widget_refresh`、`widget_toggle_btn` / `widget_toggle_icon` / `widget_toggle_label` |
| 课表 | `timetable_widget.xml` | `timetable_container`（主体点击）、`timetable_title`（点击=刷新）、`timetable_week`、`day_0..6`、`slot_0..4`、`cell_<slot>_<day>`（35 个） |
| 拍照 | `notion_widget.xml` | `widget_root`、`widget_capture_btn` |
| 录音 | `recorder_widget.xml` | `widget_root`、`widget_record_btn` |

改 id 的检查顺序：layout → `R.id.*` 引用 → `setInt` 反射的方法名 → 装机重加 widget。

## 改完后的强制操作

> ⚠️ 改完 manifest / `appwidget-provider` / layout 后，桌面上已存在的旧 widget 实例不会刷新 metadata。

必须**长按删除 → 从 widget picker 重新添加**，否则 launcher 继续用缓存的旧 `minWidth/Height/targetCell` 乃至旧布局，表现为「改了没生效」。这不是 bug，是 Android 的设计。

## 错误案例

| 错误操作 | 实际后果 | 正确做法 |
|---|---|---|
| 布局里用 `<View>` 当圆点/分隔线 | 部分 launcher inflate 失败 →「无法加载小部件」，且只有用了它的 widget 坏 | `ImageView` + `background`（铁律 0） |
| `setInt` 反射一个不存在的方法名 | apply 抛 `ActionException`，同样「无法加载小部件」 | 只调 View 上真实存在的方法 |
| 颜色硬编码 `0xFF……toInt()` | 深色桌面下 widget 亮一块 / 文字看不见 | `ContextCompat.getColor(R.color.w_*)`（铁律 1） |
| widget 内用 emoji（📷 🔄 ☀️） | MIUI/EMUI 可能渲染成方块或不一致图形 | vector 或纯文字（铁律 2） |
| `minWidth/minHeight` 设 70dp 想支持 1×1 | 小 cell launcher 自动算成 2×1 | 回到系统下限 40dp（铁律 3） |
| `resizeMode="horizontal\|vertical"` | launcher 过滤掉 1×1 候选 | 只设 `horizontal` |
| 多元素用 `LinearLayout` + `wrap_content` | 小尺寸下被裁部分仍占行高，widget 偏大 | `match_parent` + `layout_weight`（铁律 4） |
| 课程格用实心色块 + 白字、空格铺灰块 | 塑料感、信息层级被色块压过 | tinted 底 + 深色字、空格透明（铁律 5） |
| 今日列底色与课程格同量级 | 被误读成「这格有课」 | 今日列压到 5%，课程格 22% |
| 改 layout id 忘改 Provider | 静默失效或 `ActionException` | 按铁律 6 的清单成对改 |
| 改完不删旧实例 | launcher 用缓存 metadata，看不到新效果 | 长按删除后重新添加 |

## 验证出口

1. **快速闸门**（比整包快，1.5~2.5 分钟）：`cd android && ./gradlew :app:processDebugResources :app:compileDebugKotlin` —— 资源引用与 Kotlin 编译。
2. **完整闸门**：`flutter build apk --debug` —— 资源合并 + manifest lint。
3. **结构自检**：`grep -n "<View" android/app/src/main/res/layout/*_widget.xml` 应无输出（裸 `View` 禁令）。
4. **装机必查**（编译通过 ≠ launcher 能 inflate）：
   - [ ] 删掉桌面旧实例，从 picker 重新添加四个 widget，**全部能加载**（不显示「无法加载小部件」）
   - [ ] 1×1 的拍照 / 录音在目标 launcher 上的实际占位（1×1 还是 1×2）
   - [ ] 深色桌面下四个 widget 的底色与文字对比度正常
   - [ ] 时钟走字、课表今日列标记、状态圆点颜色正确
