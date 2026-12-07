# APPGate HTTPS 解密（明文抓包）设计与使用说明

本文描述 Lab / APPGate 在既有 VPN 抓包基础上新增的 **HTTPS 明文预览**能力：默认关闭、按域名白名单启用、其余流量保持原样透传。

## 1. 背景与边界

APPGate 原有的抓包链路是：`VpnService` 建 TUN → 读取 IP 包 → 解析 TCP/UDP → 用真实 Socket 转发字节。这条链路只能看到**加密载荷**，无法看到 URL、请求头与响应体。

本能力的目标是：对**明确指定域名**的 HTTPS 连接做进程内 TLS 终结（MITM），把解密后的 HTTP/1.x 报文同时用于两件事：

1. 原样转发给应用（不改变应用行为）；
2. 截取头部与正文片段，供 Lab 页面展示。

明确的非目标：

- 不替换系统 CA，不尝试绕过应用的证书固定（SSL Pinning）；
- 不解密 QUIC / HTTP/3、UDP 与私有协议；
- 不做全局中间人：未配置的域名、未识别的协议一律原始隧道透传。

## 2. 架构

```
应用 App
  │  写入 TUN（原始 IP 包）
  ▼
AppGateVpnService ──► AppGateForwarder（IP/TCP 重组、5 元组连接表）
                         │ 443/80 且本地代理可用时
                         ▼
                    AppGateLocalProxy（127.0.0.1 随机端口，仅本进程可连）
                         │ 读 5 元组握手头 → 窥探 ClientHello(SNI)
                         ├── 未命中白名单 / 非 TLS → 原始透传（protect 上游 socket）
                         └── 命中白名单 → 双端 TLS
                                ├─ 服务端：AppGateCertificateAuthority 按 SNI 签发叶子证书
                                ├─ 客户端：系统信任链校验真实服务器
                                └─ 明文 HTTP/1.x 由 AppGateHttpStream 逐字节转发并截取
                         ▼
                    AppGateBus（事件 + 抓包记录）→ Flutter Lab 页面
```

关键组件：

| 文件 | 职责 |
| --- | --- |
| `AppGateTlsPeek.kt` | 只读窥探 TLS ClientHello，解析 SNI；支持跨多条 record；窥探后字节全部回推 |
| `AppGateCertificateAuthority.kt` | 进程内 Root CA（PKCS#12 存私有目录）+ 按主机名缓存的叶子证书（IP SAN / DNS SAN） |
| `AppGateLocalProxy.kt` | 回环地址上的 TLS 终结与 HTTP 流转换；含非命中流量的原始透传 |
| `AppGateHttpStream.kt` | HTTP/1.x 流式读写：Content-Length / chunked / HEAD / 204 / 304 / 连接关闭 |
| `AppGateMitmConfig.kt` | 开关与域名白名单（SharedPreferences，支持 `*.example.com`） |
| `AppGateChannel.kt` | 方法通道：导出 CA、读写配置、查询指纹 |

### 2.1 为什么需要回环 socket 桥

JSSE 的服务端 TLS 只能基于 `Socket` 建立（`SSLSocketFactory.createSocket(Socket, host, port, autoClose)`），没有"从 InputStream 接管已窥探字节"的构造方式。因此窥探完成后，用一个回环 `ServerSocket` 建一对 socket：

- 一条泵线程把应用明文（含已回推的 ClientHello）写入其中一个 socket；
- `SSLSocket` 作为服务端在另一个 socket 上完成握手；
- 第二条泵线程把 TLS 输出的密文写回应用。

这样既保留了 SNI 窥探，又不用把加密字节重新塞回 TUN 层。每连接额外开销为 2 个 loopback socket 与 2 条守护线程，仅在白名单命中时产生。

### 2.2 ALPN 与协议版本

两侧都不显式声明 ALPN，因此协商结果为 HTTP/1.1；这是 `AppGateHttpStream` 能按 HTTP/1.x 解析的前提。若后续要支持 h2，需要引入 HPACK 与帧层，成本显著上升，暂不纳入。

## 3. 使用流程

1. 打开 Lab → APPGate → 「网关」页签，切到 HTTPS 解密卡片；
2. 点「导出 CA」：生成 `appgate_root_ca.pem`，通过系统安装器/分享面板交给用户；
3. 在系统设置中安装该 CA（设置 → 安全 → 加密与凭据 → 安装证书 → CA 证书）；
4. 在卡片中填写需要解密的域名（逗号或换行分隔，支持 `*.example.com`），打开「HTTPS 解密」开关；
5. 启动 VPN，操作目标应用，回到「抓包」页签查看明文请求/响应。

### 3.1 目标应用必须信任该 CA

Android 7（API 24）起，应用默认**不再信任用户安装的 CA**，只信任系统 CA。要让某个应用被解密，需要满足其一：

- 该应用的 `targetSdk < 24`；
- 该应用自带 `network_security_config.xml` 且显式信任 `user` 证书（常见于 debug 构建）；
- 在 Root/可写系统的设备上把 CA 装入系统证书区。

本仓库的 **debug 构建**自带 `src/debug/res/xml/network_security_config.xml`，仅对 fr 自身的 debug 包信任用户 CA，用于链路自测；release 构建不受影响。

## 4. 已知限制

1. **证书固定**：使用 Pinning 的应用会在握手阶段拒绝自签叶子证书，表现为该应用的连接失败（此时应把对应域名移出白名单，恢复透传）。
2. **非 HTTP/1.1 流量**：WebSocket（`Upgrade: websocket`，101 响应后转为双向帧）、gRPC、QUIC 等无法按 HTTP/1.x 解析。当前实现对这类升级连接会在 101 之后解析失败并中断，因此**建议把这类域名排除在白名单外**（保持原始透传）。后续若要支持，需要在收到 101 后切换为纯字节中继。
3. **HTTP/2 客户端**：若客户端在 ClientHello 中只提供 h2 且不接受回退，会因为服务端未选 h2 而失败；主流客户端都保留 http/1.1，实际影响有限。
4. **正文截取上限**：单条消息最多保留 64 KiB 用于展示，超出部分标记 `truncated`，但转发不受影响。
5. **明文内容的敏感性**：解密后的头部与正文进入内存与抓包列表，仅建议在调试场景开启，用完即关。

## 5. 验证

- 单元测试：`android/app/src/test/java/io/github/xiaodouzi/fr/native/appgate/`
  - `AppGateTlsPeekTest`：单 record / 分片 record 的 SNI 解析、非 TLS 与截断报文的回推不变量、主机名校验；
  - `AppGateHttpStreamTest`：请求转发、chunked 响应、重复 Content-Length 拒绝、204 + close 结束。
- 运行方式（本机需 JDK 21）：

```bash
cd android && JAVA_HOME=<jdk21> ./gradlew :app:testDebugUnitTest \
  --tests "io.github.xiaodouzi.fr.native.appgate.*" --no-parallel -x lint
```

> 注：本仓库 `gradle.properties` 开启了 `org.gradle.parallel=true`，与 Flutter 的 included build 组合时偶发 composite 构建死锁（卡在 `DefaultBuildControllers.awaitCompletion`）。命令行验证统一加 `--no-parallel`。

## 6. 安全设计要点

- Root CA 私钥仅以 PKCS#12 形式保存在应用私有目录，不导出；导出接口只输出 PEM 公钥证书。
- 解密默认关闭，且必须显式配置域名白名单；空名单不解密任何流量。
- 叶子证书按 SNI 动态签发，有效期 397 天（受浏览器/系统对服务器证书上限约束），缓存上限 64 个主机名。
- 本地代理只监听 `127.0.0.1`，且协议要求先写入 5 元组握手头，设备上其他应用无法借它做通用代理。
