package io.github.xiaodouzi.fr.native.appgate

import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.PushbackInputStream

/** TLS ClientHello 的只读窥探结果；字节原样回推，不参与真实握手。 */
data class AppGateTlsPeekResult(
    val consumed: ByteArray,
    val host: String?,
    val isTls: Boolean,
)

/**
 * 从流中窥探 SNI，支持 ClientHello 跨多条 TLS record 的情况。
 *
 * 只用于选择证书和决定是否 MITM；窥探结束后把全部已读字节 unread 回同一个流，
 * 因此调用方必须以容量不小于 [MAX_PEEK_BYTES] 的 PushbackInputStream 传入。
 * 无法识别、截断或非 TLS 流量一律返回 host=null，由调用方走原始隧道。
 */
object AppGateTlsPeek {
    /** 窥探上限；同时决定调用方 PushbackInputStream 的最小缓冲容量。 */
    const val MAX_PEEK_BYTES = 64 * 1024

    private const val TLS_HANDSHAKE = 0x16
    private const val MAX_RECORD_BYTES = 18432
    private const val HEADER_BYTES = 5

    fun read(input: PushbackInputStream): AppGateTlsPeekResult {
        val all = ByteArrayOutputStream()
        val hello = ByteArrayOutputStream()
        var expectedHandshake = -1
        var host: String? = null
        var isTls = false
        try {
            while (all.size() + HEADER_BYTES <= MAX_PEEK_BYTES) {
                val headerStart = all.size()
                if (!readInto(input, all, HEADER_BYTES)) break
                val header = all.toByteArray()
                val type = header[headerStart].toInt() and 0xFF
                if (type != TLS_HANDSHAKE) break
                val length = ((header[headerStart + 3].toInt() and 0xFF) shl 8) or
                    (header[headerStart + 4].toInt() and 0xFF)
                if (length == 0 || length > MAX_RECORD_BYTES ||
                    all.size() + length > MAX_PEEK_BYTES
                ) {
                    break
                }
                val bodyStart = all.size()
                if (!readInto(input, all, length)) break
                isTls = true
                val body = all.toByteArray()
                hello.write(body, bodyStart, length)
                val bytes = hello.toByteArray()
                if (bytes.size >= 4) {
                    val handshakeLength = ((bytes[1].toInt() and 0xFF) shl 16) or
                        ((bytes[2].toInt() and 0xFF) shl 8) or (bytes[3].toInt() and 0xFF)
                    if (expectedHandshake < 0) expectedHandshake = handshakeLength + 4
                    if (expectedHandshake <= MAX_PEEK_BYTES && bytes.size >= expectedHandshake) {
                        host = parseClientHello(bytes.copyOfRange(0, expectedHandshake))
                        break
                    }
                }
            }
        } catch (_: Exception) {
            // 窥探失败不破坏字节流：已读内容必须回推，交由 TLS 握手或原始隧道处理。
        }
        val consumed = all.toByteArray()
        pushBack(input, consumed)
        return AppGateTlsPeekResult(consumed, host, isTls)
    }

    private fun pushBack(input: PushbackInputStream, consumed: ByteArray) {
        // 逆序 unread 保证流中顺序与原报文一致；容量不足属于调用方契约违反。
        for (index in consumed.indices.reversed()) {
            input.unread(consumed[index].toInt())
        }
    }

    /** 读取 length 字节追加进 target；不足时把已读部分也写入并返回 false。 */
    private fun readInto(input: InputStream, target: ByteArrayOutputStream, length: Int): Boolean {
        val buffer = ByteArray(length)
        var offset = 0
        while (offset < length) {
            val n = input.read(buffer, offset, length - offset)
            if (n < 0) {
                target.write(buffer, 0, offset)
                return false
            }
            offset += n
        }
        target.write(buffer, 0, length)
        return true
    }

    /** 严格解析 ClientHello，任何长度/边界异常返回 null。 */
    fun parseClientHello(bytes: ByteArray): String? {
        if (bytes.size < 43) return null
        if ((bytes[0].toInt() and 0xFF) != 0x01) return null // ClientHello
        var off = 4 + 2 + 32
        fun u8(): Int? = bytes.getOrNull(off)?.toInt()?.and(0xFF)?.also { off++ }
        fun u16(): Int? {
            if (off + 2 > bytes.size) return null
            val value = ((bytes[off].toInt() and 0xFF) shl 8) or (bytes[off + 1].toInt() and 0xFF)
            off += 2
            return value
        }
        fun skip(length: Int): Boolean {
            if (length < 0 || off + length > bytes.size) return false
            off += length
            return true
        }
        val sessionLength = u8() ?: return null
        if (!skip(sessionLength)) return null
        val cipherLength = u16() ?: return null
        if (cipherLength % 2 != 0 || !skip(cipherLength)) return null
        val compressionLength = u8() ?: return null
        if (!skip(compressionLength)) return null
        val extensionLength = u16() ?: return null
        val end = off + extensionLength
        if (end > bytes.size) return null
        while (off + 4 <= end) {
            val type = u16() ?: return null
            val length = u16() ?: return null
            val extensionEnd = off + length
            if (extensionEnd > end) return null
            if (type == 0) { // server_name
                if (length < 5) return null
                val listLength = u16() ?: return null
                if (listLength + 2 != length) return null
                val nameType = u8() ?: return null
                val nameLength = u16() ?: return null
                if (nameType != 0 || nameLength <= 0 || off + nameLength > extensionEnd) return null
                val name = String(bytes, off, nameLength, Charsets.US_ASCII)
                if (!isValidHostname(name)) return null
                return name.lowercase().removeSuffix(".")
            }
            off = extensionEnd
        }
        return null
    }

    fun isValidHostname(host: String): Boolean {
        if (host.isEmpty() || host.length > 253 || host.endsWith(".")) return false
        if (host.matches(Regex("[0-9a-fA-F:.]+"))) return true
        return host.split('.').all { label ->
            label.isNotEmpty() && label.length <= 63 &&
                label.first().isLetterOrDigit() && label.last().isLetterOrDigit() &&
                label.all { it.isLetterOrDigit() || it == '-' }
        }
    }
}
