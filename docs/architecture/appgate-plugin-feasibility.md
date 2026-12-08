# APPGate 外置为插件的可行性调研（任务 #59 · 第 5 轮）

> 结论先行：**"独立仓库 + 契约"和"运行时装卸"是两件难度完全不同的事，被捆在一起谈了。**
> 前者今天就能做、零平台风险；后者在 Android + Flutter + APK 分发这条链路上只有一条受支持的路：
> **把插件做成独立 APK（独立应用），fr 通过跨进程契约发现它**。其余机制要么依赖 Play 商店，
> 要么是 Dart 侧根本装不进来。

本轮只调研、不改代码。所有"实测"项都附了命令或文件行号；所有"未验证"项都标了 ❓。

---

## 1. 三个目标，拆开看

| 用户诉求 | 实际属于 | 难度 |
|---|---|---|
| appgate 独立仓库 | 源码组织 | 低（今天可做） |
| fr 插件页，可随时安装/删除 | 运行时代码加载 | **高（平台约束）** |
| 减小 fr 安装体积 | 构建产物 | 中（取决于是否真运行时装卸） |
| 后续 nxkv 等也插件化，fr 不必改版本 | 同上 | 高（同一个平台约束） |
| 只需确保契约格式 | 接口设计 | 低（但契约形态随机制变，见 §5） |

关键事实：**Flutter 的 Dart 代码是整程序 AOT 编译进 `libapp.so` 的，运行时没有加载新 Dart 代码的官方机制。**
所以"插件"若指"下载一段 Dart UI 装进 Lab"，在当前 fr（APK 分发、非 Play）上不成立。
这一条决定了后面所有取舍。

---

## 2. 现状实测：appgate 在 fr 里的耦合面

耦合面比想象中小，这是好消息——意味着"外置"的主要成本不在解耦，而在分发形态。

### 2.1 代码量

| 部分 | 规模 |
|---|---|
| Kotlin（`android/.../native/appgate/`，16 文件） | 3406 行 / 144,781 字节源码 |
| Kotlin 单测 | 5 个文件（Bus / HttpStream / MitmConfig / FailureCache / TlsPeek） |
| Dart（`lib/lab/demos/appgate/`，13 文件） | 2804 行 |
| Dart 入口 + 会话桥 | `appgate_demo.dart` + `appgate_session.dart` |
| Dart 测试 | 3 个文件（models / plaintext / capture_ui） |
| 文档 | `docs/appgate-https-mitm.md` |

### 2.2 fr 侧触点（逐项可核）

**Dart（`lab_bootstrap.dart` 是 appgate 目录外唯一 import 它的 Dart 文件）**

| 触点 | 用途 | 插件化后 |
|---|---|---|
| `lib/lab/lab_bootstrap.dart` | `registerAppGateDemo()` + `AppGateSessionBridge.start()` | 删除 |
| `lib/lab/lab_container.dart` | `DemoPage` / `DemoRegistry` / `DemoScope` 契约 | 插件不再实现它（跨进程） |
| `lib/lab/demo_session_host.dart` | session 级运行态镜像 | 失效，需改为跨进程状态查询 |
| `lib/core/theme/context/colors.dart` | 主题色 | 插件自带主题 |
| `lib/design_tokens/radius.dart` | 圆角 token | 插件自带 |
| `lib/core/ui/global/notification/main.dart` | 全局通知 | 插件自带 |

**Kotlin / 构建（5 处）**

| 触点 | 内容 |
|---|---|
| `MainActivity.kt:206` | `AppGateChannel(messenger, this).apply { setMethodCallHandler() }` |
| `MainActivity.kt:244` | `onActivityResult` 里 `REQ_PREPARE_VPN` 分支（VPN 授权回填） |
| `AndroidManifest.xml` | `BIND_VPN_SERVICE`(30)、`QUERY_ALL_PACKAGES`(33)、`FOREGROUND_SERVICE_SPECIAL_USE`(56)、`AppGateVpnService` 声明(182-196) |
| `android/app/build.gradle.kts:136-138` | `bcprov-jdk18on:1.78.1` + `bcpkix-jdk18on:1.78.1` |
| `android/app/src/debug/res/xml/network_security_config.xml` | **debug 构建信任用户安装 CA——专为验证 appgate 自签 Root CA 的解密链路**（release 不含此文件，文件头注释明说）——迁走或废弃 |

注：`test/lab/demo_session_host_test.dart:162,167` 里也出现 `'appgate'`，但只是字符串键（无 import），不构成代码触点——**是重命名时的地雷，不是迁移面**。

### 2.3 两个"顺带"的收益（比体积更值钱）

1. **第一方源码里 BouncyCastle 只有 appgate 用**：
   `grep -rl bouncycastle android/app/src/main --include=*.kt` 排除 appgate 目录后零命中。
   ⚠️ 这只排除了**第一方 Kotlin**，不能排除第三方 Maven 依赖**传递引入** BC（gradle 缓存里出现
   `bcutil-jdk18on` 本身就是传递结构的迹象）——"fr 删依赖"的结论以 E1 里的依赖树检查为准。
   依赖 jar 合计 **9.0 MiB**（bcprov 8.0MB + bcpkix 1.1MB；实测命令：
   `find ~/.gradle/caches/modules-2/files-2.1/org.bouncycastle -name "bc*-jdk18on-1.78.1.jar" -exec du -h {} +`）。
2. **`QUERY_ALL_PACKAGES` 只有 appgate 需要**（Android 11+ 枚举已安装应用做分应用解密）。
   这是 **Play 商店政策强管控的权限**——appgate 外置后 fr 可以摘掉它，fr 将来上架 Play 少一个被拒理由。
   同理 `FOREGROUND_SERVICE_SPECIAL_USE`（抓包前台服务）也可以从 fr 摘掉。
   **已核（E4 关闭）**：全仓包枚举调用只有三处——`AppGateApps.kt:43`（`getInstalledPackages`）、
   `AppGateVpnService.kt:460` 与 `VolumeDecayService.kt:187`。后两处已核对上下文：都是
   `getLaunchIntentForPackage(packageName)` 且 `packageName` 是**应用自己的包名**（通知栏点击返回自身），
   Android 11+ 下应用永远可见自己，不受包可见性影响。结论：**fr 摘掉该权限成立，无遗留疑点**。

### 2.4 分发形态已核（决定机制 C 出局）

`.github/workflows/` 只有 `build-apk.yml`（`flutter build apk --release`）与 `deploy-web.yml`，
全仓对 `appbundle` / `bundletool` / `deferred-components` / Play 发布**零引用**。
fr 是 APK 直分发，Play 动态特性模块（机制 C）没有安装通道——这是仓库证据，不是假设。

### 2.5 体积收益目前是估算，不是实测 ❓

- fr release 已开 `isMinifyEnabled = true` + `isShrinkResources = true`（`build.gradle.kts:78-79`），
  所以 9.1MB 的 BC jar 不会原样进 APK，R8 只保留 appgate 用到的那十几个类及其传递闭包。
  **真实 APK 差值未知**，必须做实验（§8 E1）。
- 仓库里现成的 `build/app/outputs/flutter-apk/app-debug.apk` 是 **250MB 的 debug 多架构胖包**，
  不能当基线（debug 不 minify，且含全部 ABI）。
- Dart 侧 2804 行在 `libapp.so` 里是整程序编译，**单独摘掉 appgate 的 Dart 代码省多少同样未知**（同 E1）。
- **外部锚点（2026-12 调研，附录有出处）**：3000 行量级的 Dart UI + 无第三方依赖的 Kotlin 对 APK 的边际
  贡献大约 **1MB 量级**（Dart AOT 树摇后只计可达代码；Shorebird 数据表给出"整 App 的 Dart 编译产物与
  一个完整 patch 同量级"的参照）；**体积大头是 Flutter 引擎（arm64 10.79MB 未压缩 / 5.06MB 压缩），
  与是否拆分无关**。E1 的官方测量工具是 `flutter build apk --analyze-size`。

---

## 3. 机制横评

| 机制 | 运行时装卸 | 真减 fr 体积 | appgate 适用 | 依赖 Play | 风险 |
|---|---|---|---|---|---|
| **A. 独立仓库 + pub/git 依赖**（构建期插件） | ✗ 需重编发版 | 仅靠构建变体 | ✓ | 否 | 低 |
| **B. 独立 APK 插件应用 + 跨进程契约** | ✓ 真装卸 | ✓ 完全移出 | ✓ VpnService 天然属于插件自己的包 | 否 | 中 |
| C. Play 动态特性模块 / Flutter deferred components | ✓ | ✓ | ✓ | **是** | 高（fr 走 APK 直分发） |
| D. DexClassLoader 动态加载 dex | 部分 | ✓ | ✗ VpnService 必须在宿主 manifest；Dart UI 装不进 | 否 | 高（Android 14+ 只读限制、Play 政策） |
| E. WebView 小程序插件 | ✓（仅 UI） | ✓（仅 UI） | ✗ 核心是原生 VPN | 否 | 中（UI 全重写） |
| F. Shorebird 代码推送 | ✗ 整包补丁粒度 | ✗ | — | 否 | 中 |
| G. Dart 解释器插件（dart_eval / flutter_eval 1.0 stable） | ✓（仅 UI/逻辑） | ✓（仅 UI/逻辑） | ✗ 核心是原生 VPN | 否 | 中高（性能与 API 覆盖） |

### 逐条说明

**A（构建期插件）** —— fr 已有成熟先例：`nx_kv_lab` 就是外部 pub 包提供整页 UI，fr 只实现 `NxKvHost`
（`lib/lab/demos/mnws/nxkv_lab/fr_nxkv_host.dart`）。appgate 走这条路几乎零风险。
**但它不满足"随时安装/删除"**：`pubspec` 改依赖 → 必须重新构建并发一个新 fr APK。
它满足的是"fr 源码不用改"，不是"fr 不用发版"。这两个诉求不要混。

**B（独立 APK 插件）** —— 唯一同时满足"独立仓库 + 运行时装卸 + 真减体积 + 不发 fr 版本"的机制，
而且**完全在 Android 支持范围内**（不是 hack）：
- `VpnService` 属于声明它的那个应用。插件自己声明、自己申请 VPN 授权，天经地义。
- "安装/删除"就是 Android 的应用安装/卸载，fr 只做引导。
- fr 已具备一半的基础零件：manifest 已声明 `REQUEST_INSTALL_PACKAGES`（第 65 行）、
  依赖里已有 `open_filex`；但**没有现成的安装流程代码**（`open_filex` 目前只在 api_test demo 里
  当演示用，`REQUEST_INSTALL_PACKAGES` 声明了却没有调用方）——安装路径是否在各 ROM 可用
  仍需 E3 实测，别当成"已经能用"。

**C** —— fr 是 GitHub CI 出 APK 直分发，没有 Play 商店，动态特性模块拿不到安装通道。

**D** —— 三个硬伤：(1) `VpnService` 必须在**宿主包**的 manifest 里声明并以宿主包名运行
（AOSP `Vpn.java` 在 VPN 启动/常开配置解析时按**持有包名**解析组件——组件必须来自已安装 APK 的
manifest，下载的 dex 提供不了，附录有一手源码出处）；
(2) 就算原生部分能加载，**Dart UI 装不进来**，插件页仍然只能显示原生界面或 WebView；
(3) 工程代价持续上涨：Android 14 要求加载前只读，Android 17 连 `System.load` 的原生库也要只读。

**G（解释器插件）** —— 2026-11 dart_eval / flutter_eval 到 1.0 stable，可以下载 Dart 字节码在 App 内
解释执行并渲染 widget，是"纯 UI 插件"唯一活着的运行时路线（Play 的解释器例外条款覆盖形态）。
但性能与 Flutter API 覆盖是硬代价；对 appgate（native 核心）不适用，对 nxkv 这类整包面板
也不现实。留给未来"轻量纯 UI 小插件"场景备查。

**E** —— 只解决 UI；appgate 的核心是原生 VPN，套不进纯 WebView 插件。

**F** —— Shorebird 是"同一个 release 的整包 Dart 补丁"，不是插件粒度，且不减小体积。

---

## 4. 推荐路线

**先把心智模型摆正——"Lab 插件式扩展"在机制 B 下的真实形态是"可安装的兄弟应用"，不是"可加载的面板"。**
每一张插件卡片背后是一个独立 App：独立的安装、独立的视觉主题、点开是一次**跳出 fr** 的跳转
（nxkv 面板今天那种"内嵌在 fr 里的一页"在真插件形态下不存在——Dart 装不进来）。
如果期望的是"浏览器扩展"式的体验，那在本平台上没有对应物，这条路走到头也只有这个形态。

### 主推：B（独立 APK 插件），fr 插件页做"发现 / 安装 / 更新 / 卸载 / 打开"

一句话形态：**appgate 变成一个独立的 Flutter 应用（自己的仓库、自己的 APK、自己的 VpnService），
fr 只保留一个插件页和一张 Lab 入口卡片。**

- fr 的 Lab 卡片：探测到插件已装 → 点开即 `startActivity` 进插件自己的界面；
  未装 → 卡片变成"安装 APPGate"，点了走下载 + 安装。
- 插件自带 UI，fr 不复刻任何 appgate 界面——这是"只需要确保契约格式"的正解：
  契约越薄，插件越能独立演进。

### 过渡/兜底：A（构建期外部包）

如果"双 APK"这个代价不能接受，退到 A：appgate 拆成独立仓库的 Flutter plugin 包（沿用 `nx_kv_lab` 的
`Host` 契约模式），fr 加一个"编译期插件"清单页（只读：显示已编入的插件及版本）。
此时**装卸 = 改依赖 + 发版**，不是运行时装卸——这一点必须对用户讲清楚，别让"插件页"给出做不到的承诺。

### 明确不做

D（dex 动态加载）与 E（WebView 重写 appgate UI）：前者踩平台红线且解决不了 VpnService，
后者把已经能用的 4 个 Tab 全部重写。两者的收益都不覆盖成本。

---

## 5. 契约格式草案（机制 B）

### 5.1 插件自述清单

插件通过自身 `ContentProvider`（或 launcher Activity 的 meta-data）暴露一份 JSON：

```json
{
  "pluginId": "appgate",
  "name": "APPGate",
  "version": "1.0.0",
  "versionCode": 100,
  "contractVersion": 1,
  "minHostContract": 1,
  "entryAction": "io.github.xiaodouzi.fr.plugin.OPEN",
  "capabilities": ["vpn-capture"],
  "signatureSha256": "<插件证书指纹，仅展示用——信任判定以 fr 自行验签为准，见 §5.3>"
}
```

### 5.2 跨进程面（刻意做薄）

| 方向 | 调用 | 说明 |
|---|---|---|
| fr → 插件 | `status()` | `{state: idle\|starting\|running\|error, detail}`，只读观察 |
| fr → 插件 | `open()` | 实际是 `startActivity(entryAction)`，进插件自己的界面 |
| 插件 → fr | 状态变更广播 | `io.github.xiaodouzi.fr.plugin.STATUS_CHANGED`，fr 收到后刷新卡片 |

**广播的三条可靠性约定**（缺一不可，否则状态会错）：
1. Android O+ 对 manifest 静态接收器的隐式广播有硬限制——插件发广播必须
   `setPackage("io.github.xiaodouzi.fr")` **显式指定 fr 的包名**，fr 侧接收器才能收到；
2. Android 13+ 的 exported 接收器必须挂权限护栏（否则任意应用可伪造状态广播）；
3. 广播是"加速刷新"不是"唯一事实源"——fr 进程死亡期间的广播会丢，
   fr 进前台 / 用户重进插件页时**必须以 `status()` 拉取对账**。

**卸载/更新感知不靠广播**：fr 显式注册 `PACKAGE_REMOVED` / `PACKAGE_REPLACED`（指定插件包名），
收到即重新探测刷新卡片——插件运行中被卸载/更新会杀进程、VPN 断开（见 §5.4）。

**`start/stop` 不进契约**：VPN 授权弹窗必须在插件自己的 Activity 里由用户点，
fr 不该也不能替用户拉起 VPN。fr 只观察状态 + 打开界面。

抓包数据（captures）**不跨进程**，留在插件内部——fr 不需要，也就不必为它定契约。

### 5.3 安全与兼容

- **信任锚是 fr 自己算的指纹，不是插件自报的**：自述 JSON 里的 `signatureSha256` 是**公开信息**，
  冒名应用可以照抄同一个 `entryAction` 和指纹串。所以 fr 必须
  `PackageManager.GET_SIGNING_CERTIFICATES` **自行计算**插件证书指纹、与**内置白名单**比对；
  自报字段仅作展示。`open()` 解析 intent 必须 `setPackage()` 显式指定插件包名 + 启动前验签，
  防止按 action 解析落到冒名应用上。
- **两档安全栈，与签名选型互斥**：
  - 同 keystore → 自定义 `signature` 级权限（如 `io.github.xiaodouzi.fr.permission.PLUGIN_BIND`）
    + 指纹白名单，双保险；
  - 独立签名 → **权限层整个消失**（signature 权限必然不匹配），只剩指纹白名单一道防线。
    选型时（§10）要意识到这不是"同等安全的两种风格"。
- **包可见性**：fr manifest 需加 `<queries><intent><action android:name="io.github.xiaodouzi.fr.plugin.OPEN"/></intent></queries>`，
  否则 Android 11+ 探测不到插件。
- **版本握手**：`contractVersion` / `minHostContract` 不匹配 → fr 禁用入口并提示"插件版本过旧/过新"，不做半兼容。
- **入口降级**：`fr://lab/appgate` 深链在插件未装时落到插件页的安装引导，而不是崩。
  这条具体路由**当前仓库并不存在，是净新增工作**；但 `fr://` 路由基建已在
  （`lib/core/schema/fr_router.dart` / `fr_uri.dart` / `handlers/lab_core_handler.dart`），
  不需要新造路由层，只是加一条路由。

### 5.4 生命周期与边界（契约必须覆盖的失败路径）

| 场景 | 约定 |
|---|---|
| **fr 被杀** | 插件独立存活——VPN 不随 fr 生死。这其实是机制 B 相对现状的**净收益**：现在的 `appgate_session.dart` 会话镜像（`ownedByHost=false`）本质是在绕"状态真身在原生、镜像在 Dart"的错位，跨进程后这层镜像可以整个删掉。 |
| **插件运行中被卸载** | 系统杀插件进程，VPN 随之断开。fr 需显式注册 `PACKAGE_REMOVED`（指定插件包名）监听，把卡片降级回"未安装"，不能停在"运行中"。 |
| **插件升级** | 覆盖安装后契约版本可能变；fr 在升级后**必须重新握手**（重读自述清单 + `contractVersion`），不能沿用旧状态。**VPN 运行中升级会杀进程、网络瞬断**——fr 侧更新按钮要在 VPN running 时给出警告确认，并依赖 `PACKAGE_REPLACED` 刷新状态。 |
| **CA 生命周期（appgate 特有，最疼的一条）** | Root CA 由插件进程内生成、PKCS#12 存**插件私有目录**（`AppGateCertificateAuthority.kt`）——**卸载即清**。重装后插件生成一把**新** CA，而系统凭据库里装的还是旧 CA → **解密静默失效**（无报错、只是抓不到明文）。约定三条：① fr 卸载按钮在插件装有 CA 时提示"卸载将使已安装的抓包证书失效"；② 插件每次启动校验系统凭据库中的 CA 与本地私钥是否匹配，不匹配则引导重装；③ 这也是 §6 卸载入口放 fr 插件页的代价——用户从系统设置直接卸载时 fr 管不到，插件自身的启动自检是唯一兜底。 |
| **VPN 授权** | `VpnService.prepare()` 只能在插件自己的 Activity 里由用户点确认，fr 无法代拉——这也是 `start/stop` 不进契约的原因。 |
| **系统已有其它 VPN** | Android 同时只允许一个 VPN。插件启动失败时要在**插件内**提示，fr 卡片只显示 `error` 态。 |
| **插件数据随卸载清除** | 白名单、已安装的 CA、捕获记录都在插件沙箱里，卸载即没了。fr 侧不托管（不备份、不迁移）——若要保留，得靠插件自己 `allowBackup` 或导出功能，**不进契约**。 |
| **抓包数据** | 不跨进程。fr 的 Lab 卡片与插件页只显示状态，不显示捕获内容。 |

### 5.5 契约形态会随机制变（重要）

A 方案的契约是**进程内**的 Dart/Kotlin 接口（`AppGateHost` 之类，像 `NxKvHost`）；
B 方案的契约是**跨进程**的（Provider/Intent/广播）。**两者不是同一份契约，A 不是 B 的垫脚石。**
选 B 就直接按跨进程设计，别先按 A 做一遍再改。

---

## 6. fr 插件页设计（机制 B）

| 能力 | 做法 | 现状可复用 |
|---|---|---|
| 插件清单 | 内置 registry（远端 JSON 或硬编码：id / 名称 / 版本 / APK URL / **SHA-256** / 证书指纹 / 契约版本 / **per-ABI 下载项**——fr 自身实践已证明 `--split-per-abi` 是唯一可靠路径，通用胖包会把插件体积放大 3 倍） | 信任模型见 §10 的分发通道决策 |
| 已装探测 | `PackageManager.queryIntentActivities(entryAction)` + 读自述清单 + fr 自行验签（§5.3） | 需新增 `<queries>` |
| 安装 | 下载 APK → 校验 SHA-256 与签名 → `PackageInstaller` / `open_filex` | ⚠️ 权限与依赖已就位，但无现成流程代码，各 ROM 行为待 E3 实测 |
| 更新 | 比 `versionCode`，走同一条安装通道 | — |
| 卸载 | `Intent.ACTION_DELETE` 交系统 | — |
| 打开 | `startActivity` | — |
| 状态展示 | 未安装 / 已安装 / 可更新 / 契约不兼容 / 签名不符 | — |

可选增强：Android 12L+ 的 **ActivityEmbedding** 可让插件 Activity 与 fr 并排分屏（系统级能力，
契约零改动）——把"跳出 fr"的割裂感降一档，作为 UX 升级项后置。

---

## 7. appgate 迁到插件形态要改什么

| 项 | 变化 |
|---|---|
| 仓库 | 新建独立仓库，本身是一个 Flutter 应用（自带 `android/` + `lib/`） |
| Kotlin 16 文件 + 5 个测试 | 整体搬走，**代码基本不用改**（VpnService 归属变了，逻辑不变） |
| BouncyCastle 依赖 | 跟着搬走；fr 的 `build.gradle.kts:136-138` 删除 |
| manifest | `BIND_VPN_SERVICE` / `QUERY_ALL_PACKAGES` / `FOREGROUND_SERVICE_SPECIAL_USE` / service 声明全部搬走，fr 侧删除 |
| `android/app/src/debug/res/xml/network_security_config.xml` | debug-only 信任用户 CA 配置（专为 appgate 解密链路验证）——搬走或废弃，§2.2 已核 |
| Dart 2804 行 | 整体搬走；4 个 fr 依赖（colors / radius / notification / demo_session_host）各需插件侧替代 |
| `DemoPage` / `DemoRegistry` / `DemoScope` | 不再适用（那是 fr 进程内的注册契约） |
| `MainActivity` 两处 | 删除（改为插件自己的入口） |
| `appgate_session.dart` 的会话镜像 | 失效；fr 侧改为查插件 `status()`，语义从"托管"降为"观察" |
| 文档 / CHANGELOG | `docs/appgate-https-mitm.md` 迁到插件仓库 |

---

## 8. 代价与风险（诚实清单）

1. **两个 APK**：用户要装两次；fr 变小了，但插件 APK 自带 Flutter 引擎，**总体积是转移不是消失**
   （用户按需安装，这一点是净收益，但不能宣传成"总共变小"）。
   **实测**：fr 现成 debug 胖包里 `libflutter.so` 单架构 30~37MB（arm64 35.44MB / armv7 30.16MB / x86_64 36.58MB，
   debug 未 strip，release 会小得多但本仓无 release 产物可量 ❓）。
   由此引出一个**必须让用户拍板的取舍**（§10 决策 3）：
   - 插件做成 **Flutter 应用**：2804 行 Dart UI 原样复用，但插件自己背一份引擎（release 估算 10MB 上下 ❓）；
   - 插件做成 **纯原生 Kotlin 应用**：体积极小，但 4 个 Tab 的 UI 要用原生重写一遍。
2. **UI 主题脱钩**：插件无法用 fr 的实时主题，视觉会有差异。作为工具页可接受；
   若要一致，得再定一套跨进程主题契约（当前不建议做）。
3. **Lab 会话托管语义失效**：`demoSessionHost` 那套（`ownedByHost=false`、空闲回收不误停 VPN）
   是进程内的；跨进程后 fr 只能观察，不能保证。需要在 docs 里重新定义。
4. **发版与 CI**：插件仓库需要自己的 CI（可复用 fr 的 `gh-action` 模板与签名密钥）。
5. **ROM 差异**：未知来源安装、各厂商安装器行为需要真机回归（本环境无设备）。
6. **开发者验证强制化（2026-12 已生效中的新风险）**：Android 的开发者验证 2026-09-30 起在
   巴西/印尼/新加坡/泰国强制，**2027-01 全球推开**——未完成验证的开发者，其 APK（包括运行时经
   `PackageInstaller` 装的插件 APK）默认装不上，只留"advanced flow"多步确认。这同时影响 fr 自身的
   APK 分发和插件安装链路，E3 实验必须带上这一项。
7. **纯 Dart 插件（如 nxkv 面板）没有运行时装卸路径**：它要么也做成独立应用，要么继续编在 fr 里。
   但 nxkv 做成独立应用有一个**已核实的硬前置**：`NxKvApi` 走的是 mnws 桥——应用标识（`nx-kv`）、
   **设备令牌（`MnWsEndpoint` 的 grant）、桥基址全由 fr 持有**（`lib/api/mnws/nxkv/nxkv_api.dart` 头注释明说
   "包刻意不知道这些，所以这段必须留在宿主侧"）。独立应用拿不到 fr 的令牌，需要 nx-kv 侧提供
   独立的设备授权方案，否则"独立化"走不通。不要把"插件化"变成 nxkv 的鉴权重造工程。

---

## 9. 待验证清单（拍板前的实验）

| 编号 | 实验 | 目的 |
|---|---|---|
| **E1** | release 构建两次（带 appgate+BC / 不带），量 APK 与 `libapp.so` 差值；顺带跑 `gradlew :app:dependencies --configuration releaseRuntimeClasspath` 查 bouncycastle 传递依赖 | 把 §2.5 的体积估算变成数字（**这是 §10 Q1 的前置条件**），并补上 §2.3 依赖树这块证据缺口 |
| **E2** | 最小插件骨架 spike：独立 APK（VpnService + 自述 Provider）↔ fr 探测 + 打开 + status | 验证跨进程握手、包可见性、签名校验在真机可行 |
| **E3** | fr 走 `PackageInstaller` 安装未知来源 APK 在各 ROM 的行为；**必含"开发者验证"影响面**（2026-09 起四国强制、2027-01 全球，见 §8.6） | 插件页安装路径的可用性（fr 有权限、有依赖，但无现成流程代码） |

已关闭：~~E4~~（`QUERY_ALL_PACKAGES` 其它依赖——已核，见 §2.3，无遗留疑点）。

---

## 10. 待拍板的决策（有前置顺序）

> **先做 E1 再拍板。** 头号诉求"减小体积"的答案目前是 §2.5 的"未知"：R8 已把 BC 裁到只剩传递闭包，
> release 实差可能只有 2~4MB 的零头——若如此，B 机制的代价收益比会翻转（双 APK 管理成本 > 收益）。
> E1 是两次 release 构建的半小时实验，它不是"下轮再说"，是 Q1 的前置条件。

1. **能不能接受双 APK？**（前置：E1 出数字）接受 → 走 B（真插件）；不接受 → 退 A（独立仓库 + 契约，但装卸=发版）。
2. **分发通道与 registry 信任**：远端 JSON 挂哪（GitHub Releases？自托管？）、
   registry 是否由 fr 内置公钥/指纹校验——**这一条决定"谁有权向用户设备推送软件"**，
   是 Q1 之后最大的产品/安全决策，必须人拍。
3. **插件是 Flutter 应用还是纯原生应用？** 前者复用现有 2804 行 Dart UI 但插件 APK 背一份 Flutter 引擎；
   后者体积极小但 UI 要用原生重写。这直接决定插件仓库的技术栈与工作量。

（UI 归属不列为拍板项：文档已给出强推荐——插件自带 UI、契约最薄；fr 侧薄 UI 走 IPC 等于把
4 个 Tab 重写一遍，除非有明确理由反对，按推荐执行。）

**本调研已代为决定、不再上会的事项**：
- **签名策略：同一 keystore。** 单人项目这是显然解（`signature` 级权限直接互信，双保险，见 §5.3）；
  指纹白名单只在将来引入第三方插件作者时才需要，到时再升级到独立签名 + 白名单那一档。
- 机制 D（dex 动态加载）与 E（WebView 重写 appgate UI）不做（§3 已论证）。
- `start` / `stop` 不进契约、抓包数据不跨进程、fr 不托管插件数据（§5.2 / §5.4 已论证）。

---

## 附：平台机制出处（2026-12-08 调研）

检索说明：Google 域（developer.android.com 等）在本网络不可直连，结论来自搜索摘要 + 二级来源交叉验证；
docs.flutter.dev / docs.shorebird.dev / pub.dev / AOSP GitHub 源码为直接抓取原文。

| 正文论断 | 出处 | 置信度 |
|---|---|---|
| Dart AOT 无运行时加载官方机制（实验性 dynamic loading 1.7.8 已移除） | docs.flutter.dev FAQ + changelog-1.7.8 | 高（一手） |
| Android 14（targetSdk 34+）DCL 文件加载前必须只读，否则 SecurityException；15/16 无新增 | developer.android.com behavior-changes-14/16 + termux#16255 实证 | 高 |
| Android 17（API 37，2026-06）DCL 扩展到原生库（`System.load` 的 .so 也要只读） | android-developers.googleblog.com 2026-06 + flutter/flutter#184861 | 高 |
| Play 政策禁止非 Play 源下载可执行代码（JS in webview 例外） | support.google.com Device and Network Abuse + developer.android.com dynamic-code-loading | 高 |
| **VpnService 必须在持有它的 App 的 manifest 安装时声明**——AOSP `Vpn.java` 用 `setClassName(mPackage, config.user)` 解析并校验服务权限，下载的 dex 提供不了组件 | aosp-mirror `services/core/.../connectivity/Vpn.java`（main 分支，直接抓取） | 高（一手源码） |
| **`BIND_VPN_SERVICE` 是 signature 级权限**——第三方宿主无法 start/bind 别的 App 的 VpnService | aosp-mirror frameworks/base core/res/AndroidManifest.xml（直接验证） | 高（一手源码） |
| SplitInstallManager 下载安装由 Play Store 完成；无 Play 设备报 `-2 MODULE_UNAVAILABLE` | developer.android.com SplitInstallManager API + SO 66503275 | 高 |
| Flutter deferred components 绑 Play：`FlutterPlayStoreSplitApplication` + `flutter build appbundle` 单 AAB | docs.flutter.dev/perf/deferred-components（原文抓取） | 高（一手） |
| 自托管 split 安装无官方支持；社区方案 LocallyDynamic 仓库已 404（弃维护） | github.com/tylerbwong/locallydynamic 实测 404 | 高 |
| Shorebird 支持侧载 APK（FAQ 原文）；patch 粒度 = 整个 App 的 Dart，**不能增删 native 插件** | docs.shorebird.dev/code-push/faq/（原文抓取） | 高（一手） |
| Privacy Sandbox / SDK Runtime 已于 2025-10 弃用，不是插件出路 | privacysandbox.google.com/sdk-runtime + Proton 报道 | 高 |
| **纯 UI 插件的新候选：dart_eval / flutter_eval 1.0.1**（2026-11-30 stable，下载 Dart 字节码解释执行 + 渲染 widget，属 Play 解释器例外覆盖形态；性能与 API 覆盖是代价） | pub.dev/packages/dart_eval、flutter_eval | 中高 |
| **开发者验证强制化**：2026-09-30 巴西/印尼/新加坡/泰国强制，2027-01 全球——未验证开发者的 APK 默认装不上（留 advanced flow 多步确认）；**PackageInstaller 装插件 APK 同受影响** | developer.android.com/developer-verification + Ars Technica 2026-11 | 高 |
| Flutter 引擎体积锚点：Android arm64 10.79MB 未压缩 / 5.06MB 压缩；`--analyze-size` 是官方增量测量工具 | docs.shorebird.dev FAQ 数据表 + docs.flutter.dev/perf/app-size | 高（一手） |

对正文的两点强化：① "`start/stop` 不进契约"的依据**随签名档位而不同**：独立签名档位下是平台级硬阻碍
——`BIND_VPN_SERVICE` 为 signature 级，fr 进程上驱动不了插件的 VpnService；同 keystore 档位下
权限层不构成阻碍（fr 的签名满足该权限），此时唯一硬约束是首次 VPN 授权必须由插件 Activity 完成
（`prepare()` 的同意弹窗属插件）。结论两种档位下一致：契约保持做薄，fr 只观察 + 打开界面；
技术上存在"绑定插件导出的**非 VpnService** AIDL 控制服务"来遥控启停的形态，
但会把信任面扩大到可远程唤起 VPN——列为备选不采纳。
② 机制 D 的否决再加一条：Android 17 起 DCL 连原生库也要只读化，下载式加载插件的工程代价继续上涨。
