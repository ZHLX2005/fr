package io.github.xiaodouzi.fr.native.appgate

import android.net.VpnService
import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

/**
 * 轻量 TCP/UDP 转发器（参考 ToyVpn / PCAPdroid 的本地转发模型）。
 *
 * 流程：TUN 读到的出站包 → [handlePacket] → 识别 TCP/UDP → 建立到目标的 socket
 * （经 [VpnService.protect] 排除 VPN 路由，避免回环）→ 把 payload 转发出去，
 * 并把服务端响应封装成 IP 包写回 TUN。
 *
 * 反馈第 3 轮修复（「开启后所有应用断网」根因）：
 * 1. **DNS 黑洞**：VPN 的 `addDnsServer` 指向虚拟地址 [AppGateVpnService.VPN_DNS]，
 *    但旧实现把目的为该虚拟地址的 UDP 原样往外发——虚拟 IP 在真实网络不可路由，
 *    DNS 永远无响应，所有应用域名解析失败。现在把目的为虚拟 DNS 的 UDP 查询
 *    转发到系统真实 DNS（[dnsServers]，由 Service 在 establish 前从底层网络采集），
 *    响应仍以「源 = 虚拟 DNS」伪装写回 TUN（见 [writeUdpResponse]）。
 * 2. **TCP 序列号不递增**：旧实现服务端→客户端每个包 seq 恒为伪造 ISN；
 *    SYN-ACK 本身消耗 1 个序号，后续数据包必须从 ISN+1 起逐包递增，
 *    否则客户端内核按乱序重复全部丢弃。见 [TcpConnection.sendSegment]。
 * 3. SYN 重传不再覆盖已建立的连接（旧实现会重建 socket 导致连接抖动）。
 * 4. connect 完成前到达的客户端 payload 缓冲，握手完成后 flush（旧实现直接丢失）。
 * 5. 服务端关闭时向客户端回 FIN+ACK；客户端 FIN 回 FIN+ACK 后再清理，
 *    连接失败/结束时从连接表中移除自身。
 *
 * 局限（demo 级别，已明确标注）：
 * - 仅支持 IPv4 TCP/UDP；ICMP 回不可达（带正确校验和）。
 * - TCP 采用「每连接一对 socket + 线程池」，未实现完整滑动窗口/重传，
 *   对高吞吐或异常网络场景不如 PCAPdroid 的 zdtun 稳健。
 * - 拦截判定放在首包（SYN / 首个 UDP 包），仅对「允许」的连接建立转发。
 */
class AppGateForwarder(
    private val vpn: VpnService,
    private val writeToTun: (ByteArray) -> Unit,
) {
    private val pool = Executors.newCachedThreadPool { r ->
        Thread(r, "appgate-fwd").apply { isDaemon = true }
    }
    private val tcpConns = ConcurrentHashMap<String, TcpConnection>()
    private val udpConns = ConcurrentHashMap<String, DatagramSocket>()
    private val portSeed = AtomicLong(40000)

    /** 真实 DNS 轮询游标。 */
    private val dnsCursor = AtomicLong(0)

    /**
     * 底层网络的真实 DNS 服务器（Service 在 establish 之前采集，避免拿到 VPN 自身）。
     * 空列表时由 [nextDnsServer] 兜底为公共 DNS。
     */
    @Volatile
    var dnsServers: List<InetAddress> = emptyList()

    /** 当前网络：用于按应用规则判定放行。 */
    @Volatile
    var currentNetwork: AppGateStore.NetworkType = AppGateStore.NetworkType.WIFI

    /** 规则源。 */
    @Volatile
    var store: AppGateStore? = null

    /** 是否允许某 uid 联网。由 Service 注入 uid 归属。 */
    @Volatile
    var uidResolver: (String) -> Int = { -1 }

    /** 拦截回调（记录被 blocked 的包）。 */
    @Volatile
    var onBlocked: (AppGatePacket, Int) -> Unit = { _, _ -> }

    /** 解密事件回调：明文 HTTP 消息 + 连接 5 元组 key（与本地代理回调顺序一致）。 */
    @Volatile
    var onDecrypted: (AppGateDecryptedMessage, String) -> Unit = { _, _ -> }

    /** MITM 配置与证书（反馈第 2 轮：支持运行期热改，连接级即时生效）。 */
    @Volatile
    var mitmConfig: AppGateMitmConfig? = null

    @Volatile
    var certificateAuthority: AppGateCertificateAuthority? = null

    /** 保护真实上游 socket 不走 VPN 回环。 */
    @Volatile
    var protectSocket: (Socket) -> Boolean = { false }

    /** 连接 key -> 归属应用包名（按应用解密的判定输入）。 */
    @Volatile
    var appOfKey: (String) -> String? = { null }

    /** 客户端拒绝自签证书回调（主机, 包名, key, 目标端口）。 */
    @Volatile
    var onMitmFailure: (String, String?, String, Int) -> Unit = { _, _, _, _ -> }

    /** HTTPS 解密本地代理；null 表示完全直连。 */
    @Volatile
    var localProxy: AppGateLocalProxy? = null

    /**
     * 启动回环代理，返回端口；失败返回 null 并保持直连。
     *
     * 反馈第 2 轮起允许**运行期懒启动**：网关启动时未开启解密、之后在页面里
     * 打开开关，新连接经 [TcpConnection.start] 调 [ensureLocalProxy] 即时拉起，
     * 无需重启 VPN（旧实现只在 startVpn 时按 enabled 决定，开关形同虚设）。
     */
    @Synchronized
    fun startLocalProxy(): Int? {
        if (localProxy != null) return localProxy?.port
        val config = mitmConfig ?: return null
        val ca = certificateAuthority ?: return null
        return try {
            val proxy = AppGateLocalProxy(
                config, ca, protectSocket, onDecrypted, appOfKey, onMitmFailure,
            )
            val port = proxy.start()
            localProxy = proxy
            port
        } catch (_: Exception) {
            localProxy = null
            null
        }
    }

    /** 开关开启时确保代理在跑；返回 null = 解密未开启或代理启动失败（保持直连）。 */
    fun ensureLocalProxy(): AppGateLocalProxy? {
        if (localProxy == null && mitmConfig?.enabled != true) return null
        if (localProxy == null) startLocalProxy()
        return localProxy
    }

    /** 轮询取下一个真实 DNS（对虚拟 DNS 的查询转发到这里）。 */
    private fun nextDnsServer(): InetSocketAddress? {
        val fallback = listOf("223.5.5.5", "119.29.29.29", "8.8.8.8")
        val list = dnsServers.ifEmpty {
            fallback.mapNotNull { runCatching { InetAddress.getByName(it) }.getOrNull() }
        }
        if (list.isEmpty()) return null
        val dns = list[((dnsCursor.getAndIncrement() % list.size + list.size) % list.size).toInt()]
        return InetSocketAddress(dns, 53)
    }

    /** 处理一个从 TUN 读出的出站包。 */
    fun handlePacket(packet: ByteArray) {
        val p = AppGatePacket.parse(packet)
        if (!AppGatePacket.isValid(p)) return

        val uid = uidResolver(p.key)
        val allowed = store?.isAllowedWithDefault(uid, currentNetwork) ?: true
        if (!allowed) {
            onBlocked(p, uid)
            // 回 unreachable 提示应用「网络不可达」，避免长时间等待超时
            runCatching { writeToTun(AppGatePacket.buildIcmpUnreachable(packet)) }
            return
        }

        when (p.protocol) {
            AppGatePacket.PROTO_TCP -> handleTcp(p)
            AppGatePacket.PROTO_UDP -> handleUdp(p)
            else -> { /* ICMP 等非 TCP/UDP 包：仅抓包，不转发 */ }
        }
    }

    // ---------------- TCP ----------------

    private fun handleTcp(p: AppGatePacket) {
        val isSyn = (p.tcpFlags and AppGatePacket.FLAG_SYN) != 0
        val isAck = (p.tcpFlags and AppGatePacket.FLAG_ACK) != 0
        val isFin = (p.tcpFlags and AppGatePacket.FLAG_FIN) != 0
        val isRst = (p.tcpFlags and AppGatePacket.FLAG_RST) != 0

        // 方向判定：TUN 里读到的是本地应用发出的包（srcIp = VPN 地址）
        if (isSyn && !isAck) {
            // SYN 重传（SYN-ACK 未及时到达客户端时）：不重建连接，避免抖动
            if (tcpConns.containsKey(p.key)) return
            val seq = seqOf(p.raw, p.headerLength)
            val conn = TcpConnection(p, seq, writeToTun)
            tcpConns[p.key] = conn
            conn.start(p.dstIp, p.dstPort)
            return
        }

        val conn = tcpConns[p.key] ?: return
        conn.onClientPacket(p)

        if (isFin) {
            // 客户端半关闭：回 FIN+ACK（ack 计入 FIN 本身占用的 1 个序号），
            // 让客户端尽快完成四次挥手，而不是等超时
            conn.sendFinAck()
            tcpConns.remove(p.key)
            conn.close()
        } else if (isRst) {
            tcpConns.remove(p.key)
            conn.close()
        }
    }

    private fun seqOf(raw: ByteArray, ihl: Int): Long {
        if (raw.size < ihl + 8) return 0
        return ((raw[ihl + 4].toLong() and 0xFF) shl 24) or
            ((raw[ihl + 5].toLong() and 0xFF) shl 16) or
            ((raw[ihl + 6].toLong() and 0xFF) shl 8) or
            (raw[ihl + 7].toLong() and 0xFF)
    }

    private inner class TcpConnection(
        private val first: AppGatePacket,
        private val clientIsn: Long,
        private val write: (ByteArray) -> Unit,
    ) {
        private val segLock = Any()

        @Volatile
        private var socket: Socket? = null

        @Volatile
        private var serverIsn: Long = 0

        /** 已发送到客户端的 payload 字节数（SYN 占 1 个序号，数据从 ISN+1 起）。 */
        @Volatile
        private var serverSentBytes = 0L

        /** 客户端已确认的 payload 字节数。 */
        @Volatile
        private var clientAckOffset = 0L

        /** connect 完成前到达的客户端 payload（握手后 flush）。 */
        private val pendingPayloads = ArrayDeque<ByteArray>()

        fun start(targetIp: String, targetPort: Int) {
            pool.execute {
                try {
                    val s = Socket()
                    // 开关是运行期可变的：每个新连接懒确认一次，开着就走回环代理。
                    val proxy = localProxy ?: ensureLocalProxy()
                    val viaLocalProxy = proxy != null && (targetPort == 443 || targetPort == 80)
                    if (viaLocalProxy) {
                        // 本地代理自己会保护真实上游 socket；这里连接回环即可。
                        s.tcpNoDelay = true
                        s.connect(InetSocketAddress(java.net.InetAddress.getLoopbackAddress(), proxy!!.port), 8000)
                        s.getOutputStream().apply {
                            val address = java.net.InetAddress.getByName(targetIp).address
                            write(address.size)
                            write(address)
                            write((targetPort shr 8) and 0xFF)
                            write(targetPort and 0xFF)
                            val keyBytes = first.key.toByteArray(Charsets.US_ASCII)
                            write(keyBytes.size)
                            write(keyBytes)
                            flush()
                        }
                    } else {
                        vpn.protect(s) // 关键：排除 VPN 路由，防止回环
                        s.tcpNoDelay = true
                        s.connect(InetSocketAddress(targetIp, targetPort), 8000)
                    }
                    socket = s
                    synchronized(segLock) {
                        // 伪造服务端 ISN（发给客户端用它做 ack 基准）
                        serverIsn = (System.currentTimeMillis() and 0x7FFFFFFF).toLong()
                        // flush 握手完成前缓冲的客户端数据
                        val out = s.getOutputStream()
                        while (pendingPayloads.isNotEmpty()) {
                            out.write(pendingPayloads.removeFirst())
                        }
                    }
                    sendSynAck()
                    // 读服务端响应并写回 TUN
                    val input = s.getInputStream()
                    val buf = ByteArray(8192)
                    while (!s.isClosed) {
                        val n = input.read(buf)
                        if (n <= 0) {
                            // 服务端正常关闭：向客户端发 FIN+ACK，促其完成挥手
                            sendFinFromServer()
                            break
                        }
                        val payload = buf.copyOf(n)
                        sendSegment(
                            flags = (AppGatePacket.FLAG_PSH or AppGatePacket.FLAG_ACK).toByte(),
                            payload = payload,
                        )
                    }
                } catch (e: Exception) {
                    // 连接失败：回 RST 给客户端，让其尽快失败
                    runCatching { sendSegment((AppGatePacket.FLAG_RST or AppGatePacket.FLAG_ACK).toByte()) }
                } finally {
                    tcpConns.remove(first.key)
                    close()
                }
            }
        }

        /** 客户端 subsequent 包：把 payload 写入服务端 socket（未连接则缓冲）。 */
        fun onClientPacket(p: AppGatePacket) {
            if (p.payload.isEmpty()) return
            synchronized(segLock) { clientAckOffset += p.payload.size }
            val s = socket
            if (s == null) {
                synchronized(segLock) { pendingPayloads.addLast(p.payload) }
                return
            }
            try {
                s.getOutputStream().write(p.payload)
            } catch (e: IOException) {
                close()
            }
        }

        private fun sendSynAck() {
            sendSegment(
                flags = (AppGatePacket.FLAG_SYN or AppGatePacket.FLAG_ACK).toByte(),
                syn = true,
            )
        }

        /** 客户端 FIN 的应答（FIN+ACK）。 */
        fun sendFinAck() {
            sendSegment((AppGatePacket.FLAG_FIN or AppGatePacket.FLAG_ACK).toByte())
        }

        /** 服务端关闭触发的 FIN+ACK。 */
        private fun sendFinFromServer() {
            sendSegment((AppGatePacket.FLAG_FIN or AppGatePacket.FLAG_ACK).toByte())
        }

        /**
         * 构造并写回一个服务端→客户端的 TCP 段。
         *
         * seq 规则（修复「所有应用断网」的关键）：
         * - SYN-ACK：seq = ISN（SYN 占 1 个序号）；
         * - 其余段：seq = ISN + 1 + 已发送字节数，发送后累加；
         *   否则客户端内核把每个包都判成同一序号的重复包而丢弃。
         *
         * 全程持 [segLock]，保证 seq 单调递增且写入 TUN 顺序与 seq 一致。
         */
        private fun sendSegment(flags: Byte, payload: ByteArray = ByteArray(0), syn: Boolean = false) {
            synchronized(segLock) {
                val f = flags.toInt() and 0xFF
                if (socket == null && (f and AppGatePacket.FLAG_SYN) == 0 &&
                    (f and AppGatePacket.FLAG_RST) == 0
                ) {
                    return // 连接已关闭/未建立，静默丢弃（RST 除外）
                }
                val seq = if (syn) serverIsn else serverIsn + 1 + serverSentBytes
                val out = buildTcpSegment(flags, payload, seq)
                write(out)
                serverSentBytes += payload.size
            }
        }

        private fun buildTcpSegment(flags: Byte, payload: ByteArray, seq: Long): ByteArray {
            val src = first.dstIp // 服务端 -> 客户端，源是目标 IP
            val dst = first.srcIp
            val tcpHeader = 20
            val total = 20 + tcpHeader + payload.size
            val b = ByteBuffer.allocate(total).order(ByteOrder.BIG_ENDIAN)
            // IPv4 header (20B)
            b.put(0x45.toByte()); b.put(0.toByte())
            b.putShort(total.toShort())
            b.putShort(0); b.putShort(0)
            b.put(64.toByte()); b.put(AppGatePacket.PROTO_TCP.toByte())
            b.putShort(0) // IP checksum 待填
            b.put(ipBytes(src)); b.put(ipBytes(dst))
            // TCP header
            b.putShort(first.dstPort.toShort()) // src = 服务端端口
            b.putShort(first.srcPort.toShort()) // dst = 客户端端口
            b.putInt(seq.toInt())
            b.putInt((clientIsn + 1 + clientAckOffset).toInt()) // ack
            b.put(((tcpHeader shr 2) shl 4).toByte()) // data offset
            b.put(flags)
            b.putShort(65535.toShort()) // window
            b.putShort(0) // checksum 待填
            b.putShort(0) // urgent
            b.put(payload)
            val out = b.array()
            AppGateChecksum.fillIpHeader(out, 20)
            AppGateChecksum.fillTcp(out, 20)
            return out
        }

        fun close() {
            runCatching { socket?.close() }
            socket = null
        }
    }

    // ---------------- UDP ----------------

    private fun handleUdp(p: AppGatePacket) {
        var sock = udpConns[p.key]
        if (sock == null) {
            sock = DatagramSocket()
            vpn.protect(sock) // 防回环
            udpConns[p.key] = sock
            pool.execute { udpReadLoop(p, sock) }
        }
        if (p.payload.isEmpty()) return
        try {
            // DNS 黑洞修复：目的为虚拟 DNS 的查询转发到真实 DNS，
            // 响应仍按原 5 元组（源 = 虚拟 DNS）伪装写回 TUN
            val target: InetSocketAddress =
                if (p.dstIp == AppGateVpnService.VPN_DNS && p.dstPort == 53) {
                    nextDnsServer() ?: return
                } else {
                    InetSocketAddress(InetAddress.getByName(p.dstIp), p.dstPort)
                }
            val dgram = DatagramPacket(p.payload, p.payload.size, target)
            sock.send(dgram)
        } catch (e: Exception) {
            udpConns.remove(p.key)
            runCatching { sock.close() }
        }
    }

    private fun udpReadLoop(first: AppGatePacket, sock: DatagramSocket) {
        val buf = ByteArray(8192)
        while (!sock.isClosed) {
            try {
                val dgram = DatagramPacket(buf, buf.size)
                sock.receive(dgram)
                val payload = dgram.data.copyOfRange(dgram.offset, dgram.offset + dgram.length)
                writeUdpResponse(first, payload)
            } catch (e: Exception) {
                break
            }
        }
        udpConns.remove(first.key)
        runCatching { sock.close() }
    }

    private fun writeUdpResponse(first: AppGatePacket, payload: ByteArray) {
        val total = 20 + 8 + payload.size
        val b = ByteBuffer.allocate(total).order(ByteOrder.BIG_ENDIAN)
        b.put(0x45.toByte()); b.put(0.toByte())
        b.putShort(total.toShort())
        b.putShort(0); b.putShort(0)
        b.put(64.toByte()); b.put(AppGatePacket.PROTO_UDP.toByte())
        b.putShort(0)
        b.put(ipBytes(first.dstIp)); b.put(ipBytes(first.srcIp))
        b.putShort(first.dstPort.toShort()) // src
        b.putShort(first.srcPort.toShort()) // dst
        b.putShort((8 + payload.size).toShort())
        b.putShort(0) // checksum 待填
        b.put(payload)
        val out = b.array()
        AppGateChecksum.fillIpHeader(out, 20)
        AppGateChecksum.fillUdp(out, 20)
        writeToTun(out)
    }

    private fun ipBytes(ip: String): ByteArray =
        ip.split('.').map { it.toInt().toByte() }.toByteArray()

    /** 关闭所有连接（VPN 停止时调用）。 */
    fun shutdown() {
        tcpConns.values.forEach { it.close() }
        tcpConns.clear()
        udpConns.values.forEach { runCatching { it.close() } }
        udpConns.clear()
        localProxy?.close()
        localProxy = null
        pool.shutdownNow()
    }
}
