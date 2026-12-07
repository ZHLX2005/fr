package io.github.xiaodouzi.fr.native.appgate

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.VpnService
import android.os.Build
import android.os.IBinder
import android.os.ParcelFileDescriptor
import androidx.core.app.NotificationCompat
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.InetAddress

/**
 * APPGate VPN 核心服务。
 *
 * 职责：
 * 1. 通过 [VpnService.Builder] 建立 TUN 接口，接管全网流量；
 * 2. 读线程从 TUN 读原始 IPv4 包，交给 [AppGateForwarder] 转发/拦截；
 * 3. 每个包解析后经 [AppGateBus] 上报抓包事件（原始 hex + 协议摘要）；
 * 4. 按 uid 归属应用，结合 [AppGateStore] 规则决定 WiFi/移动网络放行。
 *
 * Builder 参数参考 PCAPdroid：`addAddress` + 两条 /1 路由覆盖全网 +
 * `addDnsServer` 指向虚拟地址以捕获 DNS；用 `setMetered(false)` 避免被计入流量。
 */
class AppGateVpnService : VpnService() {

    private var vpnInterface: ParcelFileDescriptor? = null
    private var input: FileInputStream? = null
    private var output: FileOutputStream? = null
    private var forwarder: AppGateForwarder? = null
    @Volatile
    private var running = false
    private var ioThread: Thread? = null

    private lateinit var store: AppGateStore
    private lateinit var apps: AppGateApps
    private lateinit var mitmConfig: AppGateMitmConfig
    private lateinit var ca: AppGateCertificateAuthority

    companion object {
        const val ACTION_START = "io.github.xiaodouzi.fr.appgate.START"
        const val ACTION_STOP = "io.github.xiaodouzi.fr.appgate.STOP"
        private const val CHANNEL_ID = "appgate_vpn"
        private const val NOTIFY_ID = 8801

        // VPN 虚拟地址段（与外网隔离）；DNS 黑洞修复中 Forwarder 需按此地址识别虚拟 DNS
        private const val VPN_ADDR = "10.9.0.2"
        const val VPN_DNS = "10.9.0.1"
        private const val MTU = 1500

        fun start(context: Context) {
            val i = Intent(context, AppGateVpnService::class.java).setAction(ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(i)
            } else {
                context.startService(i)
            }
        }

        fun stop(context: Context) {
            val i = Intent(context, AppGateVpnService::class.java).setAction(ACTION_STOP)
            context.startService(i)
        }
    }

    override fun onCreate() {
        super.onCreate()
        store = AppGateStore(this)
        apps = AppGateApps(this)
        mitmConfig = AppGateMitmConfig(this)
        ca = AppGateCertificateAuthority.get(this)
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> { stopVpn(); return START_NOT_STICKY }
            ACTION_START -> {
                // 立刻前台化：startForegroundService 拉起的服务必须在 5 秒内
                // startForeground，否则系统抛 RemoteServiceException 杀掉整个
                // app 进程（「点了启动没反应、无法关闭」的崩溃根源之一）。
                // establish 耗时再长也不至于吃满 5 秒约束；失败路径 stopVpn
                // 里的 stopForeground 也由此有了合法的前台状态可退。
                promoteForeground()
                startVpn()
            }
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? =
        if (intent?.action == SERVICE_INTERFACE) super.onBind(intent) else null

    private fun startVpn() {
        // 防抖：RUNNING/STARTING 期间重复 start 直接忽略——否则会二次 establish
        // 建第二条 TUN（失败 → ERROR → UI 无法启动也「无法关闭」）。
        if (running ||
            AppGateBus.state == VpnState.STARTING ||
            AppGateBus.state == VpnState.RUNNING
        ) {
            AppGateBus.setState(AppGateBus.state)
            return
        }
        AppGateBus.setState(VpnState.STARTING)
        var mitmDegraded = false
        try {
            // 防止自身流量回环：把自己排除在 VPN 之外
            val builder = Builder()
                .setSession("APPGate")
                .setMtu(MTU)
                .addAddress(VPN_ADDR, 24)
                .addRoute("0.0.0.0", 1)
                .addRoute("128.0.0.0", 1)
                .addDnsServer(VPN_DNS)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) builder.setMetered(false)
            runCatching { builder.addDisallowedApplication(packageName) }

            // 必须在 establish 之前采集底层网络 DNS，否则 activeNetwork 已是 VPN 自身
            val realDns = detectRealDns()
            // 同理：网络类型初始值也必须在 establish 之前采集——establish 后
            // activeNetwork 是 VPN 自身（无 WiFi transport），WiFi 会被误判成移动。
            val initialNetwork = detectNetwork()

            vpnInterface = builder.establish()
                ?: throw IllegalStateException("VPN 接口建立失败（可能被系统拒绝）")

            input = FileInputStream(vpnInterface!!.fileDescriptor)
            output = FileOutputStream(vpnInterface!!.fileDescriptor)

            forwarder = AppGateForwarder(this, ::writeToTun).apply {
                this.store = this@AppGateVpnService.store
                // 初始网络类型在 establish 之前采集（见上方 initialNetwork），
                // 运行期由 networkCallback（下方注册）持续更新。
                currentNetwork = initialNetwork
                // DNS 黑洞修复：把目的为虚拟 DNS 的查询转发到真实 DNS
                this.dnsServers = realDns
                // packetLoop 已用 5 元组解析并回填 uidMap；拦截决策按 key 查询即可
                uidResolver = { key -> AppGateBus.getUid(key) }
                onBlocked = { p, uid -> emitCapture(p, uid, blocked = true) }
            }

            // HTTPS 明文解密：默认关闭；开启时仅拦截「域名白名单 / 目标应用」命中的
            // 连接，其余原样透传。代理走懒启动（反馈第 2 轮）：启动时未开启、运行期
            // 在页面打开开关也能即时生效，无需重启网关。
            forwarder?.onDecrypted = { message, key -> emitDecrypted(key, message) }
            forwarder?.mitmConfig = mitmConfig
            forwarder?.certificateAuthority = ca
            forwarder?.protectSocket = { socket ->
                runCatching { protect(socket) }.getOrDefault(false)
            }
            forwarder?.appOfKey = { key -> apps.uidToPackage(AppGateBus.getUid(key)) }
            forwarder?.onMitmFailure = { host, pkg, key, port -> emitMitmFailure(host, pkg, key, port) }
            if (mitmConfig.enabled) {
                val proxyPort = forwarder?.startLocalProxy()
                if (proxyPort == null) mitmDegraded = true
            }

            // 网络类型实时跟踪：默认 NetworkRequest 天然排除 VPN（含 NOT_VPN
            // capability），WiFi/蜂窝切换时更新 currentNetwork。
            registerNetworkTracking()

            promoteForeground()
            running = true
            AppGateBus.setState(
                VpnState.RUNNING,
                if (mitmDegraded) "HTTPS 解密代理启动失败，已降级为原始抓包" else "",
            )

            ioThread = Thread({ packetLoop() }, "appgate-tun-read").apply { start() }
        } catch (e: Exception) {
            AppGateBus.setState(VpnState.ERROR, e.message ?: "启动失败")
            stopVpn()
        }
    }

    private fun stopVpn() {
        running = false
        unregisterNetworkTracking()
        forwarder?.shutdown()
        forwarder = null
        runCatching { input?.close() }; input = null
        runCatching { output?.close() }; output = null
        runCatching { vpnInterface?.close() }; vpnInterface = null
        ioThread = null
        // stopForeground(int) 重载是 API 33 才有的；minSdk 21，低版本上调用
        // 会 NoSuchMethodError 崩掉服务（「无法正常关闭」的崩溃根源之二）。
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION") stopForeground(true)
        }
        AppGateBus.setState(VpnState.IDLE)
        stopSelf()
    }

    /**
     * 前台化（幂等，可重复调用）。
     *
     * Android 14+（API 34）按 manifest 的 foregroundServiceType 校验：声明了
     * specialUse 就必须在 startForeground 三参重载里显式带上该类型，否则抛
     * MissingForegroundServiceTypeException。API 29~33 无类型校验，两参即可。
     */
    private fun promoteForeground() {
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFY_ID, buildNotification(),
                    android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
                )
            } else {
                startForeground(NOTIFY_ID, buildNotification())
            }
        }
    }

    /** TUN 读循环。 */
    private fun packetLoop() {
        val buf = ByteArray(MTU + 100)
        while (running) {
            try {
                val n = input?.read(buf) ?: break
                if (n <= 0) continue
                val packet = buf.copyOf(n)
                // 抓包上报（解析与 hex 在 emitCapture 内）
                val parsed = AppGatePacket.parse(packet)
                if (AppGatePacket.isValid(parsed)) {
                    // 用 5 元组精确解析归属 uid（API 29+），并回填 uidMap 供拦截决策复用
                    val uid = resolveUid(parsed)
                    emitCapture(parsed, uid, blocked = false)
                    forwarder?.handlePacket(packet)
                }
            } catch (e: Exception) {
                if (running) AppGateBus.setState(VpnState.ERROR, e.message ?: "读包异常")
                break
            }
        }
    }

    /** 把响应包写回 TUN（供 Forwarder 回调）。 */
    private fun writeToTun(packet: ByteArray) {
        try {
            synchronized(this) { output?.write(packet); output?.flush() }
        } catch (e: Exception) {
            // 忽略：连接可能已关闭
        }
    }

    /** 抓包 -> 事件总线。 */
    private fun emitCapture(p: AppGatePacket, uid: Int, blocked: Boolean) {
        val pkg = apps.uidToPackage(uid)
        val appName = apps.uidToAppName(uid) ?: "未知应用($uid)"
        val summary = runCatching {
            AppGateInspector.summarize(p.payload, p.srcPort, p.dstPort, p.protocol)
        }.getOrDefault("${p.protocolName} · ${p.payload.size}B")
        val event = CaptureEvent(
            id = System.currentTimeMillis(),
            tsMillis = System.currentTimeMillis(),
            protocol = p.protocolName,
            srcIp = p.srcIp, dstIp = p.dstIp,
            srcPort = p.srcPort, dstPort = p.dstPort,
            uid = uid,
            packageName = pkg ?: "",
            appName = appName,
            bytes = p.raw.size,
            flags = p.tcpFlags,
            summary = summary,
            rawHex = if (AppGateBus.recordRaw) AppGateInspector.toHex(p.raw) else "",
            blocked = blocked,
        )
        AppGateBus.emit(event)
    }

    /** 把本地 TLS 终结得到的明文 HTTP 消息转成抓包记录（含完整明文块）。 */
    private fun emitDecrypted(key: String, m: AppGateDecryptedMessage) {
        val uid = AppGateBus.getUid(key)
        val pkg = apps.uidToPackage(uid)
        val appName = apps.uidToAppName(uid) ?: "未知应用($uid)"
        val scheme = if (m.port == 443) "https" else "http"
        // 反馈第 3 轮：正文不再塞进 summary（列表行只留一行 URL，正文进 plaintext
        // 由详情页的「明文」视图承载，与 Hex 视图明确区分）。
        val summary = if (m.request) {
            "HTTP REQ ${m.method} $scheme://${m.host}${m.path}"
        } else {
            "HTTP RESP ${m.statusCode} $scheme://${m.host}"
        }
        val event = CaptureEvent(
            id = System.currentTimeMillis(),
            tsMillis = System.currentTimeMillis(),
            protocol = if (m.port == 443) "HTTPS" else "HTTP",
            srcIp = "local", dstIp = m.host,
            srcPort = 0, dstPort = m.port,
            uid = uid,
            packageName = pkg ?: "",
            appName = appName,
            bytes = m.bytes,
            flags = 0,
            summary = summary,
            rawHex = "",
            blocked = false,
            plaintext = AppGateHttpStream.toPlainText(m),
        )
        AppGateBus.emit(event)
    }

    /**
     * MITM 握手被客户端拒绝（SSL Pinning / 未信任用户 CA）时上报一条抓包记录，
     * 让「按应用解密后 App 断连」可解释：该应用的失败主机已自动回退透传。
     */
    private fun emitMitmFailure(host: String, packageName: String?, key: String, port: Int) {
        val uid = AppGateBus.getUid(key)
        val appName = packageName?.let { apps.uidToAppName(uid) } ?: ""
        AppGateBus.emit(
            CaptureEvent(
                id = System.currentTimeMillis(),
                tsMillis = System.currentTimeMillis(),
                protocol = "TLS",
                srcIp = "local", dstIp = host,
                srcPort = 0, dstPort = port,
                uid = uid,
                packageName = packageName ?: "",
                appName = appName.ifEmpty { "未知应用" },
                bytes = 0,
                flags = 0,
                summary = "TLS 握手被拒绝（客户端固定证书/未信任 CA，或上游服务器证书不可信），该应用+主机后续连接已回退透传",
                rawHex = "",
                blocked = false,
            ),
        )
    }

    /**
     * 5 元组 -> uid 归属解析（反馈第 2 轮增强，第 5 轮重写）。
     *
     * 优先级：
     * 1. uidMap 缓存命中直接返回（热路径零开销，每包只查一次 ConcurrentHashMap）；
     * 2. 未命中调 [AppGateUidResolver]：API 29+ 走 ConnectivityManager
     *    （public API，VPN 活跃时生效；旧实现反射 VpnService 的 SystemApi
     *    变体必被 SecurityException 拒掉，uid 恒 -1），<Q 解析 /proc/net；
     * 3. 解析成功回填 uidMap；仍失败返回 -1（规则默认放行）。
     *
     * 这是「从应用入口查看该应用抓包」与「分应用联网控制」的共同数据基础。
     */
    private fun resolveUid(p: AppGatePacket): Int {
        val key = p.key
        val cached = AppGateBus.getUid(key)
        if (cached >= 0) return cached
        val resolved = AppGateUidResolver.resolve(
            connectivityManager,
            p.protocol, p.srcIp, p.srcPort, p.dstIp, p.dstPort,
        )
        if (resolved >= 0) {
            AppGateBus.putUid(key, resolved)
            return resolved
        }
        return -1
    }

    // ---------------- 网络类型跟踪（WiFi / 移动） ----------------

    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private val connectivityManager
        get() = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    /**
     * 注册底层网络回调，持续更新 [AppGateForwarder.currentNetwork]。
     *
     * NetworkRequest 默认能力集包含 NOT_VPN，不会匹配 VPN 自身网络；
     * 只监听带 INTERNET 能力的真实网络，WiFi/蜂窝切换即时生效。
     * （旧实现只在启动时读一次 activeNetwork——establish 后那已是 VPN，
     * 恒判 MOBILE，导致「拦截 WiFi 永远无效」。）
     */
    private fun registerNetworkTracking() {
        if (networkCallback != null) return
        val request = android.net.NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(
                network: android.net.Network,
                capabilities: NetworkCapabilities,
            ) {
                updateNetworkType(capabilities)
            }

            override fun onAvailable(network: android.net.Network) {
                runCatching {
                    connectivityManager.getNetworkCapabilities(network)?.let { updateNetworkType(it) }
                }
            }
        }
        runCatching { connectivityManager.registerNetworkCallback(request, cb) }
            .onSuccess { networkCallback = cb }
    }

    private fun unregisterNetworkTracking() {
        networkCallback?.let { cb ->
            runCatching { connectivityManager.unregisterNetworkCallback(cb) }
        }
        networkCallback = null
    }

    private fun updateNetworkType(caps: NetworkCapabilities) {
        val type = if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
            AppGateStore.NetworkType.WIFI
        } else {
            AppGateStore.NetworkType.MOBILE
        }
        if (type != forwarder?.currentNetwork) {
            forwarder?.currentNetwork = type
        }
    }

    private fun detectNetwork(): AppGateStore.NetworkType {
        val cm = connectivityManager
        val caps = cm.activeNetwork?.let { cm.getNetworkCapabilities(it) }
        val wifi = caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
        return if (wifi) AppGateStore.NetworkType.WIFI else AppGateStore.NetworkType.MOBILE
    }

    /**
     * 采集底层网络的真实 DNS 服务器（DNS 黑洞修复的数据来源）。
     *
     * 在 [establish] 之前调用：此时 VPN 接口尚未建立，遍历系统全部网络的
     * LinkProperties 即可拿到真实 DNS；过滤掉虚拟 DNS 自身兜底防误采。
     * 采集失败/为空时由 Forwarder 侧兜底为公共 DNS（223.5.5.5 / 119.29.29.29 / 8.8.8.8）。
     */
    @Suppress("DEPRECATION") // allNetworks 在 API 31+ 有替代，但 minSdk 兼容场景仍最通用
    private fun detectRealDns(): List<InetAddress> {
        val result = LinkedHashSet<InetAddress>()
        runCatching {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            for (network in cm.allNetworks) {
                val lp = cm.getLinkProperties(network) ?: continue
                for (dns in lp.dnsServers) {
                    val host = dns.hostAddress ?: continue
                    if (!host.startsWith(VPN_DNS)) result.add(dns)
                }
            }
        }
        return result.toList()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(CHANNEL_ID, "APPGate 网络网关", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java)?.createNotificationChannel(ch)
        }
    }

    private fun buildNotification(): Notification {
        val pi = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_upload)
            .setContentTitle("APPGate 已启用")
            .setContentText("正在接管流量 · 点击返回")
            .setContentIntent(pi)
            .setOngoing(true)
            .build()
    }

    override fun onDestroy() {
        stopVpn()
        super.onDestroy()
    }
}
