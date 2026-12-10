# UI 原型台（浏览器）

一个**不启动真实 App 启动链**的 Flutter Web 入口，用来快速搭 UI 原型、调视觉和手感。
它只依赖 Flutter / 项目主题 / `core/ui`，不碰 Hive、SQLite、MethodChannel、Rive、网络。

同目录下还有两个「正式页面 + 假数据」的调试台，见文末
[§正式页面调试台](#正式页面调试台calendar_lab)。

## 启动

```bash
flutter run -d chrome -t lib/dev/ui_lab/main.dart
```

- 改代码后终端按 `r` 热重载；按 `R` 热重启。
- 只想验证能否编译：

```bash
flutter build web --release -t lib/dev/ui_lab/main.dart
```

## 目录

```text
lib/dev/
├── ui_lab/                   # 原型台（本文主体）
│   ├── main.dart             # 浏览器入口
│   ├── ui_lab_app.dart       # MaterialApp + UiLabScope（主题）
│   ├── ui_lab_home.dart      # 原型索引 / 运行说明 / 主题切换
│   ├── ui_lab_prototype.dart # 原型注册表 kUiLabPrototypes
│   ├── ui_lab_preview.dart   # 全屏预览 + 比例 / 缩放 / 隐藏工具栏
│   └── prototypes/
│       ├── blank_canvas/     # 新原型的起点
│       ├── calendar/         # 正式 CalendarPage + 内存假数据
│       └── swipe_shell/      # 左右滑外壳 + 调参面板
└── calendar_lab/             # 日历独立调试台（见文末）
    ├── main.dart             # 浏览器入口（URL 直达页签）
    ├── calendar_lab_app.dart # URL 参数 + Riverpod 假数据注入
    └── calendar_lab_repository.dart # 可写内存仓储 + 种子数据
```

## 新增一个原型

1. 复制 `prototypes/blank_canvas/` 为 `prototypes/<name>/`，改页面与假数据。
2. 在 `ui_lab_prototype.dart` 的 `kUiLabPrototypes` 里加一条。
3. 保存，终端按 `r`。

原型页拿到的 `context` 来自预览画布内部：**默认手机比例 390×844**；切到自适应时
`MediaQuery.size` 等于当前可用窗口尺寸；其它比例模式是 `844 × 比例` 的逻辑尺寸，
不是浏览器窗口尺寸。这样同一份原型既能按手机比例看细节，也能切自适应测响应式。

## 全屏预览与比例

点开原型后按窗口高度占满，不再套小设备框。Flutter 主要调手机，所以默认是
**手机比例（390×844），按可用高度缩放到最大**。手机屏幕有圆角边界，原型内容
在屏幕内裁切，不会溢出到画布。底部工具栏：

- **比例**：手机（默认）/ 自适应（铺满窗口，测响应式）/ 9:16 / 3:4 / 1:1 / 16:9 / 自定义滑杆
- **缩放**：50%–150%，「适应」回到 100%；放大超出窗口的部分裁掉，方便看细节
- **隐藏工具栏**：把整块窗口让给原型；右下角小按钮恢复

比例 / 缩放只影响预览，不改原型内部的逻辑尺寸来源。

## 当前原型：左右滑外壳

**交互内核**在 `lib/core/ui/global/swipe_shell/`：

```dart
SwipeRevealShell(
  controller: shellController,
  style: const SwipeRevealStyle(),
  sideBuilder: (context, controller) => SidePanel(...),
  mainBuilder: (context, controller) => MainCard(...),
)
```

- 收起态右滑拉出侧栏，展开态左滑推回；拖动 1:1 跟手。
- 方向闸门：反方向不接管（左滑删除行、胶囊条回滚）。
- 横向占优闸门：竖滑 / 斜滑交给内容自己的滚动识别器。
- 拖动期冻结主卡（停惯性 + `AbsorbPointer`），松手按速度或位置归位。
- 业务（侧栏内容、选中页、回退栈）不进容器，由宿主提供。

沙箱保持原设计：**左侧列表在下层、视觉次级；右侧主卡在上层、是主面板**。
主卡右移只是把下层列表露出来，不做侧栏覆盖；内容在固定手机比例内硬裁切，
超出屏幕的部分不显示。

侧栏宽度响应式对齐豆包，按「增长顺序」分配：

1. 主卡永远先保底 `mainPeekWidth`（默认 56dp）——只露左上角菜单钮一竖条；
2. 窗口变宽时**先长侧栏**，直到正常显示宽度 `maxSideWidth`（默认 420）；
3. 侧栏到顶后，剩余空间才全部给主卡。

也就是窄屏 = 侧栏吃满、主卡一竖条；宽屏 = 侧栏固定 420、右侧全留。
不会出现左右同时扩展。

展开（含拖动中）时主卡随进度**变浅**——用 `ColorScheme.surface` 盖在主卡内容上
（`mainVeilAlpha`，默认 0.18），内容向背景色靠拢而不是被压暗；同时冻结内部
滚动与点击，避免误操作；点主卡仍可收起。

主卡左缘带两层投影（贴边小阴影 + 大而虚的抬升阴影），表达「右侧正文在上、
左侧列表在下」的层级，参数见 `SwipeRevealStyle.shadow*`。

**每帧只做合成 + 一次纯色填充**（拖动 1:1 跟手必须 60fps）：

- 投影 / 卡面内容各自一层 `RepaintBoundary`，光栅各生成一次——模糊投影
  （blur 40）不再逐帧重画，这是原先掉帧的主因；
- 每帧只改最外层 `Transform.translate`（位移）与遮罩的实色 alpha
  （一次全屏圆角 fill，比 `Opacity` 的 `saveLayer` 便宜），侧栏用
  `Opacity`+`Transform.scale` 做合成层动效；
- 投影随 `t > 0` 整体显隐，**不做逐帧 Opacity**；
- 各层带稳定 `Key`：投影 / 遮罩进出时卡面元素身份不变，不被迫重录光栅；
- 主卡内容作为 `AnimatedBuilder` 的 `child` 只建一次，不进每帧重建；
- 主卡外层刻意**不包** `RepaintBoundary`——遮罩每帧都在变，包边界等于
  每帧上传一整张全屏纹理，反而更贵。

### 正式消费方：AI 助手

`lib/screens/ai/ai_container.dart` 已改用 `SwipeRevealShell`，业务只剩选页、
回退栈与菜单。内容模型同源：`kAssistantEntries` 每项同时描述
「侧栏怎么列」与「正文渲染什么」。

| 字段 | 作用 |
|---|---|
| `id` | 稳定标识（选中态 / 菜单 / 测试按 id 匹配） |
| `inSidebarList` | 是否进左侧栏列表；`false` = 只作为正文页（如「设置」） |
| `menu` | 顶栏「更多」菜单项（纯数据） |

侧栏底栏的「设置」「系统消息」不是 push 路由，而是把正文主卡切到对应条目
（`kAssistantSettingsId` / `kAssistantSystemId`），左右滑依然能唤出侧栏。

原型面板里的假栏目刻意覆盖三种手势竞争：

| 栏目 | 验证点 |
|---|---|
| 对话 | 长列表：拖动期冻结 + 惯性停止 |
| 灵感 | 横向胶囊条：内层识别器优先于外壳 |
| 收件箱 | 左滑删除：收起态不被外壳抢走 |
| 空栏目 | 空状态在卡片内的排布 |
| 说明 | 交互契约清单 |

顶部「调参」或侧栏底部「调参面板」可实时改：侧栏正常宽度、主卡最小露出、主卡圆角、
展开态变浅、侧栏入场收缩、最低不透明度、投影强度、归位时长、甩动阈值、越界阻尼、
归位曲线、主题。

沙箱起点与容器默认一致（`maxSideWidth` 420 / `mainPeekWidth` 56）：
`SwipeRevealStyle` 的默认值就是原型台定稿的标准，AI 外壳直接取默认值，
不再各自维护一份「第 N 轮反馈」的常量。

## 正式页面调试台（calendar_lab）

日历这类「页面本体已经很复杂」的模块，**不复制一份 UI 到 `lib/dev`**：复制会让
后续每次修改都要改两处，原型和实际页面立刻分叉。做法是**页面本体用正式实现，
只把存储换成内存假数据**：

```bash
flutter run -d chrome -t lib/dev/calendar_lab/main.dart
```

URL 直达（query 优先，也认 `#week` 这类手敲 hash）：

| 参数 | 作用 |
|---|---|
| `?tab=year\|month\|week\|day\|agenda` | 首个页签（默认 month） |
| `?collapsed=1` | 月页初始收成单周 |
| `?dark=1` | 暗色主题 |

工作原理：`CalendarLabApp` 用 `ProviderScope` 覆盖
`sqliteCalendarRepositoryProvider` / `sqliteSettingsRepositoryProvider`。
`CalendarPage._bindStorage` 读到非 null 的 override 就直接使用，**不会**去
打开 SQLite / Hive——浏览器里没有任何平台实现，这是能直接跑起来的前提。

假数据仓储 `CalendarLabRepository` 是**可写的内存实现**，不是只读桩：
增删改、勾选完成都会真实生效，语义对齐 `SqliteCalendarRepository`
（跨天任务出现在每一天、`taskDateKeysBetween` 的 `end` 含当天、全天优先 →
未完成优先 → 开始时间）。种子数据覆盖泳道重叠、全天、已完成、跨零点、
其它月份（年视图标记）。

同一份页面也注册在原型台里（`prototypes/calendar/`），走原型台的比例 / 缩放工具栏；
`calendar_lab` 是独立入口，占满整个窗口，适合专心调日历。

## 约束

- **只用假数据**：原型阶段不接真实 API / 存储；定稿后再替换数据源。
- **主题走 `ColorScheme` / `design_tokens`**：不写裸 hex，边界强调只由描边承载。
- **先查 `lib/core/ui/`**：已有按钮 / 导航 / 弹层 / 空态直接复用，不要在原型里再造。
- **交互沉淀到 `core/ui`**：只属于某个原型的 UI 留在 `prototypes/`；换模块还要用的
  交互抽到 `lib/core/ui/global/<类别>/` 或 `lib/core/ui/<域>/`，再让原型消费。

## 验证

```bash
flutter analyze lib/dev/ui_lab lib/dev/calendar_lab lib/core/ui/global/swipe_shell
flutter test test/core/ui/swipe_reveal_shell_test.dart
flutter test test/lab/ui_lab_test.dart test/lab/calendar_lab_test.dart
flutter build web --release --pwa-strategy=none -t lib/dev/ui_lab/main.dart
flutter build web --release --pwa-strategy=none -t lib/dev/calendar_lab/main.dart
```

> 两次 `flutter build web` 会改写 `linux/` `macos/` `windows/` 下的
> `generated_plugin_registrant.*` / `generated_plugins.cmake`，提交前用
> `git checkout --` 还原这五个文件。

## 下一步

1. 在原型台里逐项对比视觉增强（越界阻尼、回弹曲线、遮罩等），定稿参数。
2. AI 外壳已在 `lib/screens/ai/ai_container.dart` 消费 `SwipeRevealShell`；
   后续视觉调整先改 `SwipeRevealStyle` 默认值，再回原型台与 AI 页两处复验。
3. 回归 AI 外壳 0 / 0.5 / 1 三档视觉、甩动阈值、方向闸门、冻结与点按收起。