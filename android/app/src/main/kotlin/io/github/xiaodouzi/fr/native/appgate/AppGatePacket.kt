package io.github.xiaodouzi.fr.native.appgate

import java.net.InetAddress
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * APPGate 原始 IP 包解析器。
 *
 * VpnService 的 TUN 文件描述符读出的是完整 IPv4 报文（网络字节序）。
 * 本类只做「只读解析」：拆出 IP 头 / TCP 或 UDP 头 / payload，供抓包展示与
 * 转发决策使用。写回 TUN 的响应包由 [buildTcpResponse] / [buildUdpResponse] 构造。
 *
 * 设计参考：PCAPdroid 的 zdtun 5-tuple 模型、Android-VpnService-Demo 的
 * PacketParser（见 fr 参考仓库绑定记录）。这里用纯 Kotlin 实现，避免引入
 * native/JNI 依赖，保证 demo 可直接编译运行。
 */
class AppGatePacket private constructor(
    val raw: ByteArray,
    val version: Int,
    val protocol: Int,
    val srcIp: String,
    val dstIp: String,
    val srcPort: Int,
    val dstPort: Int,
    val tcpFlags: Int,
    val payload: ByteArray,
    val headerLength: Int,
) {
    companion object {
        const val PROTO_TCP = 6
        const val PROTO_UDP = 17
        const val PROTO_ICMP = 1

        const val FLAG_FIN = 0x01
        const val FLAG_SYN = 0x02
        const val FLAG_RST = 0x04
        const val FLAG_PSH = 0x08
        const val FLAG_ACK = 0x10

        /** IHL 为 0 表示解析失败（非 IPv4 / 截断包）。 */
        private val INVALID = AppGatePacket(
            ByteArray(0), 0, 0, "", "", 0, 0, 0, ByteArray(0), 0,
        )

        fun isValid(p: AppGatePacket) = p.headerLength > 0

        /**
         * 解析一个 IPv4 报文。失败返回 [INVALID]（headerLength == 0）。
         */
        fun parse(packet: ByteArray): AppGatePacket {
            if (packet.size < 20) return INVALID
            val version = (packet[0].toInt() shr 4) and 0x0F
            if (version != 4) return INVALID // 暂不处理 IPv6，抓包仍保留原始字节

            val ihl = ((packet[0].toInt() and 0x0F) * 4).coerceAtLeast(20)
            if (packet.size < ihl) return INVALID
            val protocol = packet[9].toInt() and 0xFF
            val srcIp = ipv4(packet, 12)
            val dstIp = ipv4(packet, 16)

            var srcPort = 0
            var dstPort = 0
            var flags = 0
            var payloadStart = ihl

            when (protocol) {
                PROTO_TCP -> {
                    if (packet.size < ihl + 20) return INVALID
                    srcPort = u16(packet, ihl)
                    dstPort = u16(packet, ihl + 2)
                    flags = packet[ihl + 13].toInt() and 0xFF
                    val dataOffset = (((packet[ihl + 12].toInt() and 0xFF) shr 4) * 4)
                        .coerceAtLeast(20)
                    payloadStart = ihl + dataOffset
                }
                PROTO_UDP -> {
                    if (packet.size < ihl + 8) return INVALID
                    srcPort = u16(packet, ihl)
                    dstPort = u16(packet, ihl + 2)
                    payloadStart = ihl + 8
                }
                PROTO_ICMP -> {
                    // ICMP 无端口，payloadStart = ihl
                }
            }

            val payload = if (payloadStart <= packet.size) {
                packet.copyOfRange(payloadStart, packet.size)
            } else {
                ByteArray(0)
            }

            return AppGatePacket(
                raw = packet,
                version = version,
                protocol = protocol,
                srcIp = srcIp,
                dstIp = dstIp,
                srcPort = srcPort,
                dstPort = dstPort,
                tcpFlags = flags,
                payload = payload,
                headerLength = ihl,
            )
        }

        private fun u16(b: ByteArray, off: Int): Int =
            ((b[off].toInt() and 0xFF) shl 8) or (b[off + 1].toInt() and 0xFF)

        private fun ipv4(b: ByteArray, off: Int): String =
            "${b[off].toInt() and 0xFF}.${b[off + 1].toInt() and 0xFF}." +
                "${b[off + 2].toInt() and 0xFF}.${b[off + 3].toInt() and 0xFF}"

        /** 构造 ICMP 目标不可达（端口不可达），用于拦截时通知连接方。 */
        fun buildIcmpUnreachable(srcPacket: ByteArray): ByteArray {
            if (srcPacket.size < 20) return ByteArray(0)
            val innerLen = (srcPacket.size - 20).coerceAtMost(8)
            val totalLen = 20 + 8 + innerLen
            val out = ByteBuffer.allocate(totalLen).order(ByteOrder.BIG_ENDIAN)
            // IP 头
            out.put(0x45.toByte()) // v4 + IHL 5
            out.put(0x00.toByte()) // TOS
            out.putShort(totalLen.toShort())
            out.putShort(0) // ID
            out.putShort(0) // flags / offset
            out.put(64.toByte()) // TTL
            out.put(PROTO_ICMP.toByte())
            out.putShort(0) // checksum 由内核/对端忽略，简化置 0
            // 源/目的互换
            out.put(srcPacket, 16, 4)
            out.put(srcPacket, 12, 4)
            // ICMP：type=3 destination unreachable, code=3 port unreachable
            out.put(3.toByte())
            out.put(3.toByte())
            out.putShort(0) // checksum 由 fillIcmp 回填
            out.putInt(0) // unused
            out.put(srcPacket, 20, innerLen) // 原始 IP 头 + 8 字节
            val result = out.array()
            AppGateChecksum.fillIpHeader(result, 20)
            AppGateChecksum.fillIcmp(result, 20)
            return result
        }

        /** TCP 校验和（伪首部 + TCP 段），用于构造响应包。 */
        fun tcpChecksum(
            srcIp: ByteArray, dstIp: ByteArray, tcpSegment: ByteArray,
        ): Int {
            val buf = ByteBuffer.allocate(12 + tcpSegment.size + (tcpSegment.size % 2))
                .order(ByteOrder.BIG_ENDIAN)
            buf.put(srcIp, 0, 4)
            buf.put(dstIp, 0, 4)
            buf.put(0.toByte())
            buf.put(PROTO_TCP.toByte())
            buf.putShort(tcpSegment.size.toShort())
            buf.put(tcpSegment)
            if (tcpSegment.size % 2 == 1) buf.put(0.toByte())
            var sum = 0L
            val arr = buf.array()
            var i = 0
            while (i < arr.size) {
                sum += (((arr[i].toInt() and 0xFF) shl 8) or (arr[i + 1].toInt() and 0xFF))
                i += 2
            }
            while ((sum shr 16) != 0L) sum = (sum and 0xFFFF) + (sum shr 16)
            return (sum.inv() and 0xFFFF).toInt()
        }
    }

    /** 5 元组标识，用于连接 / 会话映射。 */
    val key: String get() = "$protocol:$srcIp:$srcPort>$dstIp:$dstPort"

    /** 协议可读名。 */
    val protocolName: String
        get() = when (protocol) {
            PROTO_TCP -> "TCP"
            PROTO_UDP -> "UDP"
            PROTO_ICMP -> "ICMP"
            else -> "IP-$protocol"
        }
}
