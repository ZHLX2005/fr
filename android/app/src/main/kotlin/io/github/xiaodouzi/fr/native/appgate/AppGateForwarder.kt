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
 * 局限（demo 级别，已明确标注）：
 * - 仅支持 IPv4 TCP/UDP；ICMP 直接回不可达。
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
    private val udpLastActive = ConcurrentHashMap<String, Long>()
    private val portSeed = AtomicLong(40000)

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

    /** 处理一个从 TUN 读出的出站包。 */
    fun handlePacket(packet: ByteArray) {
        val p = AppGatePacket.parse(packet)
        if (!AppGatePacket.isValid(p)) return

        val uid = uidResolver(p.key)
        val allowed = store?.isAllowedWithDefault(uid, currentNetwork) ?: true
        if (!allowed) {
            onBlocked(p, uid)
            // 回unreachable 提示应用「网络不可达」，避免长时间等待超时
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
            // 新连接：解析原始 IP 头里的 seq
            val seq = seqOf(p.raw, p.headerLength)
            val conn = TcpConnection(p, seq, writeToTun)
            tcpConns[p.key] = conn
            conn.start(p.dstIp, p.dstPort)
            return
        }

        val conn = tcpConns[p.key] ?: return
        conn.onClientPacket(p)

        if (isFin || isRst) {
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
        @Volatile
        private var socket: Socket? = null

        @Volatile
        private var serverIsn: Long = 0

        private val ackLock = Any()

        @Volatile
        private var clientAckOffset = 0L

        fun start(targetIp: String, targetPort: Int) {
            pool.execute {
                try {
                    val s = Socket()
                    vpn.protect(s) // 关键：排除 VPN 路由，防止回环
                    s.connect(InetSocketAddress(targetIp, targetPort), 8000)
                    s.tcpNoDelay = true
                    socket = s
                    // 伪造服务端 ISN（发给客户端用它做 ack 基准）
                    serverIsn = (System.currentTimeMillis() and 0x7FFFFFFF).toLong()
                    sendSynAck()
                    // 读服务端响应并写回 TUN
                    val input = s.getInputStream()
                    val buf = ByteArray(8192)
                    while (!s.isClosed) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        val payload = buf.copyOf(n)
                        write(toClientPacket(payload, payload.size))
                    }
                } catch (e: Exception) {
                    // 连接失败：回 RST 给客户端，让其尽快失败
                    runCatching { write(buildRst()) }
                } finally {
                    close()
                }
            }
        }

        /** 客户端 subsequent 包：把 payload 写入服务端 socket。 */
        fun onClientPacket(p: AppGatePacket) {
            if (p.payload.isEmpty()) return
            synchronized(ackLock) { clientAckOffset += p.payload.size }
            try {
                socket?.getOutputStream()?.write(p.payload)
            } catch (e: IOException) {
                close()
            }
        }

        private fun sendSynAck() {
            val out = buildTcpSegment(flags = (AppGatePacket.FLAG_SYN or AppGatePacket.FLAG_ACK).toByte())
            write(out)
        }

        /** 把服务端数据封装为发往客户端的 TCP PSH+ACK 包。 */
        private fun toClientPacket(payload: ByteArray, len: Int): ByteArray =
            buildTcpSegment(
                flags = (AppGatePacket.FLAG_PSH or AppGatePacket.FLAG_ACK).toByte(),
                payload = payload,
            )

        fun buildRst(): ByteArray {
            val out = buildTcpSegment(flags = (AppGatePacket.FLAG_RST or AppGatePacket.FLAG_ACK).toByte())
            return out
        }

        private fun buildTcpSegment(flags: Byte, payload: ByteArray = ByteArray(0)): ByteArray {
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
            b.putInt((serverIsn).toInt()) // seq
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
        udpLastActive[p.key] = System.currentTimeMillis()
        if (p.payload.isEmpty()) return
        try {
            val dgram = DatagramPacket(
                p.payload, p.payload.size,
                InetAddress.getByName(p.dstIp), p.dstPort,
            )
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
        pool.shutdownNow()
    }
}
