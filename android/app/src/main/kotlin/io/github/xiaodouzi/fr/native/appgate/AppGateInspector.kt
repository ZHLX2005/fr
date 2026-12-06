package io.github.xiaodouzi.fr.native.appgate

import java.nio.charset.StandardCharsets

/**
 * Payload 协议识别器。
 *
 * 对抓取到的传输层 payload 做轻量解析，产出人类可读摘要；
 * 完整 payload 的原始字节始终经 [toHex] 保留。
 * 参考 PCAPdroid 的「SNI / DNS / HTTP URL 提取」思路，这里用纯 Kotlin 实现轻量版。
 */
object AppGateInspector {

    /** 十六进制展示（保留原始二进制，limit 控制长度）。 */
    fun toHex(bytes: ByteArray, limit: Int = 512): String {
        if (bytes.isEmpty()) return ""
        val n = bytes.size.coerceAtMost(limit)
        val sb = StringBuilder(n * 3)
        for (i in 0 until n) {
            val v = bytes[i].toInt() and 0xFF
            sb.append(HEX[v shr 4]).append(HEX[v and 0x0F])
            if (i % 2 == 1) sb.append(' ')
        }
        if (bytes.size > n) sb.append(" …(+${bytes.size - n}B)")
        return sb.toString().trimEnd()
    }

    /**
     * 生成协议摘要。
     *
     * @param payload 传输层 payload
     * @param srcPort 源端口
     * @param dstPort 目的端口
     * @param protocol TCP / UDP
     */
    fun summarize(payload: ByteArray, srcPort: Int, dstPort: Int, protocol: Int): String {
        if (payload.isEmpty()) return "$protocol · 空载荷"
        return when {
            protocol == AppGatePacket.PROTO_UDP && (dstPort == 53 || srcPort == 53) ->
                parseDns(payload) ?: "DNS · 二进制报文"
            protocol == AppGatePacket.PROTO_TCP && dstPort == 443 ->
                parseTlsSni(payload)?.let { "TLS · SNI=$it" } ?: "TLS · 加密载荷"
            protocol == AppGatePacket.PROTO_TCP && (dstPort == 80 || srcPort == 80) ->
                parseHttp(payload) ?: "HTTP · 二进制载荷"
            else -> "$protocol · ${payload.size}B payload"
        }
    }

    /** DNS 查询：QNAME 位于 header(12B) 之后，label 序列以 0 结尾。 */
    private fun parseDns(payload: ByteArray): String? {
        if (payload.size < 13) return null
        var off = 12
        val sb = StringBuilder()
        var guard = 0
        while (off < payload.size && guard++ < 64) {
            val len = payload[off].toInt() and 0xFF
            if (len == 0) break
            if (len > 63 || off + 1 + len > payload.size) return null
            if (sb.isNotEmpty()) sb.append('.')
            sb.append(String(payload, off + 1, len, StandardCharsets.UTF_8))
            off += 1 + len
        }
        if (sb.isEmpty()) return null
        // 读取 QTYPE（A=1, AAAA=28）
        val qtype = if (off + 3 <= payload.size) {
            ((payload[off + 1].toInt() and 0xFF) shl 8) or (payload[off + 2].toInt() and 0xFF)
        } else 0
        val typeName = when (qtype) { 1 -> "A"; 28 -> "AAAA"; 5 -> "CNAME"; else -> "TYPE$qtype" }
        return "DNS · $typeName $sb"
    }

    /** TLS ClientHello：从 record 中提取 SNI extension (0x0000)。 */
    private fun parseTlsSni(payload: ByteArray): String? {
        // 最小 ClientHello 长度
        if (payload.size < 43) return null
        if ((payload[0].toInt() and 0xFF) != 0x16) return null // handshake record
        // 记录头 5B + handshake 头 4B + version 2B + random 32B = 43
        var off = 43
        if (off >= payload.size) return null
        val sessionLen = payload[off].toInt() and 0xFF
        off += 1 + sessionLen
        if (off + 2 > payload.size) return null
        val cipherLen = ((payload[off].toInt() and 0xFF) shl 8) or (payload[off + 1].toInt() and 0xFF)
        off += 2 + cipherLen
        if (off + 1 > payload.size) return null
        val compLen = payload[off].toInt() and 0xFF
        off += 1 + compLen
        if (off + 2 > payload.size) return null
        val extLen = ((payload[off].toInt() and 0xFF) shl 8) or (payload[off + 1].toInt() and 0xFF)
        off += 2
        val end = (off + extLen).coerceAtMost(payload.size)
        while (off + 4 <= end) {
            val type = ((payload[off].toInt() and 0xFF) shl 8) or (payload[off + 1].toInt() and 0xFF)
            val len = ((payload[off + 2].toInt() and 0xFF) shl 8) or (payload[off + 3].toInt() and 0xFF)
            off += 4
            if (type == 0x0000 && len >= 5 && off + len <= payload.size) {
                // SNI: list_len(2) + name_type(1) + name_len(2) + name
                val nameLen = ((payload[off + 3].toInt() and 0xFF) shl 8) or (payload[off + 4].toInt() and 0xFF)
                val s = String(payload, off + 5, nameLen.coerceAtMost(len - 5), StandardCharsets.UTF_8)
                if (s.isNotEmpty()) return s
            }
            off += len
        }
        return null
    }

    /** HTTP 请求行 / 响应行。 */
    private fun parseHttp(payload: ByteArray): String? {
        val head = String(payload, 0, payload.size.coerceAtMost(512), StandardCharsets.ISO_8859_1)
        val firstLine = head.substringBefore('\r').substringBefore('\n').trim()
        if (firstLine.isEmpty()) return null
        if (firstLine.startsWith("GET ") || firstLine.startsWith("POST ") ||
            firstLine.startsWith("PUT ") || firstLine.startsWith("DELETE ") ||
            firstLine.startsWith("HEAD ") || firstLine.startsWith("OPTIONS ") ||
            firstLine.startsWith("PATCH ")
        ) {
            return "HTTP · $firstLine"
        }
        if (firstLine.startsWith("HTTP/")) return "HTTP · $firstLine"
        return null
    }

    private val HEX = "0123456789ABCDEF".toCharArray()
}
