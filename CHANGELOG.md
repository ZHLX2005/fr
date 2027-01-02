# Changelog

本文件记录项目的用户可感知变更。格式参照 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/) 简化而来：
按日期倒序分组，模块前缀与 git commit scope 一致（`remotetype` / `ui` / `lab` / `auth` / `theme` …），`!` 标记破坏性变更。

**维护约定**：每完成一次功能 / 修复并 commit 后，在本文件最上方新增或合并到当日小节；只记 feat / fix / refactor 中影响行为或体验的条目，docs / chore / skill 内部工具变更不记。更早的历史用 `git log` 查阅。

---

## 2027-01-02

### 课程表（timetable）

- **fix** **SICAU 导入报错红底红字看不清 + 后端 401 真实原因被硬编码文案盖掉（任务 #184）**：承接 #181 反馈「正确填完验证码点击提交显示报错，但报错内容被红色背景遮挡，看不清楚」。① 显示：报错容器背景与文字此前同为 `colorScheme.error`（红底红字，对比度 1:1 物理不可读），改用既有 token 组合 `errorContainer` + `onErrorContainer`（浅红底深红字，与 realtime_call_page 报错条同款），实测 WCAG 对比度 7.17:1（≥4.5），文字不限行数完整换行（长文案经对话框滚动视口完整可读）；② 文案：后端路径（`47.110.80.47:81`）401 此前被无条件硬编码为「学号或密码错误」，盖掉后端真实 detail（#182 实测 body 为 `{"detail":"登录失败：用户不存在或未激活"}`），现 body 为 JSON 时如实转述「学号或密码错误（后端 HTTP 401：<detail>）」，其它非 200/428 状态码同样带上状态码与后端 message 摘要；body 非 JSON 时保持 #180 原文案不动；SSO 直连非 JSON 响应的报错带上 HTTP 状态码便于定位网关错误。验证：新增 `test/core/timetable/sicau_import_dialog_error_report_test.dart` 5 条（对比度实测、401 detail 转述、其它状态码 message 转述、#180 原文案回归保护、本地直连登录通过后回流受限文案可读且不误标网络错误）；`flutter analyze` 0 error、`flutter test test/core/timetable/` 94 全过、`pytest scripts/sicau_timetable/` 81 全过。

- **feat** **SICAU 导入新增「教务直连取验证码」路径，App 内可见真实验证码图（任务 #181）**：承接 #180 反馈「更新后没有在 sicau 导入那里看到验证码图片」。实测根因：仓库外后端 `47.110.80.47:81/api/sicau/timetable` 已可达（CONNECT 0.15s），坏凭据 6 次探测（12.01s / 13.87s / 14.20s / 18.64s / 19.54s / 26.50s）返回 **HTTP 401**（detail=登录失败：用户不存在或未激活），既无验证码接口、也静默忽略 `captcha_id/captcha_code` 字段、**从不返回 428** —— 而 #180 的验证码面板只在 428 分支赋值，因此永远不出现。另实测 App 仅发 Android APK（CI 无桌面构建），本机 Playwright 脚本（#180 交付）在手机上不可能被 App 调用。新增 `lib/core/timetable/service/config/sicau_sso.dart`：纯 Dart 直连统一身份认证站（`crypto`+`cryptography`，零新增依赖，Android 可跑）——`GET auth.sicau.edu.cn/api/v1/captcha?appid=…`（无状态、不需要 cookie）→ 按站点同法解密（key = MD5(requestId+":sicau-cas")，AES-128-CBC、IV=密文前 16 字节、去 PKCS7 得 data URI；已用真实响应与 Python 参考实现对拍字节全等）→ 渲染真实 240×80 验证码图；用户输入后 `POST /api/v1/cas/login`（body 明文 number/password/appid/uuid/code，实测抓站点真实请求确认），失败文案分型口径与脚本一致。对话框新增「教务直连取验证码」按钮 + 验证码来源标注 + 换图按钮，#180 的后端 428 分支原样保留（后端哪天按契约配合仍可用）。登录成功后的课表 DSL 回流注入 `SicauDslFetcher`：纯 Dart 在 Android 端拿不动教务课表页（GBK 编码无内置编解码 + jiaowu 证书过期实测 ERR_CERT_DATE_INVALID），默认实现如实给出「登录已通过，课表数据需在桌面端/后端回流」提示；桌面端可配 #180 脚本新增的 `--emit-captcha-json` 机器可读交接（输出 captcha_image_base64/captcha_id/captcha_png_path 供上层渲染回收）。验证：`flutter test test/core/timetable/` 89 全过（新增 sicau_sso_test 15 + 本地直连对话框测试 4，含真实 240×80 验证码 PNG 的解码断言）；`pytest scripts/sicau_timetable/` 81 全过（交接纯函数 5 例）；全量 flutter test 失败集与 #180 基线逐条一致（25 条，无新增）；真机交接实测：无头 Chrome 取到 1844 字节真实验证码并写交接 JSON，stdin 回喂假验证码 → 服务端「验证码错误」→ exit 4 分型正确。

### 远程输入（remotetype）

- **fix** **悬浮窗在平板横屏只能拖在左上角一小块——改用整块物理屏幕坐标（任务 #50 第 5 轮）**：按反馈「平板上横屏只能存在于左上角的一个范围，没办法全屏拖拽」。根因：`RtFloatingService.screenMetrics()` 用 Service 自身 context 的 `WindowManager.currentWindowMetrics.bounds` 当屏幕尺寸——平板横屏下 App 被放进分屏 / 小窗 / 兼容模式（或平行视界）窗口时，这个值只是「本 App 窗口」那一块（常贴在左上角），圆环拖动、松手吸边、横条拖动 / 展开 / 收回的坐标夹紧全都按这块小尺寸算，悬浮窗就被困在左上角。修复：① 新增 `createOverlayContext()`——Android 11+ 用 `createWindowContext(TYPE_APPLICATION_OVERLAY, null)` 建悬浮窗专用 WindowContext（失败退回 `createDisplayContext(默认屏幕)`，再退回 service context），窗口的 `WindowManager`、资源密度、配色与 `RtRingView` / `RtBarView` 视图都改用这个 overlay context，窗口与坐标挂到整块屏幕的悬浮窗显示区，不再受 App 窗口边界 / 兼容缩放影响；② `screenMetrics()` 改用 `maximumWindowMetrics.bounds`（整屏最大范围），老系统退回默认 Display 的 `getRealSize`；③ 新增 `DisplayManager.DisplayListener`（随服务注册 / 注销），屏幕旋转 / 折叠尺寸变化时即便 App 自身被锁朝向、`onConfigurationChanged` 不触发，也会把圆环与横条重新夹回新屏幕范围并保存圆环位置（与 `onConfigurationChanged` 共用 `relayoutForScreenChange()`）。验证：`:app:compileDebugKotlin` BUILD SUCCESSFUL、`flutter build apk --debug` 出包成功、`flutter test test/core/remotetype/rt_floating_controller_test.dart` 9 条全过。仍需真机 / 平板横屏复验全屏拖拽（本环境无平板设备，原生悬浮窗坐标无法在 Dart 测试里覆盖）。

---

## 2026-12-31

### Lab（lab）

- **fix** **APK 下载遇到 HTTP 416 时重置本地续传游标，从 0 重新下载（任务 #49）**：APK 下载 demo 的续传游标 = 本地临时文件 `download_fr_latest_apk.tmp` 的长度（游标 > 0 时请求带 `Range: bytes=<cursor>-`）；服务端 APK 被替换 / 变小或旧临时文件过期时，游标超过服务器当前文件 → 服务器回 416，旧逻辑直接报「服务器返回 416」且临时文件留在本地，之后每次点下载都带同一个失效游标、永远 416。新增共享请求层 `lib/api/goframe/download/apk_download_request.dart`（`sendApkDownloadRequest`）：收到 416 且当前游标 > 0 时，排空响应流 → 回调重置本地游标缓存（删临时文件、字节计数归零、清掉 SharedPreferences 里的 `apk_paused_total_bytes` 暂停进度）→ 不带 Range 从 0 重发一次（只重试一次，避免服务器持续 416 时死循环）。三条下载路径统一接入：Android 后台 isolate（`services/background/apk_download_handler.dart`）、非 Android 的 `ApiService.downloadApkToLocal`、API 层 `ApkDownloadEndpoint.downloadToLocal`；后台 isolate 新增 `cursor_reset` 事件，主 isolate `ApkDownloadManager` 收到后清持久化暂停进度、把 UI 进度归零并提示「续传游标已失效（416），已重置并从 0 重新下载」。验证：新增 `test/api/goframe/download/apk_download_request_test.dart` 5 条（无游标 200 不带 Range 不重置；有游标 206 正常续传不重置；416 → 重置后不带 Range 从 0 重发成功；重试仍 416 只重试一次；游标为 0 时 416 原样返回）；`flutter test test/api/goframe/download` 全过、`flutter analyze` 无新增问题。未在真机复现服务端 416 的端到端场景（需服务端返回 416 才能实测）。

### GitHub（github）

- **feat** **GitHub 模块重做：删除 Issues，改为「个人 / 组织 → 最近有提交的仓库 → 提交 / Actions」（GraphQL 游标分页）**（任务 #48 第 1 轮）：按「删除 issues 功能，添加个人/组织切换，查看自己 / 自己组织最新有 commit 的仓库的提交时间，以及对应的 action、repo 查看功能；注意使用游标、保证性能、不要给 GitHub 太大服务器压力」重写。① API 层 `lib/api/github/`：删除 issues 三件套与 users/repos 的 REST 列表；新增 `graphql/` 端点（查询文档单独放 `graphql_queries.dart`，端点文件 <200 行；`viewer` 一次查询拿用户 + 组织；`viewerRepos` / `orgRepos` 用 `after: endCursor` 游标分页，仓库节点直接带 `defaultBranchRef.target` 最新提交的 sha / 标题 / 时间 / 作者；`repoCommits` 走 `Commit.history` 游标分页），`repos/` 只保留单仓库 REST 详情，`actions/` 保留 REST（GitHub GraphQL 没有 workflow runs 字段，只能用 Link 头页码分页）并支持状态筛选与按需 jobs。请求预算：首页打开 = 2 个请求（账号快照 1 + 仓库一页 1），不再像旧方案那样每页 20 个仓库再补 20 个 `/commits`；提交页游标翻页不重扫；jobs 只在展开 run 时才请求。② 核心层 `lib/core/github/`：删除旧 issues / 重复 actions / 旧 `GithubPage`，新增首页（身份切换条 → 搜索 + 全部·公开·私有筛选 + 最近提交·名称排序 + 游标加载更多 + 行内 Actions / 仓库图标）、仓库页（信息头 + 提交列表游标分页 + 提交筛选（信息 / sha / 作者，无结果仍有下一页时保留加载更多）+ 最近 3 个 run）、Actions 页（全部·成功·失败·进行中筛选 + 分页 + 展开懒加载 jobs，展开失败可在收起再展开时重试并清掉旧错误）、Token 设置页（独立路由，保存 / 清除）。仓库行主时间是默认分支最新提交时间；空仓库（无提交）退回 `pushed_at` 并在 tooltip 说明（仓库页显示空态）；「加载更多」失败保留已加载列表，页脚行内显示原因 + 重试（游标停在失败页）；筛选无结果但还有下一页时仍保留「加载更多」继续往后翻；刷新时游标归零回到第一页；切换账号时迟到的旧响应按请求序号丢弃；401 给「检查 Token」入口，403 且配额为 0 识别为速率限制并给出重置时间；所有 GitHub 请求统一 20s 超时，超时 / 连不上都转成可读的 GithubApiException，不会无限转圈。③ 视觉按任务模板：无渐变 / 无 tint 底 / 无卡片投影，区域只靠 1px 描边 + 悬浮主题色浅阴影；新增 `assets/github-icons/` 单目录 SVG（repo / commit / actions / branch / star / fork / lock / check / clock / eye …）。验证：`flutter test test/core/github` 53 条全过（GraphQL 变量与游标、请求计数、空仓库兜底与仓库页空态、加载更多失败重试、筛选无结果继续翻页、仓库页提交筛选、切换账号竞态丢弃、320×640 窄屏不溢出、速率限制与 401 语义、相对时间边界、token 存取、首页切换 / 筛选 / 游标翻页、仓库页提交游标翻页→Actions 筛选与 jobs 展开、设置页保存 / 清除 / 空 Token 拦截、jobs 展开失败重试、刷新游标归零、非 ASCII 错误消息 UTF-8 解码、请求超时(408)与连接失败(0)友好文案、组织仓库读取失败后切回个人恢复、提交读取失败行内重试、Actions 加载更多失败重试、GithubDemo 壳「无 token→保存→首页→设置页清除→凭据页」与「已有 token 直进首页」）、四条 GraphQL 查询先用 graphql-core 对照 GitHub schema 离线校验，再用 `gh api graphql` 对线上 api.github.com 实测通过（viewer、viewerRepos 含 `after` 游标第二页、orgRepos、repoCommits 均返回预期字段）；REST 仓库详情与 Actions runs（含 `Link` 下一页头）也对线上公开仓库核对字段一致；最后用 gh 会话跑了 `GithubApi` 的 Dart 只读冒烟（`.tool/48/live_check.dart`）：viewer、viewerRepos 两页无重叠且全部带提交时间、orgRepos、repoCommits、仓库详情、Actions runs/jobs 全部 OK、`flutter analyze` 全仓无新增问题、`dart run build_runner build` 成功、390×844 四页 PNG 目检无溢出。仍需真实 PAT 复验（本环境全部走 MockClient，GraphQL 字段已对照 GitHub schema 核对）。

### 远程输入（remotetype）

- **fix** **悬浮窗展开 / 收回改用横条左端那颗状态图标，去掉多余的「收起」箭头（任务 #47 第 4 轮）**：按反馈「最左侧已经有个图标，直接用它展开和收缩，不需要第二个图标」——原生横条 `RtBarView` 删除右端的 `COLLAPSE` 矢量按钮（`RtGlyphButton.Kind` 只剩 CLEAR / CLOSE，`Listener.onCollapse` 随之移除），右侧只留清空 / 关闭两颗键；左端的 `RtStatusHandleView` 与圆环点按共用同一个开关：横条里点它收回圆环，圆环里再点一下就展开。它仍是拖动抓手——位移超过 6dp 判为拖动、松手不触发收回；点按在任何状态都收回，未连接时顺手发一次手动重连（`onOverlayReconnect`），原先「点窗口外 / 返回键不自动收回」不变。点按改走 `performClick`（`isClickable` 置真，TalkBack 点击动作与触摸同一条路径），按下时圈一层 `palette.pressed` 浅底让这颗图标看得出可点；未连接 hint 由「点左侧圆环重试」改为「点左侧图标重连」。验证：`:app:compileDebugKotlin` BUILD SUCCESSFUL、`flutter build apk --debug` 出包成功、`flutter analyze` 无新增问题、`flutter test test/core/remotetype` 276 条全过（Dart 侧零改动）。仍需真机复验点按收回 / 圆环点按展开的手感——analyze 与 Dart 测试都不覆盖原生悬浮窗手势。
- **fix** **悬浮窗语音听写文字不自动同步、需敲一下键盘才触发（任务 #46 第 3 轮）**：根因在原生横条 `RtBarView` —— 旧逻辑只在 `TextWatcher.afterTextChanged` 里上报文本，而输入法自带语音听写时识别文本常整段留在合成区，说完后输入法只清合成区（`finishComposingText`）不改文本内容，`afterTextChanged` 不会触发；旧的 1.5s 合成兜底又写了 `if (!isComposing) return` 直接丢弃「合成已静默结束」这一帧，并且 `lastVisible` 在合成期已被推进，导致后续再也判不出「这段文本还没上报」，只能等用户键盘再敲一下（触发一次文本变化）才整段补发；同时兜底只看合成区是否含 CJK，英文/数字语音听写也发不出去。修复：① 原生横条新增 `lastNotifiedVisible`（与观测用的 `lastVisible` 分开）记录最后真正上报给 Dart 的文本，`setExternalText` 双向记账避免回声；② 统一 `flushPendingText()` 对账补发——合成区消失（含静默结束）即上报，仍在合成中则仅在看门狗（1.5s）/提交/收起时上报，且合成区为成形内容（非纯拼音）或合成区外已有新提交文本才发，纯拼音中间态不把半截拼音推给电脑；③ 新增 400ms 周期监控 `monitorRunnable`（随视图 attach/detach 启停，按文本静默时长判定），即使 `TextWatcher` 某帧没回调也能兜底；④ 输入法发送键 / 回车提交前、收起失焦前、横条窗口移除前各补发一次；⑤ `RtTextSync` 的 Dart 侧 1.5s 合成兜底同步改为同一规则（新增 `_lastQueuedVisible`、放开非拼音合成与静默结束补发、纯拼音仍不发）。验证：`rt_text_sync_test` 新增 2 条（语音汉字滞留合成区 1.5s 兜底补发且不重复、纯拼音超 1.5s 不发、追加识别文本再补发；带空格/标点的非汉字听写同样兜底上传）；`flutter test test/core/remotetype` 276 条全过、`flutter analyze lib/core/remotetype` 0 issues、`:app:compileDebugKotlin` BUILD SUCCESSFUL。仍需真机配合输入法自带语音听写复验（本环境无法模拟真实 IME 语音会话）。

## 2026-12-30

### 远程输入（remotetype）

- **feat** **远程输入悬浮窗横条高度自适应（最多 3 行，超出框内滚动）（任务 #45 第 2 轮）**：按反馈把展开态横条从固定 56dp 单行输入框改为随内容长高——`RtBarView` 的 EditText 改为多行（`maxLines = RtGeometry.BAR_MAX_LINES = 3`，`TYPE_TEXT_FLAG_MULTI_LINE`、`setHorizontallyScrolling(false)`、行距 +2dp、上下留白 8dp、`minimumHeight = 56dp`），表面与内容行改为 `WRAP_CONTENT` 高度；单行仍保持 56dp 胶囊，换到 2~3 行时横条随文字长高，超过 3 行后高度封顶并在输入框内部上下滚动（开启竖向滚动条、关闭 overScroll）。多行模式下回车仍统一走 `onSubmit`（`OnEditorActionListener(IME_ACTION_SEND)` + `OnKeyListener` 消费 `KEYCODE_ENTER`/`KEYCODE_NUMPAD_ENTER`，不直接插入 `\n`），发送/换行语义与页面输入框一致。横条高度变化经新回调 `Listener.onBarHeightChanged` 通知 `RtFloatingService`：重新按新高度避让键盘与屏幕底边并显式 `updateViewLayout`，WRAP_CONTENT 窗口随内容即时缩放，拖动 / 收起动画按当前实际高度计算。验证：`rt_input_store_test` 新增 1 条（多行文本换行原样保留并整段同步）；`:app:compileDebugKotlin` BUILD SUCCESSFUL、`flutter analyze` 改动文件 0 issues、`flutter test test/core/remotetype` 274 条全过。
- **fix** **远程输入悬浮窗按反馈收紧交互 + ACK / 断连诊断（任务 #44 第 1 轮）**：① 展开态横条不再自动收回——去掉 `FLAG_WATCH_OUTSIDE_TOUCH` 与 `ACTION_OUTSIDE` 收起路径、移除返回键拦截，收起只由横条「收起」按钮这一个按钮触发；左侧状态圆环只负责拖动整条（未连接时点按重连）；圆环点按展开保持。② 写字页工具行去掉重复的「悬浮窗」按钮（移除 `RtInputView.onFloating/floatingActive`），悬浮窗开关只保留页面共享头部右上角图标。③ 把两种「没反应」拆开显示并补 ACK 可靠性：`RtSession` 识别服务端投递回执 `{type:'ack', ok:false, status}` → `deliveryFailed`（target_offline / send_failed / forbidden / rejected_empty / unregistered_target 各有文案，此前静默丢弃）；ACK 判重改为解密成功后按 `(sid, seq)` 判重（PC 端 serve 重启换 sid、ackSeq 从 1 重数后仍接受，此前 `seq <= lastAckSeen` 会把重启后的 ACK 全丢掉）；`_attemptReconnect` 补回 `_derived` 赋值；新增文本快照 ACK 看门狗——发出快照 2s 内没收到覆盖它的 ACK 就换新 seq 重发同一份全文快照（幂等，最多 3 次；发送模式句尾 Enter 与重放不重发），重连成功后补发待确认快照；新增 `RtEventKind.ackTimeout`：**连接在线但电脑端未确认**（网络卡顿 / 电脑端被阻塞）与 **socket 已断正在重连**（`disconnected willRetry`）是两套提示——胶囊分别显示「· 待确认」/「· 重连中」，悬浮圆环待确认时显警示点、重连中转圈警示环，横条 hint 区分「电脑端暂未确认」与「连接断开，正在重连…」，悬浮窗内联提示与通知栏文案同步区分；回前台以原生 `isOverlayVisible / isServiceRunning` 对账（系统撤销悬浮窗权限后不再假装显示中）；`RtTextSync` 的 key 兜底提示放宽到 10s 并改为「可能 key 不一致或电脑端被阻塞」。验证：新增 `rt_session_ack_test` 7 条（服务端 ok:false → deliveryFailed、ok:true 不算端到端、PC 重启换 sid 归零仍接受、ACK 丢失看门狗重发收敛且报 ackTimeout 无 disconnected、socket 断开发 willRetry 且 `isReconnecting`、发送模式与重放不重发）；`rt_floating_controller_test` +2（重连/未确认状态与提示拆分、回前台对账撤销权限）、`rt_input_view_test` 断言工具行无「悬浮窗」按钮；`flutter test test/core/remotetype` 273 条全过、`flutter analyze` 0 issues、`:app:compileDebugKotlin` BUILD SUCCESSFUL。
- **feat** **远程输入新增系统悬浮窗（圆环 ⇄ 横条输入框）**：参考 dsh-go `phone/a11y` 悬浮条设计，新增原生 `native/rt/`（`RtFloatingService` / `RtFloatingChannel` / `RtRingView` / `RtBarView` / `RtOverlayModel`）与 Dart `floating/`（`RtFloatingController` / `RtFloatingPlatform`）+ 共享输入控制器 `RtInputStore`。形态：收起态为 56dp 圆环（实心渐变 + 发丝边 + 顶边高光，主色呼吸环 = 已连接 / 旋转环 = 连接中 / 断口警示环 = 未连接，端到端未确认时右上角警示点；可拖动、松手吸边并记忆位置、闲置 4s 变淡、点按展开、长按关闭悬浮窗）；展开态为从同一圆角（28dp）连续变形成横条输入框（EditText + 清空 / 收起 / 关闭键，左侧状态圆环可拖动整条，返回键 / 点窗口外 / 收起键缩回圆环，输入法弹出时按 IME insets 抬到键盘上方，提示条内联显示 2.6s）。**双向绑定**：页面输入框与原生 EditText 共用 `RtInputStore` 的同一个 `TextEditingController` + `RtTextSync` 管线——任一侧改字都走原有虚拟字符 U+200B、composing 挂起、250ms 防抖、隐藏基线、空框退格映射 PC backspace；原生侧同样维护头部虚拟字符与 composing 挂起 / 1.5s CJK 兜底，发送键 = 句尾换行（enter 模式发送清空落历史，shift_enter 只换行），清空遵循「清空仅影响本地输入」偏好，两个方向都按最后文本去回声。入口在远程输入页头部（右上角悬浮窗图标）与工具行「悬浮窗」按钮；权限走 `SYSTEM_ALERT_WINDOW`：缺权限时跳系统授权页并记 pending，回到前台且已授权自动补开。**会话保活（任务易错点）**：悬浮窗只是输入面，WS/加密全在 Dart `RtSession`；关闭悬浮窗窗口（横条 × / 长按圆环 / 通知栏「关闭悬浮窗」）只 `hideOverlay` 移除窗口，不 dispose 会话、不 drop host、不停服务；原生 `RtFloatingService` 用 `specialUse` 前台服务 + `PARTIAL_WAKE_LOCK` 保活进程/Dart 心跳（匹配 Manifest 新增 `FOREGROUND_SERVICE_SPECIAL_USE` 与 service property），只有通知栏「断开连接」/ `disconnect()` 才停服务并 drop 会话；页面退出时若悬浮窗服务在跑则保持 host attached（不被 15 分钟空闲回收），服务没跑沿用原 detach 契约；从最近任务划掉 App 或 finish Activity 时引擎销毁，原生在 `onTaskRemoved` / `MainActivity.onDestroy` 诚实移除悬浮窗并停服务，不留僵尸圆环。验证：新增 `rt_input_store_test`（8 条：悬浮窗输入→同步、页面侧改控制器双向绑定、空框退格 + 隐藏基线回退、enter/shift_enter 发送、清空偏好、超长截断、同文本不回显）与 `rt_floating_controller_test`（7 条：权限 pending/回前台自动补开、无会话/非 Android、状态与文本双向映射、**退出悬浮窗不断开 WS**、通知栏显式断开、原生事件转发、未开悬浮窗仍 detach）；`flutter test test/core/remotetype` 全过（249 + 15 条）、`flutter analyze` 改动文件 0 issues、`:app:compileDebugKotlin` 与 `:app:processDebugMainManifest` 通过（debug APK 构建验证见提交记录）。

## 2026-12-27

### 远程输入（remotetype）

- **feat** **重放按钮接入 mn-rt 0.9.13+ replay 协议（偏好关 = 不清理、整段再输出一遍）**：重放偏好关时不再先发空快照清理 mirror——`rt_session.dart` 的 `rtSyncPlaintext` / `syncText` 新增可选 `replay` 字段（仅 true 时明文带 `'replay': true`，普通快照明文逐字节不变）；`RtTextSync.replayCurrent(clearPcFirst: false)` 只发一条带 replay 标志的完整载荷，PC 端不做 mirror diff/回删、直接把当前内容整段再输出一遍（副本追加）；成功后本地镜像按「PC 内容 = 旧镜像 + 载荷」更新为 `_base = 旧镜像 + 旧 base`、`_lastSyncedPayload = 旧镜像 + 载荷`（可见文本不变），后续普通输入只追加新字符不会回删副本；重放成句尾换行 + enter 模式则归零基线。偏好开维持原来的空快照 + 完整载荷两步（不带 replay）。旧 PC（< 0.9.13）忽略未知字段退化为普通快照等值 no-op（不破坏内容，需 PC 同步升级）。验证：`rt_text_sync_test` 重放用例重写为偏好开/关载荷与 replay 标志、副本后基线与后续输入只追加；`rt_session_plaintext_test` 新增 3 条（replay true 携带 / 默认不带 / 与 enterMode 共存）；`flutter test test/core/remotetype` 249 条全过、`flutter analyze` 改动文件 0 issues；与 mn-rt rt-align 模拟联调确认「输入你好 → 偏好关重放 → 目标框你好你好（仅 type 无 backspace）→ 再打“啊”仅追加 type 啊 → 你好你好啊」。
- **fix** **重放按钮点击无反应（重放偏好关时成 no-op）**：根因是 #38 起偏好默认关「直接发全文快照」，而 mn-rt 是全文快照 + mirror diff：普通输入已同步后 PC 端 mirror 与手机全文相等，`planTransition` 判「无变化」只回 ACK 不注入任何按键，重放按钮看起来完全没反应（98375ee2 只让载荷带隐藏基线并取消待发防抖，不是根因）。修复：重放逻辑下沉到 `RtTextSync.replayCurrent(clearPcFirst:)`——偏好开始终先发空快照清零 mirror（回删相同长度）再发完整载荷；偏好关在本地镜像为空（PC mirror 预期为空）时直接单笔发完整载荷整段注入，镜像非空时兜底先清 mirror 再发全文，保证按钮按偏好真正重打；载荷仍含「清空仅本地」隐藏基线，重放前取消待发防抖，成功后更新本地镜像基线；偏好只作用于该按钮，普通输入/失败重试路径不变。验证：`rt_text_sync_test` 新增 4 条（偏好开/关载荷序列、等值 mirror 不退化成 no-op、隐藏基线 + 取消防抖 + 空内容 -1）；`flutter test test/core/remotetype` 246 条全过；`flutter analyze` 改动文件 0 issues；上轮修复（合成期不回写、空框退格节流、清空仅本地基线、普通输入对齐）回归用例全过。
- **fix** **输入重复/整句重打/标点·空格·Enter 触发重放的根因修复**：①合成期不再用 `rtNormalizeInputValue` 回写控制器——中文输入法按标点/空格提交合成、按 Enter 结束合成时，程序化改 `controller.value` 会重排选区/合成区偏移并触发 IME 重建或重复提交已上屏文字，导致手机端文本被复制（Enter 前消息重复两遍、整句全量重打）；现在仅在 composing 结束后那一帧规整补回虚拟字符。②空框退格判据收紧为「上一帧 raw 恰好只有虚拟字符 + 当前帧整个变空 + 非合成」，并加 150ms 冷却节流，避免 IME 提交瞬间清空或连发被误判成退格、向 PC 反复发 backspace 热键；命中隐藏基线时基线同步回退末位 grapheme。③「清空仅本地」改为保留隐藏基线：后续普通输入按「基线 + 新可见文本」走正常快照对齐，PC 端只追加新内容而不会在下次输入时整段回删重打；「清空」关闭时仍发空快照；重放发送含基线的完整载荷并取消待发防抖，成功后更新本地 mirror 基线——清空/重放偏好只作用于右上角按钮，不绕过普通输入对齐序列。验证：`flutter test test/core/remotetype` 242 条全过（`rt_text_sync_test` 新增 4 条：合成期不回写/瞬时清空不误判、空框退格节流、清空仅本地保留基线、空框退格缩基线 + 清空不限本地）；`flutter analyze` 改动文件 0 issues。
- **fix** **你画我猜表情包在 VE 管理后台「表情包」tab 未登录即显示为空（任务 #158）**：#155 补了 `draw-guess-lua` scope 登记、#157 推了 ve main 并部署，但主人仍判「表情包未接入 ve 表情包系统」。本轮实测线上 tab（未登录）定位根因：表情索引按契约写 `visibility='public'`（fr 客户端匿名读 `/api/v1/kv/public/emoji_<scope>:index?groupId=190`），而 ve `game-skin-admin` 的表情 tab 只走 RBAC 鉴权读 `GET /api/v1/kv/:key`（需 Bearer + 组内 read+）——未登录 / 无组内读权限时该读 401，四个 scope 计数全显示「…」、面板显示「共 0 个表情 / 还没有表情」，于是被读成「未接入」。修复（ve `d9b1a9c0`，Deploy `51972900118` 成功）：新增 `kvHelpers.readKvIndex`——已登录优先 RBAC 读（带 `myRole` 决定 `canEdit`），未登录或 RBAC 读失败时落到匿名公开读兜底；`EmojiListView` 不再以「已登录」为前提才 `loadIndex`，scope 计数同走兜底，未登录徽标旁补条数；写操作仍由 `canEdit` 把门。fr 客户端零功能改动（`EmojiBundle.forGame` 本就匿名读 common + game），新增契约回归 `test/core/game_kit/emoji/emoji_bundle_test.dart`（只打 public 端点且不带鉴权头 / 12 个表情全进 `byId` / game 覆盖 common 同 id / game 索引缺失静默回退）。验证：ve vitest `emoji-public-read` 修复前 3/4 失败、修复后 4/4；线上匿名访问 tab 现在显示「你画我猜 12」「通用 13」并渲染 12 张小豆子表情，KV 请求全部 `200 /api/v1/kv/public/*`、零 401。详见 `.tool/158/REPORT.md`。

## 2026-12-26

### Lab（lab）

- **fix** **你画我猜小豆子表情包整体重制（任务 #154）**：KV `emoji_draw-guess-lua:index` 的 12 张小豆子表情全部重绘到 v4——①根因修复：v2 把 320 画布按 160 导出，9px 像素块被切成 4.5px、块边全线混色（18 色变 94 色，整张发糊），v4 改为原生 320 画布直出、裁 216×216（24×24 块网格对齐），零重采样、色板保持原版色系；②**表情「人类化」**：v2/v3 的 3×3 大块眼被主人判「不是人的表情」，v4 改用 3px 细粒度子块（仍对齐网格）画真正的动漫五官——上睑弧线 + 大瞳孔 + 粉色渐层 + 白高光 + 下睫毛反光，怒/愁眉形，有弧度的嘴（ω 猫嘴 / D 形开口舌 / 撇嘴 / 波浪 / 嘟嘴 / 大喊白牙 / 歪嘴得意）；③**全套无墨镜**：`douzi-cool` 不再合成 `shades.png`，改为眨眼 + 歪嘴 + 星芒；公共包 `emoji_common:index` 里那张墨镜黄脸 `cool` 一并移除（象棋 / 跳棋 / 画猜共用 common 作用域，一处去墨镜全房生效）；④点缀细粒度化：泪滴 / 汗滴 / 爱心 / 怒符 / ?/Zzz / 星芒全部按 3px 网格重画。id 与线上一一对应（12 个 id 不变，仅 fileId / version 变更），客户端代码零改动。验证：匿名读回 index 12 条、逐张 `GET /files/<fileId>` 校验 PNG 头与 sizeBytes 一致；真实 `BoardChatOverlay` 表情 tab 前后对照 golden（`.tool/154/screenshots/`）；`flutter analyze` 0 新增、`draw_guess_lua_test` 17/17。生成器 `gen_stickers_v4.py` 可复现（已入 nx-sk 条目 `e_my4aljfsd800aca1`）。

- **fix** **你画我猜小豆子表情在 VE 管理后台「表情包」tab 不可见（任务 #155）**：12 张 v4 表情早已匿名可读（KV `emoji_draw-guess-lua:index` 12 条 version=5，逐张 PNG 头 / sizeBytes 一致），但管理后台表情包 tab 的 scope 切换器（ve `game-skin-admin` 的 `EMOJI_SCOPE_REGISTRY`）只派生自 `GAME_SKIN_REGISTRY`（common / chess / gomoku），无皮肤管线的 draw-guess-lua 从未登记，故主人看不到。修复在 ve 仓库 `emojiRegistry.ts` 显式补 `draw-guess-lua` scope（displayName「你画我猜」）；fr 客户端零改动，仅补 `emoji_pack_meta.dart` 的 scope 登记约定注释。上线后管理后台表情包 tab 将出现「你画我猜」切换项并列出 12 张。验证见 `.tool/155/REPORT.md`。

## 2026-12-25

### 个人页退役（profile / lab / nav）

- **refactor!** **「个人」页退役，banner 与原生功能测试迁为 Lab demo（任务 #143）**：`lib/screens/profile` 整目录删除——`ProfilePage` 容器不再存在，`core-profile` 从导航目录（`nav_catalog`）与出厂钉选（`kDefaultNavPins`，改为 实验室 · 游戏中心）中移除，`fr://lab/core/profile` 不再映射页面（`LabCoreHandler` 兜底「未知页面」）。两个设计原样迁为 Lab demo：①「轮播图 Banner」（`fr://lab/demo/banner`，`lib/lab/demos/banner_demo/`）——SliverAppBar stretch 下拉回弹 + 圆角 mask 无缝衔接的 iOS 手感、SpringyBanner / BannerCropPage 裁剪 / `HomeBannerCache` 预热全量搬移，仅把功能菜单列表替换为说明文案，配专属 SVG `60-banner`；②「原生功能测试」（`fr://lab/demo/native-test`，`lib/lab/demos/native_test/`）——本地通知 / 原生媒体 / 系统功能 / 权限设置四子页整块搬移，配专属 SVG `61-native-test`。原目录里的彩蛋链（彩蛋菜单页 / 人物小谱 / 好感度 / 衣柜）与「个人页」本身解耦，平移到 `lib/screens/easter_egg/`（设置页页头单击彩蛋入口不受影响）。测试同步：`home_banner_cache_test` 迁 `test/lab/banner_cache_test.dart`，钉选 fixture 全部从 `core-profile` 换为有效 id，`migration_test` 保留 `fr://lab/core/profile` 只断言 handler 类型（页面映射已退役）。验证：`flutter analyze` 0 error（仅剩 8 条既有 deprecated info / 2 条既有 warning）；相关测试全过（icon 契约 4、demo slug、迁移冒烟、钉选系列、彩蛋链、宠物 / 衣柜、golden 2 张重生成）；既有红测试（line judge / notion 需 token / 日历 golden / storage_db_tab）stash 基线复核同为失败，非本次引入。

### Lab（lab）

- **feat** **SVG 图标升级为 `DemoPage` 必须实现的接口（任务 #41）**：`DemoPage` 新增抽象 getter `iconAsset`（专属 SVG basename，不带 `.svg`）——不实现就编译不过，强制每个新 demo 自带图标；删除 `core/ui/lab/icons/main.dart` 里的集中 `slug→asset` 映射表（`LabIconKind` / `labIconForDemoSlug` / `allLabIconAssetBaseNames` / `debugLabIconMapping`），`DemoRegistry.register` 以 assert 校验 `iconAsset` 格式，并新增由注册表派生的 `allDemoIconAssets` 供启动预热。全部 60 个 `DemoPage` 子类逐个声明 `iconAsset`（含变基合并进来的新 demo 你画我猜）；为 4 个缺图 demo 新设计专属双色 SVG（沿用 `#2B3445` 主轮廓 + `#5B7CFA` 强调、viewBox 32×32、2.4 圆头描边）：「沙漏倒计时（sandglass-rive）」→ `56-sandglass`、「会话管理（session-host）」→ `57-session-host`、「斗地主（doudizhu-lua）」→ `58-doudizhu`、「你画我猜（联机）（draw-guess-lua）」→ `59-draw-guess`（画架+蓝色涂鸦线），其余 55 个沿用原图（`focus` → `55-pomodoro`、`timetable` → `54-timetable` 等）；全仓 59 张 SVG 与 59 个已注册 demo 一一对应。调用方统一改读实例属性：`DemoCard` 入参 `demoSlug` → `iconAsset`、`nav_catalog` 的 `labIconAsset: demo.iconAsset`、详情页 / 收藏面板 / 启动预热走 `demo.iconAsset` / `allDemoIconAssets`；顺手删除 `GameMeta.labIconKind` 死字段及游戏中心 `_CenterIcon` 的 SVG 分支（从未被赋值）。`test/lab/lab_icon_test.dart` 重写为端到端强契约：全部已注册 demo 的 `iconAsset` 合法且互不重复、每个 SVG 可加载可被矢量管线解析且含主题色锚点、注册表与 `assets/lab-demo-icons/*.svg` 双向一一对应（无孤儿）；同步修掉 `test/widgets/nav_entry_icon_test.dart` 自 36771288 改 `CustomPaint` 同步绘制后残留的 `SvgPicture` 断言（既有红测试）；更新 A03 / A04 / A09 / Eb01 相关文档。验证：`flutter analyze` 改动相关 9 个目标仅剩 2 条既有 info（`lab_panel_content.dart:155/157` `deprecated_member_use`，非本次引入）；相关 10 个测试文件 77 条全过（`lab_icon_test` 4、`nav_entry_icon_test` 11，加 `demo_slug_test` / `demo_session_host_test` / `nav_catalog_dedupe_test` / `game_center_catalog_sync_test` / `game_center_catalog_test` / `game_center_header_test` / `lab_icon_flash_test` / `draw_guess_lua_test`）；4 张新 SVG 均经 `vg.loadPicture` 渲染 PNG 肉眼自检通过。

## 2026-12-24

### 远程输入（remotetype）

- **fix** **写字页菜单 / 抽屉不再重新拉起输入法 + IosSheet 抽屉改通栏贴底（任务 #40 第 3 轮）**：①点「快捷键」→「显示 / 编排」或直接点「历史」时，先主动 `unfocus` 输入框再弹菜单 / 抽屉——此前用户按返回键隐藏 IME 后焦点仍留在输入框，菜单关闭时路由把焦点还回输入框，触发 `TextInput.show` 把输入法重新拉起、与刚弹出的抽屉抢屏；现在打开菜单即收键盘，关闭后也不回弹。②`IosSheet` 组件改为通栏贴底形态：左右底三条边贴屏幕边、只圆上角、无投影、去掉四周 10dp 留白，并统一与键盘几何解耦（`ignoreKeyboardGeometry`），移除 `edgeToEdge` 开关——RT 快捷键各抽屉与日历任务抽屉 / 选择器 / 设置抽屉全部统一为贴底抽屉（此前默认是四周留白的浮卡，底部不连屏幕底边）。验证：`dart analyze` 0 issues；`ios_components_test` 新增 2 条（贴底通栏几何 + 只圆上角无投影；fillHeight 撑到 heightFactor 仍贴底）、`rt_input_view_test` 新增 1 条（输入框握焦点时点快捷键→显示 / 编排 / 历史均不再拉起 IME，`TestTextInput.isVisible` 恒 false）；`test/core/remotetype` 238 条 + `test/core/ui` 38 条 + 日历抽屉 / 菜单相关 40 条全过；`calendar_task_sheet_test` 选择器断言同步为贴底（日历 golden / perf 用例为既有环境失败，stash 基线同样失败）。
- **fix** **写字页头部四按钮顺序调整（任务 #39 第 2 轮）**：顶部工具行四颗按钮从左到右改为 **快捷键 / 历史 / 清空 / 重放**（上一轮为清空 / 重放 / 历史 / 快捷键），仍全部同一行右对齐；同步更新 `rt_input_view_test` 的顺序与靠右断言。验证：`dart analyze` 0 issues；`test/core/remotetype` 全量 237 条全过。
- **feat** **写字页头部四按钮右对齐 + 快捷键 iOS 菜单 + 清空/重放偏好 + 空框退格映射 PC（任务 #38 第 1 轮）**：①顶部工具行收成四颗同款浮卡按钮并整体右对齐——**清空 / 重放 / 历史 / 快捷键**；「历史」从快捷键托盘搬出（历史不是快捷区的功能），托盘只保留 chips；「快捷键」本身成按钮，点开 iOS 贴锚点弹出菜单（`showIosPopover`）只列「显示」（托盘外观）与「编排」（快捷键列表），不再常驻三颗 ghost 按钮。②RT 设置「输入」新增两个偏好并持久化：「清空仅影响本地输入」默认**开**（清空只清手机输入并取消待发同步，不碰电脑端；关则发空快照让 PC 回删同长度内容）、「重放前清理电脑相同长度」默认**关**（重放只把全文作为一次新输入发出；开才先发空快照清零 mirror 再重发）。③输入框头部常驻零宽虚拟字符（`data/rt_input_text.dart`，U+200B）：可见内容为空时手机键盘退格能删掉它，同步管线识别为「空框退格」→ 立即补回虚拟字符并向 PC 发一次 `backspace` 热键，解决「手机已删空后无法再删 PC 字符」；所有同步 / 历史 / 字数只看可见文本，粘贴或语音整段替换会自动补回虚拟字符、不误判为退格；提示改叠层（虚拟字符不挡 hint）。④快捷键相关抽屉（显示配置 / 历史输入 / 列表编排 / 单条编辑 / 默认库 / 录键）全部改用 `IosSheet`（左上 ✕ 关闭、右上 ✓ 确认，底部取消/完成按钮移除）；`IosCircleButton`（ios_sheet 头部两钮）改为扁平淡线风格——去渐变、去投影、去高光画笔，只留 1dp 浅描边 + 纯色底，按下轻微回缩染色；顺带修掉虚拟键盘行宽未扣内边距导致的 16dp 溢出。验证：`dart analyze` 0 issues；新增/更新测试 `rt_input_text_test` 9 条、`rt_text_sync_test` 9 条、`rt_input_view_test` 4 条、`rt_settings_input_prefs_test` 3 条、`rt_shortcut_sheets_test` 6 条、`ios_components_test` 11 条；`test/core/remotetype` 全量 248 条 + 日历抽屉相关 12 条全过。

### 个人页 / 设置页（profile）

- **fix** **小豆子桌宠「单击仍然进拖动态」再修（任务 #119）**：#116 补空 `onTap` 只恢复了手势竞技场竞争，但 `onPanStart` 有**两条**触发路径，单击时手指在屏上来回滚动都能走到（纯框架探针实测）：(a) pan slop 按**累计路径**算（真机 `FlutterView` 把 `ViewConfiguration.getScaledTouchSlop()` 喂进 `DeviceGestureSettings`，panSlop ≈ 16dp；测试环境 `kPanSlop`=36px）；(b) Tap 识别器在净位移 > touchSlop（真机 ≈ 8dp，测试 18px）时自我否决，pan 成了竞技场唯一成员而「默认判胜」。修复把「进拖动态」从 `onPanStart` 挪到**净位移**（落点 → 当前位置）≥ 24px 之后（高于两条路径的线）：单击滚回原点净位移≈0，真实拖拽必然持续远离落点；门槛前的位移按 slop 语义吞掉不补进人物偏移；落点只记第一根手指，该指针 up/cancel 即清（多指不覆盖、无脏落点）。验证：`dart analyze` 0 issues；`character_profile_pet_test.dart` 6/6（新增 r23 回归「累计 80px / 净 ≤20px 滚动单击全程无柔光、人物不动、held 不写；5px×6 小步真实拖拽照常点亮」）；手机尺寸 touch 探针前后对照：8px 抖动慢点按 320ms held=true 帧 8→0、`_grab` 气泡 0.86→0、人物位移 6.5px→0.01px、全窗像素差 20.2 万→0.47 万；鼠标 4px 抖动单击 held 6→0 帧（鼠标 slop 仅 2px，单击极易触发）；60px 真实拖拽照常（mood 1.0 / 位移 40px）。证据存 `.tool/119/`。

## 2026-12-23

### Lab（lab）

- **feat** **nx-kn 编辑页：AI 触发立即执行 + 定制 SVG 图标（任务 #14）**：① 去掉「AI 修复红链」输入框——顶部 AI 触发钮点一下直接调 `obsidian.ai`（带当前文件 / vault，提示词用 nx-kn 默认 SOP），AI 命令未配置时仍先进设置页；② 为这一页独立设计一套双色 SVG 图标（`assets/nxkn-icons/`：`ai-repair` 链环+星火、`link-break` 断链+星火、`edit` 笔尖、`preview` 阅读页、`save` 书签勾、`settings` 滑杆、`mark` 书本星火、`empty` 翻开笔记本+断链插画），新增 `NxKnSvgIcon`（`nxkn_icons.dart`）按主题替换主轮廓/强调色占位（含半透明 8 位色）、资产缺失走兜底图标；替换顶部 AI 触发 / 保存 / 预览切换 / 红链扫描与编辑页红链 / 侧栏 mark 与设置 / 空态插画，不再用通用 Material 图标。验证：`dart analyze` 0 issues；新增 `nxkn_icons_test.dart` 4 条（占位色替换含大小写/半透明、全部资产存在且不含 `<text>`、全部渲染成 SvgPicture、缺资产兜底不抛）；页面测试更新 AI 触发断言为「不弹框、直接发请求」并仍弹结果；4 条页面 + 35 条 markdown 组件测试全过。
- **feat** **nx-kn 返回键栈、单一 AI 触发与侧栏设置页（任务 #12）**：系统返回栈改为「设置页 → 笔记主界面 → 左侧栏 → 退出」——正文里按返回先拉出左侧栏（不再直接退出），侧栏已开时再按才退出本页；设置页按返回先退回笔记主界面。全页只保留顶部一个 AI 触发按钮：移除正文头里的「AI」按钮、底栏的 AI 命令回显 +「配置 AI」、空态里的「AI 修复」（底栏只留字数/行数 + 编辑/预览标记）；AI 命令未配置时点唯一触发钮直接进设置页并提示。左侧栏底部新增「设置」入口，右侧主卡展示配置：AI 命令模板（预填当前值、提示 `{prompt}` 占位、保存调 `settings.set`）、仓库列表（列出 vault 并可直接切换，与侧栏 vault 选择器同源）、连接信息（电脑 / 应用 / bridgeId / vault 路径）；设置页顶部「完成」与返回键均可回到主界面。验证：`dart analyze` 0 issues；新增 2 条页面测试（返回栈与单一 AI 触发/侧栏入口/空 AI 进设置/完成返回；设置页 AI 命令预填→保存调接口 + vault 切换）并更新既有 AI 触发用例走新触发钮，4 条页面测试 + 35 条 markdown 组件测试全过。
- **feat** **nx-kn 正文显示 / 编辑体验（任务 #11）**：`NxKnNotesPage` 正文新增「编辑 ↔ 预览」切换与横滑 Markdown 工具条，并抽出三个配套组件——`nxkn_markdown.dart`（渲染：复用 `flutter_markdown` 的 GFM，补 Obsidian frontmatter 属性卡（creatime / tags / bklink 等按字段与 chip 展示）、`[[双链]]` 可点与 `![[嵌入]]` 路由、软换行保留；标题 / 列表 / 待办 / 引用 / 表格 / 代码块统一样式表）、`nxkn_markdown_image.dart`（vault 图片：`![[a.png]]`、`![[a.png|300]]` 与标准 `![alt](path)` 都按笔记目录 → vault 根候选路径经 `obsidian.asset` 取字节，带缓存、加载态、失败重试、SVG 与 `Image.network` 远程图、点开全屏缩放；路径逃出 vault 或找不到只坏自己一块、不连累正文）、`nxkn_markdown_edits.dart`（纯文本编辑操作：粗体 / 斜体 / 删除线 / 行内码包裹与解包、标题 `#→##→###→无` 循环、列表 / 待办 / 有序 / 引用前缀按行切换且支持多行选区与缩进保留、链接 / 双链 / 代码块 / 分隔线插入、图片嵌入插入）。编辑页复用 `MdListContinuation` 回车续列表；预览里点 `[[双链]]` 按 RPress 文件夹语法（`A.md` 的 `[[bbb]]` → 先试 `A/bbb.md`）再回落 vault 根找笔记打开（有未保存修改先询问丢弃）；工具条「插入图片」列出笔记目录里的图片附件点选，或手动输入 vault 路径 / https 链接。验证：`dart analyze` 0 issues；新增 `test/lab/demos/mnws/nxkn_markdown_test.dart` 35 条（frontmatter、候选路径、编辑操作、渲染 / 双链 / 图片成功失败重试 / 全屏、工具条）；`test/lab/demos/mnws/nxkn_notes_page_test.dart` 2 条（既有装配用例仍过 + 新「编辑工具条 → 预览渲染 frontmatter/双链/vault 图片 → 缓存 → 双链跳转」整链）；`test/api/mnws/nxkn_api_test.dart` 7 条与 `test/core/note/md_composer_test.dart` 19 条回归全过。
- **feat** **mn-ws 面板接入 nx-kn 笔记编辑容器页（任务 #7）**：应用识别表新增 `nx-kn`（`lib/lab/demos/mnws/mnws_app_views.dart`），点开进入 `NxKnNotesPage`——复用 AI 助手的 `SwipeRevealShell` 容器：侧栏 = 目录模块（vault 切换、目录翻阅、新建笔记 / 新建目录、重命名移动、删除移入 `.trash` 或彻底删除、红链扫描），主卡 = 正文编辑（乐观锁 `expectedSha256` 保存、附件预览图片 / 元信息、RPress 红链「预演 → 创建」、AI 命令触发按钮、`settings.aiCommand` 配置）。数据层 `lib/api/mnws/nxkn/nxkn_api.dart`（`NxKnApi extends MnWsAppClient(app: 'nx-kn')`）由 `package:nx_kn_client` 的生成客户端解包，调 nx-kn 的 obsidian.vaults/tree/note/write/mkdir/move/delete/asset/repair/ai 与 settings，附件走 `callBytes` 二进制通道；nx-kn 的 `pnpm gen:dart` 契约产物以路径依赖 vendored 在 `packages/nx_kn_client/`（分析器排除生成代码 lint）。验证：`dart analyze` 0 issues；`flutter test test/api/mnws/nxkn_api_test.dart` 7 条 + 容器页 widget 装配测试 1 条（目录→编辑保存→红链预演/创建→AI 触发）+ 既有 mnws 端点测试 14 条全过。

### 个人页 / 设置页（profile）

- **fix** **小豆子桌宠单击不再进「拖动态」（任务 #116）**：根因是 #107 彩蛋页单页化删掉翻页容器后，人物面板 `GestureDetector` 的 pan 识别器成了手势竞技场唯一成员——Flutter 对唯一成员「按下即判胜」，于是单击也触发 `onPanStart`（写 VM `held=true` + 亮全屏抓起柔光 + 嘿咻气泡，真机手指微位移还会真的拖动人物几像素），表现即「只是点击却进入拖动态」；此前 r18 归因的「riv 按下 listener 电平写 held」经 r22 探针复盘确认是误诊——held=true 实为 fr 侧写入（riv 的 `dragStart` 不在裸 down / 4px 微动上触发）。修复为面板 `GestureDetector` 补一个空 `onTap`（`_onPanelTap`），让 Tap 识别器进竞技场竞争：无位移的按下在 up 时判给 tap（pan 不启动）、位移越过 slop 才由 pan 接管拖拽；riv 的 `Tap` trigger 仍由其内部 click listener 自触发，不受影响（riv 内部 listener 不参与 Flutter 手势竞技场，指针事件照常到达 riv 画布）。验证：`dart analyze` 0 issues；`character_profile_pet_test.dart` 5/5（新增 r22 回归「plain tap must not enter drag state」：零位移按住 400ms / 4px 抖动单击期间抓起反馈恒灭、真实拖拽照常点亮 + 回弹；r18 旧用例「jitter tap」按修正后语义改断言 held 全程 false）+ `settings_easter_egg_test.dart` 3/3；探针前后对照：按住期 held=true 帧数 6→0、全窗像素差 45.6 万→0.7-1.2 万（柔光洗罩消失）、`_grab` 探针（mood 透明度）0.615→恒 0，证据存 `.tool/116/`。
- **feat** **小豆子桌宠占位减半 + 彩蛋入口单击化 + 彩蛋菜单整页化（任务 #113）**：①彩蛋页人物 rive 占位从全屏减为居中 0.5×0.5（`character_profile_page.dart` 的 `kDouziPetScale`），拖拽/松手回弹/抓起表情/睡眠链交互原样保留，拖动夹紧仍按整块面板（人物中心不越出画布，缩小后仍可满画布拖动）。②彩蛋菜单触发条件由「连点 5 次」改为「单击」：设置页页头 fr 品牌 lockup（旁路手势竞技场的 `_SingleTapEasterEggTrigger`，位移越 kTouchSlop / 时长超 500ms 判非点按，不抢豆荚 Q 弹 onTap、也不在滚动起手误触）与个人页底部小字（InkWell 单击）两处入口同源。③彩蛋菜单去掉居中弹窗形态（删除 `easter_egg_modal.dart` 的 `showSpringModal` 弹窗），改为整页 `EasterEggMenuPage`（`easter_egg_menu_page.dart`）+ `EasterEggMenuRoute` 的 Q 弹整页过渡（沿用 SpringModalPanel 的 easeOutBack 放大/上浮/淡入语言，底部原页轻压暗），内容保留品牌 lockup / 标题 / 豆点分隔 /「人物小谱」菜单行 / 召回脚注，点菜单行进入人物小谱页。

## 2026-12-17

### Lab（lab）
- **fix** **沙漏倒计时 Rive demo 在 Flutter 里整页空白（任务 #38 第 9 轮）**：app 内一直停在「只有卡片轮廓的骨架页」——文字全丢、流沙不动、控制无响应。根因是 `.riv` 的脚本用 AnimaScript（`scripting: wasm`）编译，而 Flutter 运行时（`rive` / `rive_native`）只带 Luau 脚本运行时、没有 WebAssembly 那一套：脚本模块加载失败（`ScriptAsset doesn't have a generator function …`），连带把整页文字一起吞掉。解决：沙图工程为三个脚本各补一份 `.luau` twin（sand/panel/stick），默认切到 `scripting: bytecode` 出 Luau 版 `.riv`（AnimaScript twin 保留，改一行 yaml 可切回），并把该 `.riv` 复制进 `assets/rive/sandglass/`；demo 的 `FileLoader` 改用 `Factory.flutter`（脚本、数据绑定、指针与文字均实测可用，且不依赖原生生图上下文）。验证：CLI `--verify`/`--screenshot` 与生命周期/拖动/预设/配色/自由流速检查全过；在 Flutter 运行时里渲染实测文字、五色卡点、流沙与暂停（暂停后 `fillWidth` 保持不变）、预设与配色点按均生效。

## 2026-12-14

### 日历（calendar）

- **feat** **桌面小组件支持自定义背景**（任务 #85，第 7 轮反馈）：日历设置新增「小组件背景」行（仅 Android 显示，右侧回显当前模式），点开为全局 `IosSheet` 抽屉——跟随主题 / 自选图片 / 移除自定义图片，点中即生效。自选图片走系统相册（`image_picker`），选中后拷进应用私有目录（相册给的临时路径会被系统清理），Kotlin 端 `WidgetBackground` 按小组件实际尺寸解码、居中裁切、圆角裁切后经 `RemoteViews.setImageViewBitmap` 渲染（总像素压到 15 万以内，避开 1MB binder 事务上限）；图片上叠一层主题色薄纱（浅 #80FBF8F1 / 暗 #A8161511，随系统深色切换）保证任意图片上文字对比度。设置落 home_widget 全局 KV（`calendar_widget_bg_mode` / `calendar_widget_bg_image`），改动即时刷新「今日日程」与「单任务」两枚日历族小组件；恢复跟随主题同时删除已拷贝的图片文件。注意：RemoteViews 只允许 `@RemoteView` 标注的控件，布局里裸 `android.view.View` 会 `InflateException`（宿主显示 Can't load widget），薄纱层因此用 `ImageView` 承载。

---

## 2026-12-13

### 日历（calendar）

- **feat** **第 6 轮反馈七项：弹窗面板全局件收口 + 提醒间隔滚轮 + 小组件自有底与品牌字体 + 文案减负**（任务 #83）：①任务抽屉的提醒三行（提前量 / 次数 / 间隔）从内联 chip 展开条改为弹全局件选择抽屉（`IosSheet` + `IosSettingsCard` + `IosSettingsRow`，点中即回、选中行带 ✓），次数间隔不再以 chip「tab」形态出现。②提醒间隔改滚轮时间 picker（时 + 分两列，与时间选择器同款），自由选择替代固定档位，确认带回总分钟数；行值展示支持「X 小时 Y 分钟」换算，滚轮下方新增换算说明行。③日历族桌面小组件自有底板：新增 `calendar_widget_background`（暖米底 `c_surface`，浅 #FBF8F1 / 暗 #161511 随系统深色切换），替代与课表等共用的通用灰白底。④小组件全部文字（标题 / 日期 / 时刻 / 任务标题 / 空态 / 完成态）统一设置页「fr」字标同款 Nunito ExtraBold（API ≥ 26 经 values-v26 生效，低版本回退系统字体；中文字形自动回退）。⑤日历页标题「茶禅日历」→「日历」（通知渠道描述与 Lab 调试台 / UI Lab / 日历 demo 同步去「茶禅」）。⑥月收起态任务面板底部「添加任务到 X月X日…」快速添加行（占位说明 + 圆形提交键）整行删除：新建入口收敛为全局「＋」FAB 与周/日草稿条；随行移除的还有面板的键盘让位分支、FAB 带回填逻辑与 `onQuickAdd` 全链路。⑦冗余解释语清理：顶栏副标题「拖动、滑动、直接编辑」、月收起态副标题「收起态 · 上滑展开整月」、周/日副标题「点空白处新建」删除，月面板空态副行「下方面板可直接添加」（指向已删的快速添加入口）一并移除（日期 / 农历 / 周序 / 安排数等信息性文案保留）。

- **feat** **月收起态任务面板减负 + 悬浮钮缩小 + 周/日任务交互统一**（任务 #82，第 5 轮反馈）：①日面板头部（日期/星期/计数行 +「＋」圆钮 + 农历行）整体移除——日期上下文由月历卡承担，新建入口收敛为快速添加框与全局「＋」两处。②日面板贴内容收尾：任务列表不再永远撑满面板，任务少时卡片在快速添加行下方结束，收起态「占位太低、卡片内底部大片空白」消除；任务多时列表仍占满剩余空间并内部滚动，滚到底时最后一行停在悬浮钮让位带上方（让位高度只在溢出时生效且随 FAB 实际尺寸走，短列表与快速添加之间不留固定空白）；贴内容高度若把快速添加行落进「今/＋」悬浮钮带（「＋」会盖住提交键），面板自动回填满视口让提交行落到带下方；键盘弹起时面板仍铺满、快速添加行贴键盘。③悬浮「今」「＋」圆钮从 44/52 缩到 36/42（图标/投影等比收小）。④周/日任务交互统一成一套：新建只保留「点空白 → 草稿条 → 点草稿条 → 表单」一条链，周/日两页完全一致，旧日页独有的「长按空白直接落块」移除（与草稿条链重复且两页不一致）；任务块点按 = 编辑表单、长按 = 悬浮菜单（编辑/完成/删除/添加到桌面）、上下圆点拖拽 = 改时长，口径不变；周页副标题「拖动空白处新建」改为与实际行为一致的「点空白处新建」；周页顶部全天任务 chip 补上点按编辑（此前纯展示、全天任务在周页进不了编辑）。

- **feat** **月/年观感整备 + 周日时间轴草稿条新建流程 + 每年重复提醒 + 日历桌面小组件**（任务 #80，第 3 轮反馈七项）：①月面板删除全部边框线（卡片 1px 描边与快速录入区顶部分隔线一并去掉，层次只靠 surface 底色差）。②月转年动效删除回弹：ghost 变换不再走过冲关键帧（收拢方向本就无过冲，展开方向改单调缓动），胶囊页签按钮的 easeOutBack 回弹曲线改 easeOut。③顶栏「⋯」日历设置从锚点弹出菜单改为全局 `IosSheet` 上滑抽屉（`IosSettingsCard` / `IosSettingsRow` / `IosSwitch` 承载显示已完成、周一作为一周开始、回到今天），头部圆钮支持去阴影（`IosSheet.buttonShadow` / `IosCircleButton.shadow` 新参数）。④周/日时间轴事件块的上下调整手柄从空心圆圈改为实心圆点，骑在块体上下边缘（Google Calendar 口径）。⑤点时间轴空白不再立刻弹新建面板：先落一条「+ 新建日程」实心草稿条（可拖上下边缘调起止，点别处挪位），点草稿条本身才打开新建面板并预填起止时刻；长按直接建块的行为不变（第 5 轮已按交互统一口径移除）。⑥提醒支持「每年重复」：任务抽屉更多设置新增开关，开启后按月日时刻每年重排（未来两个年度共至多 10 条通知），`CalendarTask.repeatsAnnually` 落库，SQLite 升 v4 自动补列（存量默认不重复）。⑦桌面小组件两枚：「今日日程」日历组件（日期行 + 最多 6 条任务、完成划勾、点按深链回日历页）与单任务组件（任务卡「⋯ → 添加到桌面」系统钉选，多实例各自绑定、增改删勾全量同步）；字体取设置页左上角同款 Nunito ExtraBold（API ≥ 26 生效，低版本回退系统字体）。实现：`lib/native/home_widget/calendar_widget_service.dart`（home_widget 全局 KV + 按实例 id 绑定）、Kotlin 侧 `CalendarWidgetProvider` / `CalendarTaskWidgetProvider` + `fr://calendar` 深链（MethodChannel 翻译表新增 `navigateToCalendar`）。

---

## 2026-12-12

### 日历（calendar）

- **feat** **任务提醒：到点由系统通知栏弹出提示**（任务 #78）：任务抽屉「更多设置」新增提醒配置——提前量（不提醒 / 准时 / 提前 5·10·15·30 分钟 / 1 小时 / 1 天）、次数（1 / 2 / 3 / 5 次）与间隔（1 / 3 / 5 / 10 / 15 / 30 分钟，对齐系统时钟「稍后提醒」口径）：首次按提前量响，之后每隔所选间隔再响一次。任务的创建 / 编辑 / 拖拽改时长 / 完成切换 / 删除 / 撤销删除都会全量重排该任务的系统通知（完成或删除即撤）。实现：`CalendarReminderScheduler` 单例封装 `flutter_local_notifications zonedSchedule`（通道 `calendar_reminders`，exact 精确闹钟优先、权限缺失自动降级 inexact），调度用绝对时刻注册，设备改时区不漂移；全天任务按当天 09:00 作提醒基准。数据层 `CalendarTask` 新增 `reminderLeadMinutes` / `reminderCount` / `reminderIntervalMinutes`，SQLite 升 v3 自动补列（存量任务默认不提醒）；首次启用提醒时请求 Android 13+ 通知权限。通知点按打开应用（跳转对应任务留作后续）。注意：flutter_local_notifications 16.2.0 起调度 receiver 不再由库 manifest 自带，应用 manifest 必须自行声明 `ScheduledNotificationReceiver` / `ScheduledNotificationBootReceiver`（漏声明时闹钟到点广播无人接收、通知静默不弹——模拟器实测踩中）。

---

## 2026-12-11

### 界面（ui）

- **feat** **新增 iOS 设计语言组件库 `lib/core/ui/global/ios/`**（任务 #34）：把此前各模块各写一份的同形态件收成一套 iOS 化组件——`IosSheet` / `showIosSheet`（抽屉骨架，头部左「✕」关闭、中间标题、右「✓」确认；几何复用 `BaseSheetScaffold` 浮卡型）、`IosPopoverItem` / `showIosPopover`（贴锚点毛玻璃弹出菜单，适合右上角工作栏）、`IosCircleButton`（中性 / 强调两色圆钮）、`IosBackButton`（左上角圆形玻璃返回钮）、`IosSwitch`（胶囊开关）、`IosSettingsCard` / `IosSettingsRow` / `IosDisclosureRow`（设置分组卡与展开行）。色源只走 `ColorScheme`，圆角 / 间距走 `AppRadius` / `AppSpacing`，默认文案中文。

### 日历（calendar）

- **fix** **周视图一天多个重叠事件不再溢出到邻日**（任务 #33）：此前同一时段挤四条时，块宽被 12px 下限兜住，总宽超出列宽——第四块直接画到隔壁那一天上；同时窄块里 7px 的固定横向内边距把标题挤成一条竖线、糊住旁边的块。现在泳道数按列宽自适应（每条至少 20px 放得下一行标题），周视图优先显示前三条、窄屏退到前二条，裁掉的用「+N」角标提示（落在簇下方，不压块体、不盖拖拽圆点）；块内横向内边距随块宽收窄、内容裁到圆角框内。日视图（单列）宽度充足，不削减、行为不变。

- **feat** **日程抽屉改 iOS 形态：左 ✕ 右 ✓、正文全是设置卡、保存按钮不再放抽屉最下面**（任务 #34）：新建 / 编辑抽屉改为浮卡 + 头部「✕ / 标题 / ✓」，正文是两张设置卡（标题输入卡 + 开始/结束/更多设置时间卡），全天开关与备注收在「更多设置」展开区里；✓ 的可用态仍由标题非空驱动。日期 / 时间选择抽屉同步换成同一套头（底部确认按钮一并移除）。编辑改开始日期时结束时间跟着平移，保持原时长。

- **refactor** **日历弹出菜单与开关上收进 iOS 组件库**（任务 #34）：删除日历域内的 `calendar_popover.dart`，顶栏「⋯」与任务行「⋯」两处菜单改用 `showIosPopover`（贴锚点、弹簧入场、开关行就地生效不变）；`CalendarSwitch` 删除，改用 `IosSwitch`。紧凑导航（远程操作页、课表页）的返回钮改走 `IosBackButton`，尺寸常量与 `kIosBackButtonSize` 同源，视觉不变。

---

## 2026-12-10

### 日历（calendar）

- **fix** **周/日视图时间轴与日期条对齐 + 首行时刻不再被裁**（任务 #28）：周条 / 全天行 / 时间轴三处此前各用各的左留白——周条铺满整宽、时间轴从 38px 之后起排，事件块整体右偏、对不到日期正下方。新增 `kCalendarTimelineGutter = 38` 三处共用：周条 `Padding(left: 38)`，全天行的「全天」标签占掉刻度栏宽度，时间轴 `_labelWidth` 直接引用同一常量。另外时间轴滚动区顶部留 6px——首行 `06:00` 标签做了 `-6px` 上移对齐网格线，没有这段余量会被滚动视口从中间裁断（截图里显示成「U6:UU」乱码）。

- **fix** **月历收展端点越界后内容不再反向追随手势**（任务 #28）：`CalendarMonthGridContent._sync` 此前沿用原型的 `calendarRubber(-collapse*range)` 并加在 `translateY` 上——月历收成单周后继续上拉，外框已停在单行，内部 7 天却被推着往下走。收展是硬边界：越过端点后只有拖拽阻力，内容停在端点姿态。

- **fix** **时间轴跨天事件：key 冲突 + 按日裁剪**（任务 #28 调试台暴露）：同一条跨天任务在周视图 7 列各出现一次，事件块 key 只用 `task.id`，Stack 里撞 key（debug 断言失败）；块体几何用 `hour - 6` 硬算，次日 00:00 会被当成当天 00:00，中段整天的事件算出 `bottom <= top` 后整条消失。改为 key 带列号（`'${task.id}:$c'`），几何按「距本列 0 点多少分钟」换算并与本列日期窗口求交，网格 06:00 之前 / 24:00 之后的部分裁掉。

- **feat** **日历浏览器调试台**（任务 #28）：新增独立 Web 入口 `lib/dev/calendar_lab/main.dart`（`flutter run -d chrome -t lib/dev/calendar_lab/main.dart`），**页面本体直接用正式 `CalendarPage`**，不复制 UI——复制会让后续每次修改都要改两处。`CalendarLabApp` 用 `ProviderScope` 覆盖 `sqliteCalendarRepositoryProvider` / `sqliteSettingsRepositoryProvider`，`CalendarPage` 走 override 分支不再打开 SQLite / Hive。假数据 `CalendarLabRepository` 是**可写内存仓储**（增删改勾选真实生效），语义对齐 `SqliteCalendarRepository`（跨天任务出现在每一天、`taskDateKeysBetween` 的 `end` 含当天、全天优先 → 未完成优先 → 开始时间），种子覆盖泳道重叠、全天、已完成、跨零点、其它月份。URL 直达：`?tab=year|month|week|day|agenda`、`?collapsed=1`、`?dark=1`。同一页面也注册进 UI 原型台（`prototypes/calendar/`），可借用原型台的比例 / 缩放工具栏。

### 界面 / 设置（ui / settings）

- **feat** **浏览器 UI 原型台 + 左右滑外壳基础设施**（UI 快速开发）：新增独立 Web 入口 `lib/dev/ui_lab/main.dart`（`flutter run -d chrome -t lib/dev/ui_lab/main.dart`），只依赖 Flutter / 项目主题 / `core/ui`，不启动 Hive / SQLite / MethodChannel / Rive，支持热重载、7 套主题切换、全屏预览与比例 / 缩放工具栏（默认手机比例，自适应 / 9:16 / 3:4 / 1:1 / 16:9 / 自定义比例，50%–150%，可隐藏工具栏）与原型索引；首个原型 `swipe-shell` 用假数据覆盖长列表冻结、横向胶囊条内层优先、左滑删除方向闸门，并带实时调参面板（侧栏宽度 / 圆角 / 入场收缩 / 不透明度 / 投影 / 时长 / 甩动阈值 / 越界阻尼）。同时把 `lib/screens/ai/ai_container.dart` 的左右滑外壳抽为 `SwipeRevealShell`（`lib/core/ui/global/swipe_shell/`）：手感参数保持第 12 轮反馈（inset 12²、opacity .2+.8t、圆角 44（拖动一开始固定）、fling 500、320ms easeOutCubic），宽度改为按增长顺序分配（见 #26 / #27 条目），业务侧栏 / 回退栈 / 选页仍留在原文件，本轮不改 AI 入口。验证：`flutter analyze` 新增目录零问题；`flutter test test/core/ui/swipe_reveal_shell_test.dart` 8 条全过（程序化开合 / 方向闸门 / 横向占优 / 右滑展开 / 点按收起 / onOpenChanged / 越界阻尼截断 / 拖动圆角固定），`test/lab/ui_lab_test.dart` 3 条全过（首页 / 工具栏隐藏恢复 / 调参面板）；`flutter build web --release -t lib/dev/ui_lab/main.dart` 构建通过。文档：`docs/dev/ui-lab.md`。

- **fix** UI 原型台**固定手机比例 + 屏幕外硬裁切**（任务 #21）：① 手机比例预览固定 390×844、按窗口高度最大化，手机屏幕加圆角边界，并用 `ClipRRect + ClipRect + FittedBox(hardEdge)` 双重硬裁切，主卡 / 侧栏 / 阴影超出手机比例的部分不再绘制；② 保持原交互设计——**左侧列表在下层、视觉次级，右侧主卡在上层、是主面板**；`SwipeRevealShell` 的 `Stack` 显式 `Clip.hardEdge`，主卡右移只露出下层列表，不把内容画到屏幕外；③ 侧栏补「收起侧栏」按钮。验证：`flutter analyze` 新增目录零问题；`test/core/ui/swipe_reveal_shell_test.dart` 7 条、`test/lab/ui_lab_test.dart` 3 条全过；`flutter build web --release --pwa-strategy=none -t lib/dev/ui_lab/main.dart` 构建通过。AI 外壳未迁移，仍保持原 push 交互。

- **fix** 左右滑外壳**拖动时圆角不再变化**（任务 #23）：主卡左侧圆角从「随进度 0→44 渐变」改为「收起态 0 / 一开始拖动即固定 44」，拖动全程角形状不变；`SwipeRevealStyle.radiusRamp` 一并移除。验证：`flutter analyze` 新增目录零问题；`test/core/ui/swipe_reveal_shell_test.dart` 8 条（含新增「拖动圆角固定」）、`test/lab/ui_lab_test.dart` 3 条全过；`flutter build web --release --pwa-strategy=none -t lib/dev/ui_lab/main.dart` 构建通过。

- **feat** 左右滑外壳**展开态变浅 + 冻结主卡**（任务 #24）：侧栏展开（含拖动中）时主卡随进度**变浅**——用 `ColorScheme.surface` 盖在主卡内容上（`SwipeRevealStyle.mainVeilAlpha`，默认 0.18，可调 0–0.4），内容向背景色靠拢而不是被压暗（参考豆包）；并用 `AbsorbPointer` 锁住主卡内部的滚动与点击，避免误操作；「点主卡收起」仍保留。遮罩不吃指针，变浅层随主卡圆角裁切。

- **feat** 左右滑外壳**主卡抬升阴影**：主卡左缘两层投影（贴边小阴影 `shadowAlpha` 0.12 / blur 10 / offset 2，大而虚的抬升阴影 `shadowSecondaryAlpha` 0.16 / blur 40 / offset 16），表达「右侧正文在上、左侧列表在下」的层级；收起态不画阴影。验证：`flutter analyze` 新增目录零问题；`test/core/ui/swipe_reveal_shell_test.dart` 12 条、`test/lab/ui_lab_test.dart` 3 条全过；`flutter build web --release --pwa-strategy=none -t lib/dev/ui_lab/main.dart` 构建通过。

- **feat** 左右滑外壳**侧栏宽度响应式（对齐豆包）**（任务 #26 / #27）：`SwipeRevealStyle` 去掉 `sideWidthFactor`，改为按「增长顺序」分配宽度——主卡永远先保底 `mainPeekWidth`（默认 56dp，只露左上角菜单钮一竖条）；窗口变宽时**先长侧栏**直到正常显示宽度 `maxSideWidth`（默认 420），到顶后剩余空间才全部给主卡。窄屏侧栏吃满、宽屏右侧全留，不再左右同时扩展。调参面板新增「侧栏正常宽度」「主卡最小露出」滑杆。验证：`flutter analyze` 新增目录零问题；`test/core/ui/swipe_reveal_shell_test.dart` 12 条（含窄屏 390 宽主卡露 56、400/460 宽侧栏先长、500/900 宽侧栏停在 420）、`test/lab/ui_lab_test.dart` 3 条全过；`flutter build web --release --pwa-strategy=none -t lib/dev/ui_lab/main.dart` 构建通过。

- **refactor** **AI 助手外壳改用 `SwipeRevealShell`**（原型台定稿 → 正式业务）：`lib/screens/ai/ai_container.dart` 删掉本地那份 320 行的手势 / 动画实现，改为消费 `core/ui/global/swipe_shell`，视觉与手感直接取原型台定稿的标准值（豆包式宽度分配、展开态变浅 0.18、双层抬升阴影、拖动圆角固定）。数据模型同源：`AssistantEntry` 新增稳定 `id`、`inSidebarList`（是否进侧栏列表）与 `menu`（顶栏「更多」菜单，纯数据），`kAssistantEntries` 里新增只进正文的「设置」条目——侧栏底栏齿轮与 Agent 的「设置」都改为把正文主卡切到设置页（`AiAssistantSettingsHub(embedded: true)`），不再 push 独立路由，左右滑唤出侧栏对设置页同样生效。`AiAssistantSidebar` 改为按 `activeId` / `inSidebarList` 渲染。兼容处理：`SwipeRevealShellController` 补 `settle`（归位完成 future）与 debug 进度钩子，宿主测试钩子保留。顺带修 `AIChatSettingsPage` 作为正文页被预构建、未加载完设置即销毁时的 `LateInitializationError`。验证：`flutter analyze` 零新增（仅存量 deprecated info）；`test/core/ui/swipe_reveal_shell_test.dart` 14 条、`test/core/ui/ai_assistant_entries_test.dart` 6 条、`test/lab/ui_lab_test.dart` 3 条全过；本地冒烟（`test/screens`，不入库）确认菜单钮开合、设置入口切正文页。

- **fix** 左右滑外壳**拖动掉帧修复：每帧只做合成 + 一次纯色填充**：此前主卡三层（投影 / 卡面 / 变浅遮罩）挤在一个 `DecoratedBox` 里，拖动时每帧都要重画全屏模糊投影（`BoxShadow` blur 40 的 `saveLayer` 光栅化是掉帧头号开销），遮罩还套了一层全屏 `Opacity`（又一次 `saveLayer`）。改为：① 投影 / 卡面内容各自独立 `RepaintBoundary`，光栅各只生成一次，模糊投影不再逐帧重画；② 投影随 `t > 0` 整体显隐（`if (showShadow)`），不做逐帧 Opacity；③ 遮罩由 `Opacity + ColoredBox` 改为直接改 alpha 的实色圆角 `DecoratedBox`（一次全屏圆角 fill，比 `saveLayer` 便宜），且刻意不包 `RepaintBoundary`（内容每帧都变，包边界只会每帧上传一整张全屏纹理）；④ 侧栏 `Opacity` 仍留在 `RepaintBoundary` 外，每帧只动合成参数；⑤ 各层加稳定 `Key`，投影进出时卡面元素身份不变、不被迫重录光栅；⑥ 主卡内容作为 `AnimatedBuilder.child` 只建一次。验证：`flutter analyze` 改动路径零问题；`test/core/ui/swipe_reveal_shell_test.dart` 14 条、`test/core/ui/ai_assistant_entries_test.dart` 6 条全过。

- **refactor** **下线 pi 与「小票 OCR」两个模块**（使用率过低，从 API 到 UI 全删）：删除 `lib/api/pi/`（7 文件）、`lib/core/ai_chat/pi/`（11 文件）、`lib/core/ai_chat/receipt_ocr/`（5 文件）、`lib/screens/ai/ai_recent_sessions.dart` 及小票消息策略 / 数据（`receipt_ocr_message_strategy.dart` / `receipt_ocr_message_data.dart`）。同步清理：`api_providers.dart` 的 4 个 pi Provider、`main.dart` 的 pi Hive 初始化、`message_strategy` 注册与 export、`HiveTypeIds.piChatMessage`（typeId 1 释放并注明旧 box 名）、AI 侧栏「最近」与 pi 条目（`kAssistantEntries` 只剩 Agent / Format / 小助手 / 设置）、`nav_catalog` 副标题、`docs/dev/ui-lab.md` 与设置页文案。`AiAssistantSettingsHub` 因只剩一份通用配置，去掉双 Tab 改为单面板。验证：`flutter analyze lib` 零新增；`test/core/ui/*` 23 条全过；`test/api/pi/` 两个测试文件随模块删除。

## 2026-12-09

### 斗地主联机（doudizhu）

- **feat** **游戏新增「斗地主（联机）」**（任务 #72）：标准三人斗地主，Relay-v3 Lua 服务端权威状态机（`lib/lab/demos/doudizhu_lua/`）。规则：54 张牌（17×3 + 底牌 3）、叫分 1/2/3（3 分立即定地主，三家不叫重新发牌）、地主拿底牌先出、两家连续不要由上一手出牌者重新领出、地主 / 农民先出完者获胜；牌型覆盖单张 / 对子 / 三张 / 三带一 / 三带二 / 顺子 / 连对 / 飞机（带单 / 带对）/ 四带二 / 四带两对 / 炸弹 / 王炸，同型同长比大小、炸弹压非炸弹、王炸最大，合法性（含「这张牌在不在你手里」）全部在 Lua 侧判定。UI：牌桌绒绿渐变 + 角标卡面、扇射手牌点击抬起、对手剩余张数与地主 / 农民徽标、底牌定地主后翻开、叫分记录、上一手出牌展示、本地牌型即时提示（提示 / 不出 / 出牌按钮按 `DdzRules` 预判禁用，服务端仍兜底）；卡牌皮肤「经典白 / 墨夜 / 豆青」三套（`DdzCardStyle` 色板 + SharedPreferences 记忆），对应评审通过的原型 `docs/prototypes/doudizhu-cards.html`。入口：游戏中心「联机 · 派对」三人房（`kDdzLobbySpec` smartMatch，房主满 3 人开局），`RoomSession` 托管、pop 不断连、重进 reattach。验证：`flutter analyze` 涉及文件零问题；Dart 规则镜像单测 4 组全过（牌型识别 / 压牌 / 非法牌型 / 提示）；Lua 脚本用 gopher-lua（与服务端同引擎）跑通全部断言——14 种牌型识别、6 组压牌、完整对局自动打到终局（65 步，农民获胜）、非法轮次 / 死牌 / 非房主开局均被拒、三家不叫重发、中途离开判中断、RESET 回大厅。

### Lab（lab）

- **fix** Lab 主页面**反馈第 3 轮**——顶部去掉「Lab」title 行、搜索条压矮：搜索条不再挂在 AppBar bottom，直接作为 AppBar 的 toolbar（顶部总高 104 → 48），胶囊 44 → 36，「搜索」按钮收为 28 高（shrinkWrap 确定尺寸），清空钮显式 32 点击区避免在矮胶囊里纵向撑爆；被 push 打开（profile「开发者实验室」入口）时 `automaticallyImplyLeading` 的返回箭头仍出现在搜索条左侧，tab 形态无箭头。验证：flutter analyze 零问题；临时 golden 三态目检（tab 无 title 矮搜索条 / 输入态清空钮与按钮不溢出 / push 形态返回箭头）全过，测完已删。

- **feat** **Lab 主页面搜索框 + 右上角按钮清理**（任务 #74）：① 删除 AppBar 右上角的「缓存清理」「关于」两个按钮（连带两个对话框与仅其使用的 import）；② 参考美团首页搜索条布局（只取结构不取配色）新增顶部搜索框：胶囊输入框（搜索图标 + hint「搜索 demo」+ 有内容时的清空钮）+ 右端内嵌主色「搜索」按钮；输入即时按 标题 / 描述 / slug 不区分大小写过滤网格（空串还原全量），键盘搜索键与「搜索」按钮收起键盘；无结果展示「没有匹配」空态；搜索条挂在 AppBar bottom，随收藏面板下拉的折叠动画整体收起；过滤后网格回顶部。③ 顺手修两个既有隐患：dispose 期使用 ref（riverpod 已禁用，整树卸载时必抛 "Cannot use ref after the widget was disposed"），撤销底栏隐匿请求移到 deactivate()；`_anim` late 惰性初始化导致「从未拉动面板就被销毁」时在 dispose 里才首次创建 AnimationController（失活树里 TickerProvider 祖先查找抛断言），改 initState 显式初始化。验证：golden 三态目检（初始 / 过滤命中 / 无结果）+ flutter analyze 零新增 + build_runner 通过，探针测完已删。

- **refactor** **APPGate 整体迁出 fr**（任务 #69）：APPgate（VpnService 抓包 + 分应用联网控制，Kotlin 原生核心 16 文件 + Dart 13 文件 + BouncyCastle 9MB 依赖）迁移至姊妹项目 **fr-bg（大豆子，github.com/joke-lx/fr-bg）**，fr 保持轻量。随迁出同步：① `lab_bootstrap` 摘掉 `registerAppGateDemo()` 与 `AppGateSessionBridge` 启动桥，Lab 列表不再出现 APPGate；② `MainActivity` 摘掉 `AppGateChannel` 注册与 `REQ_PREPARE_VPN` 授权回填分支；③ Manifest 摘掉 `BIND_VPN_SERVICE` / `QUERY_ALL_PACKAGES` / `FOREGROUND_SERVICE_SPECIAL_USE` 三权限与 `AppGateVpnService` 服务声明（`QUERY_ALL_PACKAGES` 是 Play 政策强管控项，摘掉后 fr 少一个上架被拒理由）；④ Gradle 摘掉 BouncyCastle（bcprov/bcpkix）与 JUnit 依赖，debug 构建摘掉专为解密链路服务的 `network_security_config`（信任用户 CA）；⑤ 删除 appgate 三个 Dart 测试与 5 个 Kotlin 单测、`docs/appgate-https-mitm.md` 等两篇文档。验证：`flutter analyze` 零 error；`build_runner` 通过；后续随 1.14.0 发版。fr 侧「会话托管监视」面板不再出现网关条目（桥已随迁走），其余功能不受影响。

### AI 助手（ai）

- **fix** AI 助手外壳**反馈第 12 轮**——修复「设置页进入 AI 后回退无法退出」：设置页钉选格（点按打开）是 `Navigator.push` 把 AI 外壳压成独立路由，第 11 轮的展开态回退走「请求主壳切回首页 tab」，只切了底下的主壳、顶上的外壳路由还在，表现为无法退出。外壳 pop 回调按 `Navigator.canPop()` 分流：导航器还能 pop（下面压着来源页）= **路由壳**，直接 pop 自己落回来源页；主壳根路由 = **标签壳**（快捷导航进入），保持第 11 轮「切回首页 tab / 已是首页才退出应用」。修复入口无关，同样覆盖 `fr://lab/core/home` 深链（同为 push 形态）。收起态回退展开侧边栏的行为两种形态下不变（用户实测确认可用）。
- **fix** AI 助手外壳**反馈第 11 轮**五项：① **AI 入口不再显示快捷导航条**——`NavEntry` 新增静态声明字段 `hidesBottomBar`（AI 入口置 true，`MainScreen` 汇总隐藏条件时叠加），进外壳即整条隐藏、切到其它 tab 自动恢复，不做运行时逐页请求（IndexedStack 常驻多页会互相抢隐藏位）；② **回退栈对齐预期**（主页面 → 右滑 = 侧边栏 → 再回退 = 退出外壳；设置页正常压栈，回退落回主页面）——外壳根节点 `PopScope` 接管系统返回：收起态首次回退**展开侧边栏**（不再直接退出应用），展开态回退收起侧边栏并请求主壳切回首页 tab（一次性 `navSelectionRequestProvider`，`MainScreen` 监听后 `addPostFrameCallback` 切页），只有已停在首页 tab 时才真正 `SystemNavigator.pop()` 退出；关闭外壳时顺手收起侧边栏，避免重进停在展开态；③ **输入条贴底**——键盘弹起保留、常驻预留移除，输入条不再「偏上」；④ **助手气泡与工具行**（豆包参考图同款）——两侧气泡统一 20 全圆角（去缺角尾巴），助手气泡下方新增工具行：复制 / 有用 / 无用 / 分享 靠左 + 重新生成靠右（生成中禁用），芯片 36×30 圆角 10 中性浅底细描边、选中态强调只由描边与图标色承载；「有用/无用」可切换（同值再点取消）并随会话持久化，`regenerate` 删旧回复后复用上一条用户原文重新请求（生成中防重入）；「朗读」暂未做（不为此引入 TTS 依赖）；⑤ **修复消息 id 同毫秒串号**（工具行测试暴露的真实 bug）——消息 id 此前是纯毫秒时间戳，用户消息与 loading 气泡背靠背创建几乎必然同毫秒同 id，反馈 / 重新生成按 id 会命中错误消息，改为「毫秒时间戳 + 进程内自增序号」；系统消息面板底部补系统手势条 inset（外壳不再占导航条位后最后一条消息贴边）。
- **fix** AI 助手外壳**反馈第 10 轮**——主页面卡片圆角再加大一档：展开时的左侧圆角 `32` → `44`（约 1.4 倍，接近豆包卡片堆叠的圆润感），到位进度由 50% 提前到 40%（`t·2.5`），拖动刚开始就能看出明显的卡片圆角。投影参数、拖动 1:1 跟手、侧栏「向四周增大」入场、拖动期冻结等前几轮成果均不变（只改一个常量与其斜率）。验证：`flutter analyze lib/screens/containers` 零问题；数值改动为纯常量，渲染路径与第 9 轮一致（几何链：`BorderRadius.horizontal(left: Radius.circular(44·min(1, 2.5t)))` → Container decoration + ClipRRect 同源）。
- **fix** AI 助手外壳**反馈第 9 轮**三项：① **主页面卡片圆角加大**——左侧圆角由 `24·t` 改为 `32·min(1, 2t)`，拖到 50% 进度即达全量，滑动途中卡片感就足够明显（此前拖动中途只有十几 px）；② **侧栏入场方向更正**——上一轮的「自底部上移 36px」方向不对且距离过大，改为**向四周增大**：以中心为锚点、四边等距向内收缩 `(1-t)²·12px`，展开时向四周撑开到位（渐显 0.2→1 与二次缓动保留；动效仍套在第 7 轮的 RepaintBoundary 光栅缓存外，只动合成参数不重录内容，四边缝隙由同色底衬垫住）；③ **拖动期间冻结主页面**——横拖开始时先把主页面子树里每个 Scrollable 的惯性滚动就地停住（`stopScrollBallistics`：`jumpTo(当前像素)` = `goIdle()`，不产生位移），并用 `AbsorbPointer` 锁住主页面内部手势与新触点的纵向滚动；主页面横向仍 1:1 跟手，松手即解冻（程序化开合动画不冻结）。附带修掉一个既有隐患：手指落在页面里没有任何竞争识别器的区域时，竞技场只有外壳一个成员会在**按下瞬间**直接判它赢，两道闸门被整个跳过——竖滑 / 纵向占优斜滑 / 反方向滑都会拖动主页面（冻结也会在「只是碰了一下」时误触发）；识别器加 `onlyAcceptDragOnThreshold = true`，无论怎么赢下竞技场都必须先过闸门。验证：flutter analyze `lib/screens/containers` 与全仓零新增问题；临时部件测试 6 条全过——圆角四档进度（0/16/32/32/32）、侧栏四边等距 `(1-t)²·12`、拖动中 `AbsorbPointer` 生效且松手解冻、真实列表的真实惯性滚动被停住且不产生位移、手势回归（1:1 跟手 / 过半展开 / 左滑收起 / 收起态左滑不认 / 竖滑与纵向占优斜滑不认 / 菜单钮可点）、四档 golden 帧目检，测完已删。

## 2026-12-08

### AI 助手（ai）

- **fix** AI 助手外壳**反馈第 8 轮**——侧栏入场动效 + 品牌字标标题：① 侧栏展开改为「渐显 + 自底部上移」——透明度 0.2→1、上移 (1-t)²·36px 二次缓动（前快后缓的落定感），套在第 7 轮的 RepaintBoundary 光栅缓存**外**，只动合成参数不重录内容，「拖动全程侧栏零重绘」的卡顿成果不受影响；露出期位移缝隙由同色底衬垫住；② 侧栏标题「助手」改为「fr·ai」品牌字标——与设置页页头同源的 FrWordmark（Nunito ExtraBold 小写 fr + 豆色句点）+ 豆色「ai」收尾的双色字标，豆色随七套主题换色；语义仍标「助手」（excludeSemantics），屏幕阅读器与自动化认知不变；侧栏转 ConsumerStatefulWidget 观察 themeNotifierProvider，主题切换豆色跟随。验证：flutter analyze `lib/screens/containers` 零问题；临时 golden 部件测试 2 条全过——四档进度上移量逐档命中 (1-t)²·36（+20.25/+9/+2.25/0px）、水平方向恒定，帧目检渐显与字标正确（真实 Nunito 资产字体入帧）；手势回归（1:1 跟手、过半展开、左滑收起）全过，测完已删。

- **fix** AI 助手外壳**反馈第 7 轮**——抽屉改「卡片堆叠」视觉 + 拖动卡顿优化：① **视觉层次更正**——侧边栏固定铺在下层、不再参与拖动（此前它自己也从左滑入，拖动前半段先看见的是它的右侧）；上层主页面整卡右滑，先露出下层侧边栏的**左缘**，观感即「两张卡片堆叠」（主页面在最上层、侧边栏压在下面，豆包参考图同款）；② **卡顿优化**——侧边栏的逐帧 Transform 重建整体移除（拖动全程像素不变、零重绘），外层加 `RepaintBoundary` 缓存光栅；主页面的两层投影参数固定（不再 alpha/blur/offset 逐帧重算，blur 重算是卡顿主因），`ClipRRect` 内加 `RepaintBoundary` 让页面内容光栅缓存——每帧只剩圆角裁剪层与阴影重录，不再重录整页内容；拖动段仍裸 value 1:1 跟手、曲线只在松手补间。验证：flutter analyze `lib/screens/containers` 零问题；临时 golden 部件测试 2 条全过——① 四档进度（25%/50%/75%/全开）golden 帧目检（下层侧边栏渲染矩形全程恒定、先露左缘、主卡圆角与投影逐帧正确、堆叠形态与豆包参考图一致）+ ② 真实手势分步拖动 1:1 跟手、过半展开、左滑收起回归；web 端 `main.dart` 的 `kIsWeb` 入口收敛（全部路由到 GameCenterPage）使浏览器自动化到不了 AI 外壳，故走部件测试路线，测完已删。

- **fix** AI 助手**反馈第 6 轮**——底部对话输入条样式修正 + 抽离为聊天域全局组件：① 新增 `ChatComposer`（`lib/core/ui/ai_chat/chat/chat_composer.dart`，聊天域通用输入条）——一体式胶囊（中性 onSurface 派生浅底 + 细描边，FR 规则「强调只由描边承载，禁止 accent 派生浅底」；此前 Agent 输入框是 accent 派生的 lerp 浅底 + 独立 secondary 大圆钮，部分主题下发灰）；36dp 主色圆钮（空闲 = 上箭头、生成中 = 停止键/转圈，一次点击语义随状态切换）；② **复用**：`PiComposer`（pi 十八轮复评打磨的输入条）整体收敛为 `ChatComposer` 的 pi 侧参数壳——回车发送 + Shift+Enter 换行 + IME 组合守卫、140px 内滚、附件长按拍照、autofocus 等行为与视觉完全继承，`pi_chat_page` 调用点不动；Agent 换用 `ChatComposer`（附 hint「描述你的事件...」、无附件钮），Agent 输入区不再自带底色带/投影；③ 行为统一：Agent 的软键盘回车从「发送」改为「换行」（发送走右侧圆钮，ChatGPT/Claude 语义，中文输入法组合期回车不再误发）。验证：flutter analyze 相关目录零问题；临时 golden 亮/暗双主题截图目检（胶囊描边 + 主色圆钮）后已删；pi round16/17 回归 13 测试全过（其中两条输入条不变式测试随实现迁移指向 `chat_composer.dart`）。
- **fix** AI 助手外壳**反馈第 5 轮**——主页面右滑拉出侧边栏恢复为与「展开态左滑推回」对称的整页手势：上一轮只放行左 20% 起手区，页面中部/右侧起手完全不响应（用户反馈「主页面无法右滑和侧边栏左滑一样的效果」）。取消起手区限制，改为**任意位置右滑**拉出；去抖成果靠识别器两道闸门保住——方向闸门（收起态只认右滑、展开态只认左滑，pi 列表 Dismissible 左滑删除等反方向手势不接管）+ 横向占优闸门（累计横向位移必须压过纵向，斜滑/竖滑交给列表自己的滚动识别器，避免「只想滚列表页面却横移」）；页面内真正的横向滚动内容（Format 胶囊条）与外壳同时越阈时内层识别器先入竞技场先 resolve，稳赢不接管。拖动段仍渲染裸动画值、进度用「按下 x → 当前全局 x」总位移（1:1 跟手）。验证：临时手势测试 5 条全过（页面左/中/右三处起手右滑进度均 = 总位移/侧边栏宽、右起手拖过半展开 + 展开态左滑推回、收起态左滑不认、竖滑与纵向占优斜滑不认、菜单钮点击仍可用），测完已删。
- **fix** AI 助手外壳**反馈第 4 轮**——修复「拖动不跟手、必须点击才能出现侧边栏」：① **根因**：拖动进度用 `DragUpdateDetails.primaryDelta` 计算，而它是**本次增量**不是总位移——真实设备一次拖动会拆成几十个小增量，逐次加到起手进度上等于只走了最后一步，页面几乎不动，松手必然弹回（测试环境单次大位移所以此前没暴露）。改为用「按下位置 x → 当前全局 x」的总位移驱动（`onDown` 记基准点），进度严格 1:1 跟手指；② **起手区从左缘 24dp 窄条改为左 20%（下限 64dp）**——最左约 24dp 正好是 Android 手势导航的系统返回手势区，从那里起手会被系统抢走，且贴边起手本身就难触发；原窄条还是叠在内容之上的独立命中层，会**挡住其下内容的点击**（含顶栏菜单钮左半边）。手势改挂到外壳根节点（父级 translucent，子内容照常命中、点击不被挡）；③ 手势识别器加**双闸门**保住第 3 轮去抖成果：起点闸门（起手区之外的按下点根本不进手势竞技场，零竞争）+ 方向闸门（收起态只认右滑、展开态只认左滑，反方向与竖向滚动一律不认，交给页面内容自己的识别器）；展开态「点主页面收起」仍在主页面包装层。
- **fix** AI 助手外壳**反馈第 3 轮**——修复侧滑手势拖动抖动：① 拖动段渲染改用裸动画值（1:1 跟手指），不再套 `easeOutCubic` 曲线——此前进度线性走、显示按曲线走，起步段页面比手指「抢跑」（拖 10% 宽度页面已移 27%），观感即抖动；曲线只保留在松手归位的补间里；② 展开手势收进**左缘 24dp 窄条**（收起态专用）——此前整页横拖会和页面内横滑内容（pi 列表 Dismissible、Format 胶囊条、竖列表斜滑）在手势竞技场互抢，抢到一半易主时页面横向跳一下再弹回；展开态的「点主页面 / 左滑推回」手势挂在主页面包装层（收起态不注册任何回调，零竞争）。菜单钮展开/收起入口不变。
- **feat** AI 助手外壳**反馈第 2 轮**四项打磨：① **手势方向更正**（此前按错误描述做反了）——主页面**右滑**拉出侧边栏、展开时**左滑**推回，拖动全程跟手（进度实时随手指），松手按甩动速度（>500dp/s）或位置过半归位；② **主页面就地切换**——「主页面」更正为侧边栏选中的助手对应的页面：点侧边栏功能项不再整页 push，主页面内嵌切换（`IndexedStack` 保各页状态，切走再切回不丢输入与列表），顶栏标题与「更多」菜单跟随当前助手（Agent=设置/清空、Format=重置面板、小票=设置、小助手=清空全部），pi 内嵌态顶部行承载「继续上次对话/刷新/新对话」；③ **设置聚合页**（新 `AiAssistantSettingsHub`）——侧边栏设置入口改为灰底画布 + Tab（通用 AI / pi）的多应用设置页，两个 Tab 复用既有设置页新增的 embedded 形态（只交出滚动主体，页内保存/测试按钮保留，归属一句提示区分用途）；④ **丝滑度**：拖动跟手替代阈值突跳、小助手页脚图标就地切换并顺带清未读、pi 空态引导文案区分内嵌（右上角）/独立页（右下角）、侧边栏「最近」区块高度紧张时自动省标题行防溢出。Format / 小票 / pi 入口 / 两个设置页均新增 embedded 参数（独立 push 场景行为不变）。
- **feat** AI 助手首页**外壳重构**（交互原型对齐）：原来只有一列 5 个功能入口的平铺列表，现在是「左侧内嵌侧边栏 + 右侧主页面」结构——侧边栏含「助手」标题与就地搜索（过滤最近会话）、5 个功能的紧凑列表（选中高亮、小助手未读徽章保留）、「最近」真实 pi 会话（远端 + 本地合并，点行直达会话，「···」可刷新 / 进全部会话）、「回到主对话」浮钮、底部系统消息（未读数）与设置入口；主页面顶栏（菜单钮 / 居中标题 / 「更多」菜单）+ 默认内嵌 Agent 对话（复用 `AgentChatPage` 新增的 embedded 形态，不双头部）。交互：左滑或点菜单展开侧边栏，主页面整页右移、左侧圆角 + 投影压在侧边栏上；点主页面 / 右滑 / 菜单钮收起；功能项点选后整页 push（子页保留自己的 AppBar）。原型里无真实落点的元素（用户「。。/免费体验」、顶栏电话图标、底部对勾）未做；pi 会话数据口径抽到 `pi_session_source.dart`，与 pi 会话列表页同源。

## 2026-12-07

### Lab（lab）

- **feat** APPGate 新增独立**「明文」Tab**（反馈第 4 轮「希望明文板块在单独的一个 tab 中、当前没有看见有任何明文」）：明文记录不再混在「抓包」实时流里被原始包淹没——本页只收已解密记录，请求/状态行 + 应用 + 正文预览（前 3 行）直接铺在行上，不点详情也能读；首次进入从原生缓存补拉历史明文（修复「先逛抓包页再进本页就没有历史」的订阅时序成因）；空态直接给出三步排查指引（解密开关 → 目标域名/应用 → 应用信任 Root CA，未信任/证书固定会回退透传并在抓包页留 TLS 说明），过滤无匹配与无记录两种空态文案区分。点行进与抓包同源的完整明文详情。配套根治评审探针复现的丢行 bug：记录 id 由 `AppGateBus.emit` 统一重编为 `tsMillis×1000+seq`（此前取系统毫秒，并发突发同毫秒碰撞会让明文 tab 的按 id 去重静默丢行；Kotlin `AppGateBusTest` + Dart 回归测试两侧锁定）。
- **feat** APPGate 解密记录新增**明文查看入口**，明文与 Hex 明显区分（反馈第 3 轮「明文数据包没有入口查看、需要和 hex 明显区分」）：解密成功的请求 / 响应详情页新增「明文」视图——请求 / 状态行、头部键值对、正文分区展示，JSON 正文自动格式化，疑似二进制内容给出提示，超限内容标注截断（正文捕获 64 KiB / 明文导出 32K 字符）。明文与 Hex 两态互斥、无切换控件：明文记录不保存原始密文，详情页明确标注（后续如需同包明密对照需在代理层留存密文）。抓包列表行三重编码区分：明文记录绿色系芯片 + 行尾「明文」徽章 + 行底色微着色（绿色按主题亮度取 shade 保证小字可读），原始记录维持协议本色；明文正文不再塞进列表摘要（此前截 4096 字符挤在一行，headers 直接丢失），过滤框同步支持搜明文正文。抓包行渲染抽公共 `AppGateCaptureTile`（抓包 Tab 与应用抓包页单一来源）。明文块组装 / 解析两侧（Kotlin `toPlainText` + Dart `AppGatePlaintext.parse`）单测覆盖，并用字面量 fixture 锁死跨端格式与截断标记字符串。
- **feat** APPGate HTTPS 解密新增**目标应用**选择（反馈第 2 轮）：域名不可知的应用不再需要填白名单——在「解密目标应用」页勾选 App（含系统应用可切换、支持搜索），命中即解密该应用的全部 HTTPS 连接；与域名白名单任一命中即解密，对新连接即时生效（代理懒启动，无需重启网关）。配套：TLS 握手被拒时（客户端固定证书/未信任 CA、不回 alert 直接断连、上游服务器证书不可信三种形态）记录「应用 + 主机」失败键并**自动回退透传**（应用不断网），失败主机在安装 CA / 调整配置后自动重试；关闭解密开关后明文 HTTP 不再继续解析；无 SNI 的直连 IP 在应用命中时也按 IP 证书终结。
- **fix** APPGate **CA 导出重做**（反馈第 2 轮「导出无作用、没有导出路径」）：旧实现只写应用私有目录且依赖系统 x509 查看入口（多数 ROM 无注册，静默失败）。现在「导出」把 PEM 落到用户可见的 `Download/APPGate/appgate_root_ca.pem`（API 29+ 走 MediaStore，路径回显可复制；旧版本退回公共下载 / 应用外部目录，路径回显与真实落盘一致）；新增「安装」按钮直接唤起系统证书安装页（证书已预填，安装后自动复位解密失败缓存，修复「先开解密抓不到 → 装 CA → 仍抓不到」的时序断裂）与「分享」按钮走系统分享面板。
- **feat** APPGate 新增 **HTTPS 明文抓包**（默认关闭）：对白名单域名的 TLS 连接做进程内终结，把解密后的请求行、头部与正文片段展示到「抓包」页签；未命中的域名、非 TLS 流量仍走原始隧道透传。新增进程内 Root CA（私钥仅存应用私有目录）、按 SNI 动态签发叶子证书、TLS ClientHello 窥探、HTTP/1.x 流式转发（Content-Length / chunked / HEAD / 204 / 304）。「网关」页签提供开关、域名白名单与 CA 导出（`docs/appgate-https-mitm.md`）。
- **chore** 新增 APPGate 协议与解密配置单测（`AppGateTlsPeekTest` / `AppGateHttpStreamTest` / `AppGateMitmConfigTest` / `AppGateMitmFailureCacheTest`），并显式声明 BouncyCastle、JUnit 依赖。

### 界面 / 设置（ui / settings）

- **feat** 设置页新增彩蛋入口：连点页头 fr 品牌图标（豆荚 + 字标）5 次唤起**彩蛋弹窗**。弹窗为 FR 品牌风格居中 modal——豆荚 lockup + 三颗豆分隔 + 「人物小谱」菜单行，点行直达角色彩蛋页；原先 Profile 页底部小字弹出的通用 AlertDialog 一并收编为同一个居中弹窗，两处入口视觉与行为一致。
- **refactor** 彩蛋弹窗抽成**全局 Q 弹居中 modal 组件**（`core/ui/global/modal/main.dart`：`SpringModalPanel` / `SpringModalItem` / `showSpringModal`）：弹窗从屏幕中心 `easeOutBack` 放大弹出，品牌头 / 标题 / 豆点分隔 / 菜单行按 55ms 错峰入场，菜单行按下缩小、松手回弹，豆点分隔依次 Q 弹跳出；右上角带关闭按钮，点击遮罩也可关闭。

## 2026-11-20

### 日历（calendar）

- **refactor** 列表视图面板关系**重做**（第 2 轮验收反馈「完全没有实现」）：上一版收起态太矮、与旧版观感无异。现在**默认展开**——进来任务面板就是主内容（屏高 72%），日历缩为后景（缩放 0.93 + 上移 + 压暗，随拖拽进度连续联动）；下拉把手收起后日历回正景、加号按钮回来。高度进度改由页面持有的 `ValueNotifier` 驱动（面板写值、页面消费），前后景联动与 FAB 显隐同源。

- **refactor** 日历列表视图改为**覆盖式面板关系**：任务面板不再与日历上下并列，改成浮在日历之上的下拉面板（圆角顶 + 把手 + 阴影，参考 Lab 容器的下拉面板层级）——拖把手在收起/展开两态间吸附（速度或过半定档），点把手同样切换；面板展开时日历整体下沉 56px 让位、加号按钮收起不压内容；面板头部自带「日期 · 星期 + 任务数」，语义闭合。其余视图（月/周/三日/日/年）布局不变。

### 界面 / 设置（ui / settings）

- **refactor** **Time 核心容器退役**：底栏 / 钉选里的「Time」入口（core-time）下线，时间类模块全部以独立 Lab demo 平铺——时钟 / 日历 / 节拍器回归 Lab 列表，番茄钟与课程表从容器内部页提为独立 demo（`fr://lab/demo/focus`、`fr://lab/demo/timetable`）；`fr://lab/core/focus`、`fr://lab/core/timetable` 深链保持直达业务页。出厂底栏改为「个人 · 实验室」。
- **feat** 底栏容量最大 6 个（含 ⋯）：设置页容量选择器扩到 3–6（档位与校验同源）；胶囊外壳宽度改为区间自适应——3/4 槽保持现状宽（屏宽 −56），5/6 槽按需扩到稍大宽（屏宽 −32），窄屏 6 槽单槽仍 ≥ ~55 不挤爆。
- **refactor** 设置页钉选格子去掉右上角 `⋯` 槽位角标：进溢出槽的格子不再画三点标记（槽位归属不画在格子上），「首页」角标保留。
- **refactor** 设置页标准统一：远程输入设置页的「无边框色块」配方（灰底画布 + 卡面 surface 白卡 + 分区标题，无投影无描边）抽离为全局设置页骨架 `SettingsPageScaffold` 家族（壳 + 分区标题 + 白卡 + 卡内分隔四件）；**9 个 demo 设置页全部迁移**——远程输入（样板自身）、mn-ws、AI 图库、block 编辑器 AI 配置、AI 聊天、pi 聊天、LAN 网络（含内部列表重排）、课表设置、课表高级设置（后两页由 zen 骨架切到标准骨架，卡内沿用 zen 控件）。棋盘皮肤选择器与音游调速台是预览调参形态、不是设置列表页，本轮不改；App 自身设置不在此列。
- **refactor** 页头导航收敛为「title 版 + 无 title 版」两种全局形态：远程操作页的「小按钮返回 + 顶部操作」共享头部抽离为 `AppNavBar.compact`（无 title 版规范样板——32 高小玻璃返回钮 + 内容插槽 + 顶部小玻璃操作钮，SafeArea 自带、可浮层可入列）；课程表头部去掉「时间周期」标题行，改用无 title 紧凑导航——三个头部操作（空间 / 背景图 / 设置）换成同规格小玻璃钮，课表整体上移让出更多可见区域，背景图延伸到头部之后。

## 2026-11-15

### 网络桥（mnws）

- **feat** 侧边栏逻辑对齐 nx-kv 面板（第 5 轮反馈「参考当前的 nx-kv 的侧边栏」）：**组是入口、项目平铺**——项目组不再装着项目，点组进组视图（本组成员与各自待领）；项目一行一个、按名字排（不再按待领数抖动），一个仓库挂两个组也只出现一次；单队列项目点行直接进队列，多队列项目展开选。没登记仓库的纯本机目录队列也保留成行（抽屉是手机唯一入口，不能丢）。
- **feat** nx-kv 侧边栏改成**目录树**（组 → 项目 → 主题）：原来是横向滚动的主题 chips，表达不了「这条队列属于哪个仓库、那个仓库属于哪个组」。单队列项目（队列名 == 仓库名）压成一层，直接可点；一个仓库有多条队列时才展开第三层。组数据来自 nx-kv 的 `/api/boards`（契约未声明，属侧边栏专用的那一次原始读，读不到就全落到「未分组」，任务照常可用）。
- **feat** 任务附件**经网络到手机**：图片从 PC 上的 nx-kv 取字节后内联画出（点开可全屏缩放），其它文件落盘后交给系统打开 —— 之前只显示 `本机：D:\…` 那行只有 PC 看得懂的路径。取不回来只影响附件那一条，不连累正文。
- **refactor** 去掉「领一条」与「领取」按钮：手机是验收端，活由 PC 上的 agent 领走，这里只标完成、提反馈。
- **feat** 端点层新增**字节级请求**（`MnWsEndpoint.requestBytes`）：`body` 那条路会把响应按 UTF-8 解码，PNG/JPEG 走一遍就画不出来了；附件另给 60s 传输超时（沿用 15s 会让大图必失败）。

## 2026-11-13

### 网络桥（mnws）

- **feat** **nx-nx 全套 API 原生化**：nx-nx 的 21 条 HTTP 路由在 fr 里**全部实现一遍**（system / template / skill / script 四个模块），界面也重做了一遍，与 nx-nx 自己的面板**一一对应**（新建项目 / 模板 / 脚本）。
  - **接口层** `lib/api/mnws/nxnx/`：路径参数替换进路径、其余进 query 或 body，选项值**扁平传**（`name` 与 `dir` 平级），`{ok, data}` 信封统一剥掉 —— 与 nx-nx 自己的 typed-client 同一套语义。
  - **界面层** `lib/lab/demos/mnws/nxnx/`：模块 Tab → 块 → 块内分组（必填 / 可选）。**无色块 + 边框强调** —— 块与块之间靠描边分开、状态靠描边强弱区分，底色一律透明；层次是**线**画出来的，不是色块堆出来的。宽屏三栏并排，窄屏纵向堆叠。
  - **表单完全由 schema 驱动**：面板不认识任何具体的选项名，必填与否、能不能点「生成项目」、输出目录叫什么，全由模板的 option schema 推出（服务端 `resolveVars` 的镜像）。
  - **CLI 等价提示**由 bootstrap 下发的命令表派生，不手写字符串 —— 命令一改提示不会悄悄过期。
  - 已用**真实 nx-nx 经桥**把 21 条接口逐条跑通（列模板 / 详情 / 预览 / 建目录检查 / 脚本列表 / 读源码 / 运行 / skill / 路由表 / 自检 / 存储路径）。
- **feat** mn-ws 支持**多台 PC 同时接入**，目录**按 PC 分组**：mn-ws 的东西收成一个完整的域 `lib/api/mnws/`（生命周期 + 元数据）与 `lib/lab/demos/mnws/`（应用的 UI），每个应用一个子目录。
  - **目录按 PC 分组** —— 首页先看「我有哪几台电脑」，再看「每台上跑着什么」。多台机器同时开着桥时，一长串看不出归属的应用是没用的。
  - **应用识别表**（标识 → 页面）：认得的应用给专属整页，**不认得的走通用请求台照样能调** —— 桥是通用的，fr 认不认识这个应用，不影响能不能调它。
  - 第一个应用选 **nx-nx**（最简单：一个列表接口就能把整条链跑通）。演示的是「**只代理 API、界面原生**」—— 为了原生 UI 的性能，不在手机上再开个 WebView 渲染它自己的前端。
  - **删掉原来的单路径**（nx-kv 仓库页那一条路）：每个应用各走各的页面，而不是一个通用页里塞所有服务。
  - **设置页收拢**模块配置（连接信息 / 凭据状态 / 白名单在哪配 / 换令牌 / 清除令牌）—— 这个模块后面还会长很多东西。
- **feat** mn-ws 的令牌链路改成与 **mn-rt 同款**：统一登录的登录态 → 铸授权码 → 交给 **mn-ws 自己的令牌端点**（`POST /auth/oidc/callback`）→ 换回 mn-ws 的业务令牌。
  - 之前是「App 自己拿授权码去认证中心换 access_token，再拿它去换设备令牌」—— 多了一跳，更要紧的是**认证中心那张票流经了手机**。它指向的是整个平台的身份，截获即等于账号接管。现在换码在 mn-ws 服务端做，那张票**一次都不出服务端**。
  - 业务令牌因此天然归属业务方：mn-ws server 半拿 **client 半的身份**（`mn-ws-client`）去认证中心换码 —— 业务令牌是业务方自己签的，不是平台代发的。
  - 手机端**不登记成一台设备**（不带 `clientId`），拿的是一枚「用户令牌」：它代表身份，不代表某台机器 —— 与 mn-rt 的手机端一致，也避免了「换账号后设备属主对不上」。
- **feat** 统一登录面板新增一行「**HTTP 桥令牌（mn-ws）**」，与「远程输入令牌（mn-rt）」同款：懒式获取，未获得是正常态；退出登录时与 mn-rt 的令牌一并清掉（换账号后留着一枚旧账号的令牌，列表会串到别人）。
- **fix** 应用标识头 `X-Nx-App` → `X-Mn-Ws-App`（mn-ws 发行包去 nx 化后改名）。

### 认证（auth）

- **feat** 统一登录面板把三份凭据各占一行：登录态 / 业务后端令牌 / mn-rt 令牌 / mn-ws 令牌 —— 谁缺失、谁失效一眼可见。

## 2026-11-12

### 网络桥（mnws）

- **feat** 新增 **mn-ws** 实验室 demo（`lib/lab/demos/mn_ws_demo.dart`）：把本机的 HTTP 服务经公网桥暴露给手机，**统一登录一次**后即可在手机上直接调用。
  - **登录链路全程无感**：复用统一登录平台的登录态 → 为 `mn-ws-client` 铸一枚授权码（PKCE 由本 App 生成并保管）→ 换出 mn-ws 自己的设备令牌。没有一步需要用户复制粘贴，也不用单独再登一次。
  - **两套凭据分层**：认证中心的 `access_token` 只在内存里短暂存在，换到设备令牌即丢弃、**一个字节都不落盘**；落盘的只有 mn-ws 自签的设备令牌（可被服务端按 jti 单独吊销）。设备标识固定为 `fr-mn-ws` —— 标识一变就等于每次换属主。
  - **三个页签**：
    - **连接** —— 统一登录态、设备令牌、server 半支持哪些应用（应用名 / 端口 / 标题）
    - **仓库** —— 经桥管理 nx-kv 的仓库登记（登记 / 移除 / 看板标签）
    - **请求** —— 自带请求台：填方法、路径、请求头与请求体即可发出，并查看响应
  - **白名单说了算**：能连哪些应用由 server 半的白名单决定，端口探测只显示状态、**绝不自动开桥**。
  - 新增 `lib/core/mnws/` 模块（端点 / 凭据存储 / 编排 / 页面）与 10 条单测；已用真实云端链路验收：登录 → 铸码 → 换设备令牌 → 拉应用目录 → 经桥取 nx-kv 仓库清单。

## 2026-11-11

### 远程输入（remotetype）

- **fix** 蓝牙鼠标连不上（**Android 平台级封锁，不是手机或鼠标的问题**）：Android 把 HID 服务（0x1812）下的 **2A4A / 2A4B / 2A4C / 2A4D** 列进 AOSP `GattService.HID_UUIDS`，对这几个 UUID 做 **read / write / readDescriptor / writeDescriptor / registerForNotification** 一律要求 `signature|privileged` 的 `BLUETOOTH_PRIVILEGED` —— 普通 App 拿不到，`adb shell pm grant` 也授不了。同一次连接里非 HID 特征（如电池服务 0x180F）读写订阅都正常，封锁范围精确指向这四个 UUID。
  - **正解：走 HID boot 协议**。`0x2A4E`（Protocol Mode）与 `0x2A33`（Boot Mouse Input Report）**不在受限清单里** —— 所以「写 2A4E=0 让鼠标切到 boot 协议 → 订阅 0x2A33」全程合规，且是**通知全速率**（轮询会丢中间帧）。
  - Boot 报告布局由规范写死为 4 字节 `[buttons, x(int8), y(int8), wheel(int8)]`，**不需要 Report Map**（本来也读不了）。
  - 降级链：boot 通知 → boot read 轮询 → 0x2A4D 通知 → 0x2A4D read 轮询 → 厂商私有特征探测（fff0 一类：厂商若把运动数据挂在非 HID 服务上，那条路也不受封锁）。
  - 修正输入报告特征的选择：0x1812 下 0x2A4D 会出现多次（输入 / 输出 / 特征报告），此前按「第一个带 notify 的」挑，可能挑到输出报告；现读 **Report Reference 描述符（0x2908）** 按 reportType=Input 精确挑，并与 Report Map 的 reportId 交叉校验。
  - 诊断区新增**连接日志**与**厂商私有特征探测**。

## 2026-11-10

### 远程输入（remotetype）

- **feat** 新增 **蓝牙鼠标**独立页：手机作为 BLE 主机连住一只物理鼠标，把它的位移 / 按键 / 滚轮转发成 PC 指针事件 —— 左手在手机上打字、右手用真鼠标操作远端电脑。
  - 走既有 RT1 `mouse` 通道（载荷形状与触摸板完全一致），**mn-rt 与 RT1 协议零改动**，PC 侧沿用现成的 `MousePump` 合批与 enigo 相对移动注入。
  - **双分支兼容**：BLE 鼠标的服务布局有两条 —— SIG 标准 HOGP（`0x1812`，带 Report Map，字段位置由 HID 描述符推导）与国产同源的 **ISSC / TSB 私有分支**（`49535343-FE7D-4AE5-8FA9-9FAFD205E455`，没有 Report Map，由报文样本反推布局）。连上后自动判定走哪条，页内「连接诊断」给出 GATT 全表、原始报文 hex 与各候选布局得分。
  - **临时用完即断**：页面关掉 / App 退出即断开 BLE —— 蓝牙主机位立刻还给电脑（BLE 鼠标同一时刻只服务一个主机，页面关了还占着，电脑上那只鼠标就用不了了）。因此不做应用级常驻、不做后台常驻。
  - 灵敏度是**线性系数**（真鼠标按原始计数走，不套触摸板那套加速度曲线，否则双曲线叠加手感会飘）；滚轮单位归一到 notch（部分设备发 WHEEL_DELTA 的 120）。
  - 设置页只留一行入口，操作全在独立页内。

## 2026-11-08

### 远程输入（remotetype）

- **feat!** 游戏手柄编排重构：「手柄」不再是画布上的近全幅模块盒，13 颗手柄键（ABXY / 肩键扳机 / 系统键 / 摇杆键）直接以画布为参考系逐键编排。
  - 修复编排死锁：旧「手柄」模块近全幅（0.98×0.92），编辑态的模块整搬手势把下层的轮盘 / 左右摇杆模块整个罩死——它们的编辑框看得见却点不到、拖不动。键级直编排后键只占小块，与所有模块的编辑互不遮挡。
  - 组显隐（编辑工具面板新增「手柄键区」区块，与快捷键按钮区同构）：区块总开关（布局带不带手柄）→ 四个组行（XYAB / 肩键扳机 / 系统键 / 摇杆键，整组一同显隐）→ 组内逐键行。组开关只管显示，不重排位置。
  - 逐键精编保持：画布上每键仍可点选、拖动移位、右下拉手缩放；编辑态被关掉的键显示幽灵轮廓，点击即开。
  - 出厂几何随画布尺寸自适应（菱形间距不随宽高比变形）；键被拖动 / 缩放后才按画布比例落盘。
  - 数据迁移：旧布局的 `vpad:<key>` 键位条目与 `modules['vpad']` 模块锚点在读取时自动翻译为键级编排（旧显隐、摆位保留；模块盒条目剔除）；内置「方向键 / 轮盘」布局按出厂修订 rev 9 覆盖为新形态（自定义布局不受覆盖，走读侧迁移）。
  - 锁横屏判定改为键级口径：布局带手柄区块且有任一键可见即锁；13 键全关的手柄布局可在竖屏使用。

### 通知卡下拉（lab）

- **feat** 新增 **通知卡下拉** Lab demo（`notification-pull`）：复刻网易云音乐通知卡的**连续下拉展开**动效——折叠三行 → 下拉对齐头部 → 行距拉开 → 三条同时展开正文、紧凑摘要淡去 → 继续下拉露出第四/五条。几何与进度对齐 `docs/prototypes/notification-pull-expand.html` 原型；支持下拉展开 / 上推收起、滚轮与 ↑↓ 方向键切档，页面底部另有「折叠 / 三条 / 四条 / 五条」直达档位。附带 Lab 专属 SVG 图标。
- **fix** 修掉通知卡时间文字被裁掉末字（`13:41` 显示成 `13:4`、`昨天` 显示成 `昨`）的问题。两处根因：① 时间列宽用**首帧预测量**定死，而 CJK 字体是异步加载的——首帧量到「昨天」只有 10.2px（回退字体窄字形），字体到位后真实宽度 23px，超出列宽即被 `maxLines:1` 裁字；现改为**由文字自身撑开列宽**，不再预测量。② 文本样式未显式钉死 `letterSpacing`，实测（0）与渲染（继承 M3 bodyMedium 的 0.25）不一致导致换行裁字；现与 HTML 原型一致，除应用名行外一律显式为 0。配套 7 例回归测试（时间不裁字 / 高度档位公式 / 通知数据）。
- **fix** 修掉通知卡**连续拖动时「从最开始重新触发」**：拖动的基准高度原先写死成 `_h1`（布局切换那一刻的高度），于是卡片已经展开到 255px 时再拖，高度会突然从 129 重新起算 —— 肉眼看到卡片先缩回去一下。改为把基准**锚在布局切换那一刻的高度**上（新增 `_switchBase`），后续拖动是纯增量。实测：第二次拖动 255 → 261 → 271 → … → 367，连续递增不回退；从「三条」继续往下拖，行数逐条增加到五条（3 → 4 → 5），只扩展下边界。新增 2 例连续拖动回归测试。
- **feat** 通知卡的**拖动起始 = 一次布局切换**：触发拖动的那一帧，整个布局直接切到展开排布（图标从左侧 40px 大字牌 → 第一行左上角 18px 小图标、应用名排到图标右侧、三行小正文整体下移给头部让位），**不是**逐帧渐变 morph；切换后图标与应用名从**透明**渐入。三处配套修正：① 切换瞬间卡片高度**同时**垫到 H1（头部占 22+13px 后三条小正文需要 66px，不一起长过去第三条会被底边裁掉，只剩两条的负状态）；② 图标 / 应用名的渐入进度改用**切换后额外拖过的距离**（不能用 ah —— 切换时高度已跳到 H1，ah 恒为 1，图标会一上来就完全显形）；③ 文字左侧那块 52px 让位空间**第一帧不动**，之后按拖动像素连贯收完（原先挂在行距阶段 s 上，而那一段只有 22px，切换后拖 11px 缩进就从 52 掉到 26 —— 视觉上「左边消失了」）。松手回弹到折叠态时布局自动复位，不会停在「展开排布 + 折叠高度」的负状态。实测逐帧：静态 rowLeft=68.0 / 第一帧 rowLeft=67.98（不变）、iconAlpha=0.003（透明）→ 拖动中 67→59.5→29.6→16（连贯回收）→ 松手后完整恢复。新增 2 例回归测试（第一帧左右不变 + 缩进连贯回收）。
- **feat** 通知卡的**渐入动效**重做：应用图标、应用名、正文改为**一起由浅变深**（此前只有小正文有渐出，图标与名字是「啪」一下出现，没有渐入过程）。① 曲线从 `smoothstep` 换成 `smootherstep`（一阶导两端为 0，起手与收尾无加速度突变，渐入更「呼吸」）；② **静态时图标在左侧原位且完全可见**（它是卡片主体），**开始拖动后图标迁到第一行左上角**，此刻**透明度归零再渐入**——避免大图标变身成头部小图标时出现两个图标的影；③ 应用名随头部浮起渐入，与图标共用同一条深度曲线。正文底色从 70% 提到 90% 不透明度（对齐真机实测 ≈ 0.90）——底色太浅时 opacity 渐入到 1 也只到 0.70，视觉上「渐深」就没有跨度。新增独立入口 `lib/lab/demos/notification_pull/main.dart`，可单跑：`flutter run -d chrome -t lib/lab/demos/notification_pull/main.dart`（底部有档位直达条：折叠 / 三条 / 四条 / 五条 / h100 / h110 / h120 / h140）。**Dart 版本为唯一真源，HTML 原型不再同步维护。** 配套 5 例渐入动效回归测试。

---

## 2026-11-05

### 国际象棋联机（chess）

- **fix** 残局房「选了残局却等于没选」：房主在准备阶段从残局库点「以此开局」后，返回准备页看不到残局、开局仍是标准棋盘（只有残局显示名与「下一步棋」变了）。
  - 根因在服务端 Lua `SET_RULES` 的残局分支：它拿 `c.initial_fen`（房间当前值，恒为标准起点）去改写轮次字段再写回，**本次传入的残局 FEN 从未落地**。客户端 `isEndgameRoom`（`initial_fen != 标准起点`）因此恒为 false → 面板判定「不是残局房」。改为按 `p.initial_fen` 改写后局面正确落库；两端同源，与平台无关。
  - 配套加固：客户端发 SET_RULES 前把 FEN 归一化成 6 字段（`ChessEndgame.normalizeFen`）——本地 `FenCodec` 接受 4/5 字段，服务端 `is_valid_fen_structure` 要求恰好 6 字段，缺字段同样会被静默忽略（同一症状）。
  - 守卫：修正 v9 静态守卫（它此前把错误写法当成"正确"锁进了测试），新增残局分支必须取自 `p.initial_fen` 的回归断言 + `normalizeFen` 单测。

## 2026-11-04

### 远程输入（remotetype）

- **fix** 虚拟手柄偶发整体失灵（游戏中十字键左右方向按了没反应、按钮扳机一起不响应）的手机端加固：
  - **初始化链失败不再被缓存**：此前电脑端引擎没起来、或网络抖动的那一瞬间让 `release_all + init` 失败，这条「失败」的初始化链会被一直带着走——此后每条手柄指令都裸发、撞电脑端 `unknown handle: pad1`，整个虚拟手柄变哑，要退出画布重进才恢复。现在失败即清链，下一条指令重新初始化。
  - **重连 / 接管托管会话后重置初始化链**：`connected` 事件在连接建立期间就发出去了，而事件订阅在其后才建立（事件流无重放，事件先到即丢）——这种情况下初始化链此前不会重置，电脑端已被释放的手柄句柄再也接不回来。
  - 配套：电脑端 **0.9.4+** 起引擎侧加了同题自愈（句柄失效自动重建并重放该条指令），不依赖手机端升级即可生效；手机端这两条是纵深防御。

## 2026-11-02

### 远程输入（remotetype）

- **feat** 画布键盘的 **⌫ / Del 支持长按**：按住不放持续删除（长按退格连删），松手即停。连发由电脑的键盘自动重复接管，重复延迟与重复率走系统键盘设置，与真实按住手感一致。Ctrl + ⌫ 按住 = 连续按词删除。
  - 依赖 PC 端 **0.9.3+**（引擎新增「按住」原语）：旧 PC 端不认得按下/松开两种事件，会把两者都当单击，点按退格变成双删——**先升 PC 端，再升手机端**。

## 2026-11-01

### 远程输入（remotetype）

- **feat** 内置游戏布局（方向键 / 轮盘）加**右摇杆**（stick-r）：瞄准 / 视角。出厂摆位落在 dpad 与手柄键区之间的中缝（直径 ≈120px，避开 L3 键）。**内置布局的出厂修订号抬到 7**：存量用户的内置布局按出厂覆盖后即见新摇杆（自定义布局不受影响；内置布局里自己改过的摆放会被重置）。
- **fix** 模拟摇杆的命中区从「扁矩形模块盒」收成「可见圆的外接方框」：此前矩形四角会抢走邻近按键的点击（右摇杆会吃掉手柄键区 L3 键左下弧约 16% 的按下面积）。
- **fix** 模拟摇杆的轴值半径改按可见圆算：模块盒扁于圆时（手动开启摇杆的缺省尺寸就是）纵向几乎推不满，纵轴近乎废掉。
- **fix** 模拟摇杆模块补自己的尺寸限位与缺省尺寸：出厂尺寸原先越界，编辑态第一次缩放就会把摇杆突然变大；手动开启的缺省尺寸也从输入框的扁比例改成近方形。

## 2026-10-31

### 远程输入（remotetype）

- **feat** 设置页新增**「发送后自动粘贴」**开关（默认关）：文件模块的图片 / 文件送达电脑剪贴板后，等 0.5s 自动发一条 Ctrl+V——内容直接贴进电脑当前焦点窗口，省一次手动粘贴。复用现有 hotkey 通道（PC 端零改动）；粘贴打进「此刻聚焦的窗口」，所以默认关、按需开。
- **feat** 文件模块加**图库源**，动作区成为三个并行图标入口：**拍照 / 图库 / 文件**。图库走系统相册选择器（与个人页 banner 裁取同一唤醒方式，自带图片网格搜索、免存储权限），选中即走 image 通道进电脑剪贴板——补上「文件源里找图不友好」的缺口。
- **feat** 文件模块加**上传文件**：任意文件（≤10MB）走同一条加密分片通道，电脑端落盘到**系统 temp**（`temp/RemoteType`，可安全回收、日志显示位置）后自动复制进剪贴板，Ctrl+V 即以**文件**形式粘贴（资源管理器 / 微信 / QQ 均可）。动作区改为一对**纯图标按钮**（拍照 / 上传，弱化色不抢画布），并修掉暗色主题下按钮与画布底色同色的「纯黑块」问题。配套 mn-rt 0.9.0（`set_clipboard_files` + 接收目录 `--receive-dir`）。
- **feat** 新增**文件模块**（画布模块系统第 9 个成员，横竖屏均可编排），第一个能力 = **实时拍照直进电脑剪贴板**：面板里点「拍照并发送」拉起系统相机，拍完照片走 RT1 加密分片上传（48KB/块，端到端 AES-256-GCM），PC 端解码写入系统剪贴板，**Ctrl+V 即贴**。逐块 ACK 驱动进度条（「发送分片 N/M 块」）；失败/断线重试只补未确认的块（同 id 续传，PC 端半成品保留 10 分钟）；传输中可取消。支持 ≤10MB 图片。配套 mn-rt 0.8.0（`set_clipboard_image` 注入引擎 action + rt-align img 通道），服务端零改动。布局里用：画布编辑 → 模块清单勾「文件」。

---

## 2026-10-27

### AI 图库（lab）

- **feat** 新增 **AI 图库** Lab demo（`ai-gallery`）：自动扫描最新 X 张图片，按自定义提示词逐张请求大模型生成结构化描述；列表页 3 列网格按 **AI 分组**（截图/照片/文档/二维码/…）chips 过滤，显示标题与重要性徽标；点开详情页**完全由 AI 返回的 JSON 驱动**——标准字段（标题/描述/分组/标签/重要性）+ AI 额外产出的全部字段动态渲染。支持 OpenAI 兼容与 Anthropic 双协议（base64 传图）、扫描数 3–60 可配、最大并发 1–8 可配（1 = 串行）、进入页面自动扫描开关；结果本地持久化，重扫跳过已完成项。
- **feat** `lib/api/llm/` 直连大模型 API 层：`LlmProtocol` 协议抽象 + OpenAI 兼容（Bearer、`image_url` data URL、自动处理 baseUrl 尾部 `/v1`）+ Anthropic（`x-api-key` + `anthropic-version`、`source.type=base64`、`max_tokens` 默认兜底）双协议实现，自持 http.Client（github/notion 模式）；协议测试 17 例。



## 2026-10-24

### 远程输入（remotetype）

- **feat** 布局切换面板改**方格抽屉**：胶囊点开的切换面板从行列表换成设置页钉选管理弹窗同款**浮卡抽屉**（圆角浮卡 + 拖拽把手 + 深色遮罩），主体按朝向分两段**方格网格**——竖屏布局在上、横屏布局在下，密度高于行列表；「远程输入设置」入口从列表尾部挪到抽屉**右上角「更多设置」**。激活勾全表只显示一个（当前朝向侧该侧激活的那格）。抽屉**可驱动方向**：点另一朝向的格子只转屏、抽屉不关，转完勾落到该侧原本激活的布局（面板就地刷新，想定哪张再点哪张），横竖两套互不覆盖。

---

## 2026-10-24

### 联机大厅（lobby）

- **fix** 房间号**不再拦截易混字符 0/O/1/I/L**：`RoomCodeRules.validate` 移除 `kConfusingChars` 校验分支，只剩长度校验（4–6 位大写字母数字）——手动输入含易混字符的房间号可直接提交，按服务端响应兜底提示。随机生成仍避开这些字符（生成偏好，非拦截）。

## 2026-10-22

### 界面 / 设置（ui / settings）

- **feat** 设置页拖拽时右下角的垃圾桶由 **48px 小圆钮**改为**横向宽扁投放条**（148×56，垃圾桶图标 +「拖到这里删除」文案）：命中区面积约为旧版 4.7 倍，拖到右下角松手即删，不用再费劲瞄准小圆点；候选悬停时染错色（红底红字）+ 微放大 1.06 倍。几何参数收口到 `const_settings.dart`。
- **fix** 投放条是 Scaffold 之外的页面级浮层，文案此前继承 Flutter 的 fallback 字体样式（monospace + 下划线），中文渲染成豆腐块并拖一条黄线；包一层透明 `Material` 取回主题字体与排版。

### 远程输入（remotetype）

- **refactor** 远程输入的布局改**可插拔**：布局表新增 `kind`（canvas 画布 / writer 写字页）与 `editable`（可否编排），页面按**激活布局的 kind** 选渲染路径，不再靠页面级布尔态切两套写死的页面。**写字页正式成为「布局之一」**——固定死的默认布局（kind=writer，不做模块化编排，持久化里的改动一律丢弃）；旧的「输入页」内置退役（出厂修订号 rev5 自动剔除旧盘条目）。
- **feat** 切换布局入口补齐：**竖屏页头**新增「切换布局 / 远程输入设置」，**横屏左上角**胶囊保留切换；两端共用同一份切换面板（只列当前朝向可用的布局，固定布局标注「固定布局」）。默认入口：竖屏 = 写字，横屏 = 触控屏；上次选的布局跨会话记住。
- **refactor** **编排整体搬进设置**：新建「远程输入设置」页（布局管理：改名 / 删除 / 新建 / 恢复出厂；模块与布局：模块开关 + 九宫格位置 + 三档尺寸；触摸板灵敏度；编辑快捷键）。画布只剩「切换布局 / 远程输入设置 / 返回写字」，胶囊里的「模块编排 / 编辑布局」与画布编辑顶栏的编排入口一并撤掉——编辑布局不再提到常用功能列表，只做设置项。
- **feat** **发送 / 换行**（回车注入方式）从写字页工具行搬到设置并持久化：写字页是固定形态，不再带这两颗小按钮；回车行为在「远程输入设置 → 输入 → 回车行为」里改，跨会话保留（原先是页面级内存态，切走即丢）。
- **refactor** 随模型调整退役「锁定横屏提示层」：横竖屏各有各的激活布局，竖屏不再渲染锁横屏的布局，提示层失去触发条件，一并移除（含旋转手机动画与「切换为横屏」收窄方向锁）。
- **feat** 画布**编辑态的功能清单改收纳式**：竖屏收在头部（顶部一颗「编辑工具」chip，点开显示模块显隐 / 编辑快捷键 / 完成清单），横屏把收纳挪到**右侧**竖排控制列表——横屏顶部是游戏 / 手柄的主视线，不再被工具条切掉；进编辑态默认收起，点开再看。
- **feat** **布局列表提为第一层**并附设置入口：切换面板（竖屏页头 / 横屏左上角）现在按朝向分组列出**所有**布局（另一朝向那组灰显「旋转到该朝向后可用」），列表下面附一个「远程输入设置」入口——切布局是高频动作，占第一层；设置与配置类功能（布局编排 / 回车行为 / 灵敏度 / 快捷键）尽量收进设置页，常用路径只留「切布局」这一件事。RT 设置页的布局区同步改成先列全部布局（点一下即切），管理动作收在「布局管理」一行。
- **feat** **布局胶囊统一**：每种布局左上角都有同一颗胶囊（连接状态点 + 当前布局名 + chevron），点开**直接就是布局面板**（第一层是全部布局的列表，最下面是「远程输入设置」入口）。写字页头部同步瘦身：去掉「切换布局 / 远程输入设置」两颗功能键——布局与设置不再往头部堆。
- **feat** **切布局直接转屏**：选到只属另一朝向的布局时（竖屏选游戏 → 直接转横屏；横屏选写字 → 直接转竖屏）立即把屏幕转过去，不用自己拧手机；写字页只属竖屏，触控屏这类双朝向布局保持当前朝向。
- **refactor** 撤掉「返回写字」旁门：写字页与其它布局平级，想回去从胶囊的布局列表里切即可；画布的系统返回直接回大厅。触摸板灵敏度等设置项只留在 RT 设置页，画布胶囊不再挂菜单。
- **feat** **所有布局共享同一套头部**：把「返回小圆按钮 + 布局胶囊」上提到页面层做浮层——内置（游戏 / 键盘 / 触控屏）、内置固定（写字）、用户自定义布局**一律长得一样**，画布自带的胶囊撤掉；详情态不再挂 AppBar（只有大厅保留标题栏）。返回是小圆按钮（iOS chevron），与布局胶囊**并列同高**（共用 32px 高度与半透明材质），头部**不显示电脑名**，只留控件（左侧「返回 + 布局胶囊」、右侧「重连」）。写字页内容按共享头部高度让位，画布全出血、头部浮在左上角（原胶囊位置）。
- **fix** 方向模块改两种布局：**四向键**（默认）上下左右 4 颗独立按键十字排布 + 中心毂，命中判定改十字矩形，斜角空隙不触发（四向语义不出斜向），跨键滑动换向、松手回中不变；**八向轮盘**圆形轮盘 + 45° 扇区判向，旋钮拖动跟手、弹簧回中，独立渲染路径。修 `Listener` 默认 `deferToChild` 导致十字键空隙 / 圆角外收不到指针 → 改 `opaque`；编排面板文案「方向模式」→「方向布局」，选项为四向键 / 八向轮盘。

---

## 2026-10-20

### 游戏（xiangqi）

- **feat** 新增**中国象棋（联机）**——第三款联机对战棋类（`lib/core/xiangqi/`，目录与「国际象棋 / 国际跳棋」1:1 镜像）。9×10 棋盘，完整象棋规则：蹩马腿、塞象眼、炮架（隔且仅隔一子）、象不过河、兵过河可横走不可后退、九宫限制、**将帅照面**（双将同列相望即非法）、**困毙判负**（与「国际象棋僵局算和」相反）。红先黑后（与国际象棋白先、国际跳棋白先都不同）
- **feat** 棋子**纯 SVG 自绘**（无图片素材、无字体字符）：汉字字形从 Noto Serif SC（SIL OFL，可自由嵌入再分发）提取轮廓烘焙进源码，`tool/extract_xiangqi_glyphs.py`（uv + fontTools）可重新生成。查证并绕开 flutter_svg 2.x 后端 **vector_graphics 不支持 `<text>`**（静默丢弃、棋子会变成无字空圆盘）这一坑——汉字一律走真实矢量 path，按 (棋种,颜色) 记忆化命中 flutter_svg 全局缓存
- **feat** 棋盘按实物布局重做：棋子压在**棋盘线交点**上（不是格心），**中间 7 条纵线在楚河汉界处断开**（左右边线贯通），九宫对角线，河界题字用同一套 SVG 汉字
- **feat** 对局功能齐备：**聊天**（文字 + 表情）、**认输**、**悔棋**、**求和**——房间匹配全链路（输入房间号 → 双方 ACK → 房主开局 → 走子）与「国际象棋 / 国际跳棋」同款协议（relay v3 Lua 服务端权威状态机，14 个 action、13 项服务端 `action_permissions` 权限表）
- **feat** 终局复盘：终局卡「复盘」入口 → 回放条接管底部（步进 / 自动播放 / 拖动进度条），棋盘只读；非终局快照自动退回放
- **feat** 状态栏明示执子色（红方 / 黑方）——此前只靠一个 12px 圆点，而红黑两方棋子底色都是象牙白、只差 1.6px 描边，根本分不出自己是谁
- **feat** 「你被将军」红字提示（"将军！你的将受攻，必须应将"）——此前只提示「将军！对手须应将」，轮到自己被将军时界面仍写「轮到你走」，要试几枚子发现没落点才反应过来
- **fix** 吃子标记被棋子**完全盖住**（看不见"这匹马我能吃"）：吃子点是画在棋子下层的实心小圆点（半径 0.30 格），棋子圆盘半径 0.423 格且画在上层 → 红点 100% 被象牙圆盘遮住，红色通道实际是死代码。改为在**棋子之上**画淡红晕 + 实心红环
- **fix** 上一手高亮由**方块**阴影改为**圆形**软斑，并上移到棋子层之上（此前终点那一格有子 → 被完全盖住，只剩起点可见）
- **fix** 去掉棋子底下的椭圆落子阴影（正是那层椭圆把正圆压得发扁不圆），圆盘改外圈 r=47 细描边 + 内圈细环，更圆润
- **fix** 移除炮位 / 兵位的棋盘折角记号：9×10 密集交点下显得杂乱，且开局全被棋子盖住、实战几乎零信息量
- **fix** 聊天入口浮层盖住并吃掉左上角那枚车的点击（48×48 不透明 pill 落在棋盘 0 行交点上）——象棋盘竖直方向比 8×8 多占约 37px，余量被吃光；棋盘区顶部留出 64px，二者永不相交
- **fix** 棋谱与服务端对不上时**静默分叉**：客户端重放棋谱时对无法重放的记录直接跳过，导致本地棋盘与服务端 `c.fen` 不一致、回合判定互相矛盾 → 双方棋盘锁死且毫无提示。改为不静默跳过，用该手之后服务端上报的 FEN 对齐棋盘，并在房页顶部提示「棋谱与服务端不一致」

### 游戏（chess / draughts / xiangqi）

- **refactor** 三款棋统一走服务端 **action 权限表**驱动按钮可点性（`canPerform(action)`，读服务端 `c.action_permissions` + 角色判定）：「国际跳棋 / 中国象棋」此前到处是 `_isHost` 特判，正是「无效按钮」UX bug 的温床；「国际象棋」虽然早就有这个 helper，房页却没用它 —— 终局「再来一局」等权限门仍是裸 `_isHost`。棋盘可交互门同步改为「本地回合判定 **且** 服务端权限放行」（服务端会拒绝的着法，客户端不再给出可点手感）
- **fix!** 国际象棋残局房「先手方」可与 FEN 轮次字段不一致 → **双端互锁死局**：服务端按 `first_mover` 覆盖先手方但 FEN 轮次字段没改，服务端 `side_to_move` 与客户端「FEN 轮次方」判反 → 服务端**静默拒绝**走子（无错误、无提示），双方都点不动、也看不出原因。服务端改为按 `first_mover` **改写 FEN 轮次字段**（服务端权威），两个分支（换残局 / 只改先手方）都改
- **fix** 终局声明在「零手」时可被接受：Lua 5.1 的 `-1 % 2 == 1` 让"刚走完的一方"判给对侧 → 未走一步即可自称获胜。三款棋的服务端 `CLAIM_END` 统一加「至少走过一手」门
- **fix** FEN 校验放行**缺将**的畸形局面：被当作开局接受后，客户端引擎立刻判"无将"终局 → 还没走一步就秒判负。客户端与服务端同步加棋子数量校验（每方：士/象/马/车/炮 ≤ 2、卒/兵 ≤ 5、将恰好 1 个）

### 认证（auth）

- **perf** 扫码批准不再内置条码识别引擎：原生 App 为了读一张「电脑屏幕上的登录码」要背着 ML Kit 的 `libbarhopper_v3.so`（4.16MB）+ 0.83MB 的 `.tflite` 模型 —— 改由**服务端解码**（`POST /api/qr/decode`，纯 Go 实现，不引入原生库），客户端退化为「拍一张照传上来」（`image_picker` 本就已在依赖里，不额外增加原生体积）。**APK 43.72MB → 38.04MB（-5.68MB）**，实测 `libbarhopper_v3.so` 与三个 `.tflite` 模型已从包里消失；代价是交互从「对准即扫」变成「对准 + 按一下快门」
- **fix** 服务端对超大照片给出可读提示：传输层的 body 上限此前与端点自己的图片上限同为 8MB，超大图片会在传输层被掐断、客户端只看到「无法连接认证中心」这种网络错误 —— 现在传输层上限提到 10MB，超限图片能走到端点并回「图片太大了」

### 构建（ci）

- **fix!** APK 流水线连挂 7 次（红在「Generate code」步骤，1m48s 即挂）：新增代码误用了 **null-aware 集合元素**（`?key: value`，Dart 3.8+）——SDK 自带 analyzer 认得、`flutter analyze` 本地全绿，但 CI 的 build_runner 内置 analyzer 版本更旧、解析不了 → "Expected an identifier" → 整条流水线红。已改回 `if (x != null) x: v` 写法并加 lint 豁免注释防止复发；工作流文档新增「提交前必须跑 `dart run build_runner build`」——这是 `flutter analyze` 唯一查不出的失败点

---

## 2026-10-17

### 游戏（draughts / chess）

- **fix!** 房间「幽灵满员」死锁（国际跳棋 + 国际象棋同修）：房主在准备态离场（房间转 ended、host_id 残留）+ 客人随后离场（只标 disconnected）会留下两个「幽灵座位」，之后任何人再进同一房间号都被服务端判 `join rejected` → 前端显示「已满员」，房间死锁到 TTL——连房主自己换设备都进不去。Lua `on_join` 补「空房回收」：非对局态（lobby/ended）且房内已无在线玩家 → 新来者接管为新房主、重置为全新房间；对局中（playing/ready）座位仍保留给断线重连。线上 relay 实弹验证：回收 PASS / 正常进客 PASS / 真满员仍 409 PASS
- **feat** 国际跳棋身份通道对齐国际象棋：`RelayDeviceIdResolver`（仅设备 UUID）→ `AccountIdentityResolver`（**登录 userId 优先**，未登录回退设备 UUID）——换手机 / 重装 / 重登后重进同一房间号识别为同一玩家，恢复原座位而非被误判新玩家。`ChessIdentity` 随之下沉为共享 `GameIdentity`（`game_kit/lobby/`，跨游戏统一新键 `login_user_id` + 只读兼容历史 `chess_user_id`），chess / 登录注册三处调用点同步迁移

### 游戏（draughts / game_audio）

- **feat** 国际跳棋棋盘对话：接入 `BoardChatOverlay` 左上角浮层（💬 入口 + 最新消息预览 + composer 双 tab 表情/记录 + 文字输入，节流防连发、终局/掉线禁发、回放中隐藏）——Lua 脚本此前已拼入共享 chat/emoji 段，本次补齐 UI 闭环；表情包走 `EmojiBundle.forGame('draughts')`（common 作用域兜底）。`BoardChatOverlay` 自 chess 下沉为 game_kit 共享组件（本就零棋种依赖，与上轮 `RelayConnectionStatusBadge` 同一防腐逻辑），chess 同步换引用

- **feat** 国际跳棋终局复盘：终局卡新增「复盘」入口（有棋谱才显示）——进入后一次性预计算全部局面子序列（步进 O(1)），回放条（|< < ▶/⏸ > >| + 步数 + 离散进度条 + 退出，新建 `DraughtsReplayBar` 对齐 chess 的 ChessReplayBar 精简版）接管底部、终局卡隐藏、棋盘只读；支持自动播放（800ms/手，播到终局自动停）、终局按 ▶ 从头重放、非 ended 快照自动退回放、返回键一次退回放二次退房
- **fix** PieceSound 换源竞态补漏：快路径在「另一音源加载中」窗口内直通会放错一次音色（自愈但可感）——加 `_loadingPath` 判定，快路径仅在无异源 in-flight 时直通；断线终端关闭分支显式清重连 overlay（防 scrim 压住 snackbar 永远转）；重连 overlay 文字深色主题对比度修复（onPrimary 暗字叠近黑 scrim → 固定白字，chess 同步修）
- **chore** 清理孤儿测试：metronome 动态 WAV 生成器已在 `8ab39268` 删除但其测试文件遗留（引用不存在的 lib 文件致 flutter analyze 全仓报错）——删除；顺带移除 draughts 死代码 `DraughtsRoom.canPerform` 恒真 stub

- **feat** 国际跳棋断线可见性三件套（对齐 chess）：WS 瞬断全屏「连接断开，正在重连…」overlay、自己掉线顶部红 banner（服务端 disconnected 表驱动 + 棋盘输入冻结）、终端关闭（被踢/房间过期/慢消费）snackbar 提示；AppBar 前置连接状态徽标——原 `ChessConnectionStatusBadge` 下沉为共享组件 `RelayConnectionStatusBadge`（`net_engine/relay_v3/`，实现本就零棋种依赖），chess 同步换引用
- **feat** 国际跳棋强制吃子可视化（激活棋盘闲置的 `captureHint` 红色通道）：有吃子义务的己方子红描边环、选中吃子子的落点红点（与安静落点蓝点区分）、吃子链将被吃掉的对方子红描边环——「必须吃」从一行小字变成棋盘上的直接视觉
- **fix** PieceSound 双音源串音 bug：落子/吃子共用单 AudioPlayer，原「每种音效各缓存一个加载 Future」在第一次吃子音后音源被 capture.wav 永久顶掉（且波及所有棋类的落子音）——改为按当前音源判定，换源时重新加载，同源保持零延迟直响；国际跳棋音效差分补对局态门（RESET 回准备态不再凭空响一声落子音）

- **feat** 国际跳棋对局页补齐 chess 同款操作基础设施：底部操作条（投降 / 悔棋 / 议和三按钮，对方挂起悔棋 / 议和申请时切换为「接受 + 拒绝」双按钮行，含等待回应禁用态与手数门槛）；AppBar 手动刷新按钮（fetchSnapshot + spinner 反馈，"怀疑卡了"应急入口）；认输确认对话框保留并迁到底部操作条。Lua 服务端新增 UNDO_OFFER / UNDO_ACCEPT / UNDO_DECLINE 三动作（与 chess 同构：先手方按 `host_color == initial_side` 推 pop 数、回滚 fen、重算吃子空着数），MOVE 后清残留 offer、RESET / on_leave 清 undo/emoji/chat 跨局状态
- **feat** 国际跳棋接入音效：吃子手播新资产 `capture.wav`（合成音色）、普通落子走 `PieceSound` 单例；自己走子即时响、对手走子按快照 fen 差分响（echo 去重防重响）
- **fix** 国际跳棋走子 / 认输 / 再来一局的发送失败静默问题：补 sendLock 防双击 + 失败 snackbar；走子与悔棋 409 时自动拉快照调和（"状态已过期，同步中…"），CLAIM_END 双端竞态改为 409 静默；MOVE 上报补 `ts` 字段（此前服务端棋谱时间恒为 0）

## 2026-10-13

### 界面 / 导航（ui / nav）

- **fix** AI 板块回归「一个模块」：`3544137a` 移除 AI 导航组时把 AI 助手页一并带出目录（设置页 AI Tab、`NavGroup.ai`、6 条 `ai-*` 拆分条目全删），AI 在底栏 / 设置页彻底不可达，只剩 `fr://lab/core/home` 深链。本次在核心组补回 **1 条** `core-ai`「AI 中心」→ `HomePage`：AI 不再拆成多个钉选单元，也不再缺席；Agent / Format / 小票 / 小助手 / pi 仍由页内 `kAssistantEntries` 列表承载
- **fix!** SVG 图标换色失效根因修复：色值替换缺 `#` 前缀（`fill="7A9A7E"` 非法色，flutter_svg 回退默认色）——此前 Lab 卡片 / 详情弹窗 / 收藏格子的图标颜色实际未生效。补 `#` 后轮廓随 `colors.text`、强调点随 `colors.accent` 真正生效；`colorizeLabSvg` 测试出口锁死
- **fix** 底栏选中 / 未选中无区别：`_toHex` 丢弃 alpha，未选中态 `primary@42%` 被渲染成全亮度。半透明色改输出 8 位 `#RRGGBBAA`（flutter_svg 支持），选中态明暗差恢复
- **feat** 强调点明度差自适应：主题 primary 与轮廓明度差 < 0.28 时自动调整——亮色主题（cobalt 深宝蓝 / zen 深鼠尾草）强调点提亮到 L0.62，深色主题（暮紫 / 暗黑）轮廓压暗 35% 让 primary 成为最亮元素；恢复设计稿「深轮廓 + 中高亮强调」的对比关系，全部站点（卡片 / 导航 / 设置 / 收藏）一处生效
- **feat** 「更多」弹窗格子支持拖拽排序（复用 lab 收藏同款 ReorderableBuilder）：longPressDelay 缩短到 200ms、feedback 放大 1.06（iOS 触弹）、拖动项带 18px 阴影在 sheet 明底上浮起、起拖/收拖轻触震动反馈；sheet 包 Consumer 让 setPins 后立即重建列表（不用关弹窗再开）。`_MoreCell` 转 StatefulWidget，叠加 `_PressCurve`（8% 过冲弹簧曲线，1.0→1.08→1.0）实现按下微弹放大 + 松手弹回原大小，配合 `HapticFeedback.selectionClick()` 给 iOS 触控节奏
- **test** `test/app_lifecycle/more_sheet_drag_test.dart`：NavPinsNotifier.setPins 重组（visible 段保留 / overflow 段重排）+ sanitize 兜底 + `PressBounceCurve` 4 个关键节点（t=0/0.35/0.7/1）
- **feat** 底栏钉选条 SVG 图标改双色：轮廓随选中态着色，强调点恒走主题自适应强调色——cobalt / zen 这类深 primary 主题在底栏也能看到醒目强调点
- **fix** 「更多」弹窗格子应用图标改双色：`NavEntryIcon(tint: cs.primary)` 让 body 与自适应 accent 都落回主色（zen/cobalt 等 mid-单色主题看起来是单色）——改用 `tint: cs.onSurface`（深轮廓）+ 自适应强调点，恢复深浅对比 mini-app-icon 观感
- **feat** SVG 图标铺进导航三处：底栏钉选条（`_NavTab` 轮廓随选中态着色）、设置页钉选 / 组件启用行首图标（`_LeadingIcon` onPrimaryContainer 轮廓 + 自适应强调点）、⋯ 溢出面板（`_MoreCell` onSurface 轮廓 + 自适应强调点）。新增 `NavEntry.labIconAsset` 字段 + `NavEntryIcon` 统一渲染器（SVG 优先 / Material icon 兜底），核心入口与未登记 demo 自动走兜底

### 主题（theme）

- **feat** 深色主题按钮规则落地：暮紫 / 暗黑下 FilledButton / ElevatedButton / FAB / SnackBar 从「primary 亮色实心块」改为「暗底 surfaceContainerHighest + 白字 + 1px outline 细边 + 主题色强调」，SnackBar 不再是 inverseSurface 亮块（334 处调用一处不改全量生效）；专注首页「今日专注」大卡同步分支为暗底细边卡 + 纯白数字 + 主题色引导语，去掉 primary 辉光；亮色四套主题保持 primary 实色不变。`dark_theme_test` 新增按钮规则组锁死 7 套主题的底 / 前 / 边断言
- **feat** 第 7 套独立主题「暗黑」：中性石墨无彩系（primary `#C9C5BD` 暖中性浅石墨、surface `#131311`、surfaceContainerHighest `#0C0C0A` 贴近 OLED 纯黑），与暮紫（冷紫 + 鎏金）明确区隔；AppColorsExtension 按 graphite 无彩规则衍生（灰绿 success / 灰琥珀 warning / 灰蓝 info + 8 位石墨 category）；`materialThemeModeProvider` 深色映射补 dark 分支（原 switch 只列 purple，dark 会错落到 light）；主题页按 `AppThemeMode.values` 自动出现第 7 张卡，状态层 / 持久化零改动

### 实验室框架（lab）

- **feat** 接入 `assets/lab-demo-icons/` 的 48 张 SVG 图标作为 demo 标准图标集，覆盖三处：Lab 卡片网格左上角、demo 详情弹窗标题、下拉面板收藏格子（原来一律星星占位）。每个 SVG 渲染时把设计稿硬编码的 `#2B3445`（主轮廓）替换为当前主题 `colors.text`、`#5B7CFA`（强调点）替换为 `colors.accent`——切换主题卡片图标随之变色。SVG 字符串按 asset 缓存（去重 + 单次 loadString），启动期预热 48 张避免首次打开 Lab 闪烁；未登记图标的后增 demo（session-host）回退原通用图标
- **test** 新增 `test/lab/lab_icon_test.dart`：主 slug 全部有专属 SVG 映射（白名单例外）、48 张全部登记、全部可从 bundle 加载且含主题色替换锚点（单色图标如时钟不强求强调色锚点，集合级断言覆盖度）

### 界面 / 导航（ui / nav）

- **fix** 钉选「统一登录 / 会话托管」等自身不铺背景的 demo 底栏根页露黑窗：主壳 Scaffold 恢复主题底色兜底（此前主壳与 DemoDetailPage 壳根页双层透明，一路透到 Flutter 黑窗）
- **feat** 底栏末位槽直连「设置」：钉选数不超过可见槽（容量 −1）且设置未被钉选时，末位不再显示 ⋯，点一下直接进设置；有溢出或设置已被钉在可见槽时保持原 ⋯ 行为

## 2026-10-12

### 远程输入（remotetype）

- **fix** 自动重连不稳定：加应用层心跳（15s ping / 45s 无响应判死）探针半开连接——此前切网/NAT 超时后本地 socket 半开、`isConnected` 恒真，自动重连永不触发、发送静默进黑洞（手动重连是整会话重建所以总能救活，两路径行为不一致的根因）；重试从单次改为 1.5s/4s/8s 三轮退避梯，全部失败才弹最终断开
- **fix** 输入框换行 bug：composer 从 `Expanded` 回退为固定高度（148）——expands 输入框随键盘伸缩时高度抖动，IME 重建合成区会把换行搅进正文；输入页同时改为全页面布局（不做底栏避让预留，底栏是浮层且键盘弹出自动隐藏），清空/重放按钮上移到顶部工具行，内容整体贴上排布
- **feat** 快捷键条改横向滑动 + 显示配置：托盘从多行堆叠改为单行横向滑动；新增「显示」入口，可配置「只显示名字 / 显示按键明细（×N·ms + 逐条 chord 预览）」与「单行 / 双行」，配置持久化
- **feat** 重放按钮：PC 端焦点丢失导致注入没落进目标框时，可一键把当前输入框全文重打（先发空快照清 PC 端 mirror，再重发全文，绕过 mirror diff 的无变化判定）
- **refactor** 移除内置语音按钮与 `speech_to_text` 依赖：语音走手机输入法自带听写，识别文本直接落输入框共用全文同步管线；回车「发送 / 换行」从通栏大 tab 改为紧凑小开关，纵向空间让给输入区
- **fix** 断线自动重连：socket 断开不再立刻弹「连接断开」，先静默重连一次，成功无感恢复、失败才提示；页面切回时对托管会话同样只重试一次
- **fix** 序列编排里的卡片拖不动（`ReorderableDragStartListener` 未绑定手柄）
- **feat** 快捷键编排改自绘虚拟键盘 + 序列宏：5 行 QWERTY + 折叠 Fn 区点按录入，一条快捷键 = 多个 chord + 毫秒间隔（0–1000ms 可调），触发按序发送；数据模型升级 v2 并兼容旧数据（`chords + intervalMs`）
- **feat** 接入 DemoSessionHost：退出页面不断连、回前台自动重连
- **feat** 输入页按茶禅原型重排；统一登录下连接 401 修复
- **refactor** `rt_page` 拆分为板块文件（1417 → 594 行）

### 实验室框架（lab）

- **feat** demo-scope 治理三步走：scope 契约 + 会话托管骨架（P0）、RemoteType 接入（P1）、空闲回收协程 + 会话托管监视面板 + 审计登记（P2）

### 界面 / 设置（ui / settings / theme）

- **feat** 六主题体系：新增宝蓝 cobalt，rose / ink / lemon / purple 按色卡重配
- **feat** 设置列表重排（钉选散卡 / 分组大组卡）；通用 Tab 新增「统一登录扫码」快捷入口
- **refactor** 底栏去通栏底轨、设置 Tab 改 PageView 横向滑动、底栏避让切回每页自加留白
- **fix** 底栏 Stack 浮层挂载 + 毛玻璃胶囊 + 键盘避让；`_NavTab` 文字槽固定防中文度量撑破；全屏 demo 不参与键盘 resize

## 2026-10-11

### 远程输入（remotetype）

- **feat** 接入统一登录：登录后静默铸 mn-rt 凭据，列出「我名下的电脑」点一下即连
- **feat** 输入页快捷键面板：预设组合键点按即发
- **feat** 回车注入双模式：发送（Enter）/ 换行（Shift+Enter）随快照即时切换
- **fix** 输入页固定高度不被键盘挤压

### 认证（auth）

- **feat** 统一登录改为原生表单（去掉 WebView 授权页）；新增 authhub 后端模块 + token 层双签发方
- **feat** 统一登录 · 扫码批准 Lab（auth-login）
- **fix** 客户端不再持有 refresh_token；扫码批准 preview 路径缺失修复；登录态与业务 token 两份凭据各归其位
- **fix** APK 后台下载 start 指令竞态导致自动下载失效

### 界面（ui）

- **feat** 主壳底栏透明液态玻璃近似
- **fix** 游戏中心 / 房间就绪对齐主题浮卡壳；大厅 / 设置配色回归 theme primary；快捷底栏根页隐藏无效返回键

## 2026-10-10

### 远程输入（lab）

- **feat!** 固定三 Tab 底栏重构为可钉选 / 可重排 / 可搜索 / 可观测的快捷导航
- **feat** 启动期游戏封面 KV 预热 + 设置页接真实缩略图
- **fix!** 语音不同步真正根因——`onChanged` 捕获不到「结束合成」帧
- **fix** ASR `error_busy` 根因修复——楔死识别器强制销毁重建 + 自动重试
- **feat** iOS 手感升级：滑动分段胶囊 / 列表拖拽 Q 弹 / 内容页弹簧切换
- **fix** ⋯ 模态面板「设置」点击无反应 + pop 后 setState 时序错乱
