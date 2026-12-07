package io.github.xiaodouzi.fr.native.appgate

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.Locale

/** 已解密的 HTTP 消息；仅保留受限的头部与正文，避免无限占用内存。 */
data class AppGateDecryptedMessage(
    val host: String,
    val port: Int,
    val request: Boolean,
    val startLine: String,
    val method: String,
    val path: String,
    val statusCode: Int,
    val headers: Map<String, String>,
    val body: String,
    val bytes: Int,
    val truncated: Boolean,
)

/**
 * 流式 HTTP/1.x 读写：逐字节转发原始报文，同时截取头部与正文用于展示。
 * 不缓冲整个响应，支持 Content-Length、chunked、HEAD/204/304 与连接关闭。
 */
object AppGateHttpStream {
    const val MAX_CAPTURE_BYTES = 64 * 1024
    private const val MAX_HEADER_BYTES = 64 * 1024
    private const val COPY_BUFFER = 8192

    /**
     * 明文导出上限（字符）。EventChannel 订阅时会补发 recent(100)，不设上限时
     * 最坏情况一次推百条 ×128KB，首帧明显卡顿；32K 字符足够完整展示典型 JSON。
     */
    const val MAX_PLAINTEXT_CHARS = 32 * 1024

    /** 正文在捕获阶段被截断时的尾部标记（与 Flutter 侧解析约定一致）。 */
    const val TRUNCATED_BODY_MARKER = "\n…（正文超过 64KB 已截断）"

    /** 导出超长时追加的标记。 */
    const val TRUNCATED_EXPORT_MARKER = "\n…（超出部分已截断）"

    /**
     * 把解密消息组装成可读明文块：请求/状态行 + 头部 + 空行 + 正文。
     *
     * 纯函数（无 Android 依赖）以便单测；Flutter 侧按同约定解析分区展示。
     * 头部键已由 [parseHeaders] 小写化，此处保持原样不再加工。
     */
    fun toPlainText(m: AppGateDecryptedMessage): String {
        val sb = StringBuilder(m.startLine)
        for ((k, v) in m.headers) sb.append("\n").append(k).append(": ").append(v)
        sb.append("\n\n")
        sb.append(m.body)
        if (m.truncated) sb.append(TRUNCATED_BODY_MARKER)
        if (sb.length > MAX_PLAINTEXT_CHARS) {
            sb.setLength(MAX_PLAINTEXT_CHARS)
            sb.append(TRUNCATED_EXPORT_MARKER)
        }
        return sb.toString()
    }

    fun exchange(
        input: InputStream,
        output: OutputStream,
        host: String,
        port: Int,
        request: Boolean,
        onMessage: (AppGateDecryptedMessage) -> Unit,
    ): Boolean {
        val read = readHeaders(input, output, request) ?: return false
        if (!request && (read.startLine.startsWith("HTTP/1.1 100 ") || read.statusCode == 100)) {
            return exchange(input, output, host, port, request, onMessage)
        }
        val headers = parseHeaders(read.headerLines)
        val noBody = !request && (read.method == "HEAD" || read.statusCode in setOf(204, 304))
        val contentLength = headers["content-length"]?.toLongOrNull()
        val chunked = headers["transfer-encoding"]?.contains("chunked", ignoreCase = true) == true
        val body = ByteArrayOutputStream()
        var bytes = 0
        var truncated = false
        when {
            noBody -> Unit
            chunked -> copyChunked(input, output, body) { bytes += it }
            contentLength != null -> {
                if (contentLength !in 0..MAX_HTTP_BODY_BYTES) return false
                copyExactly(input, output, contentLength, body) { bytes += it }
            }
            request -> Unit // 无长度标识的请求没有正文
            else -> copyUntilEof(input, output, body) { bytes += it }
        }
        if (body.size() > MAX_CAPTURE_BYTES) {
            truncated = true
            val kept = body.toByteArray().copyOf(MAX_CAPTURE_BYTES)
            body.reset()
            body.write(kept)
        }
        onMessage(
            AppGateDecryptedMessage(
                host = host,
                port = port,
                request = request,
                startLine = read.startLine,
                method = if (request) read.method else read.method.ifEmpty { "HEAD" },
                path = if (request) read.path else "",
                statusCode = read.statusCode,
                headers = headers,
                body = body.toString(Charsets.UTF_8),
                bytes = bytes,
                truncated = truncated,
            ),
        )
        val connectionClose = headers["connection"]?.contains("close", ignoreCase = true) == true ||
            (!request && read.startLine.startsWith("HTTP/1.0") && headers["connection"] != "keep-alive")
        return !connectionClose
    }

    private data class Head(
        val startLine: String,
        val headerLines: List<String>,
        val method: String,
        val path: String,
        val statusCode: Int,
    )

    private fun readHeaders(input: InputStream, output: OutputStream, request: Boolean): Head? {
        val raw = ByteArrayOutputStream()
        var state = 0
        var matched = 0
        val marker = "\r\n\r\n".toByteArray()
        while (raw.size() <= MAX_HEADER_BYTES) {
            val value = input.read()
            if (value < 0) return null
            raw.write(value)
            output.write(value)
            if (value == marker[matched].toInt()) {
                matched++
                if (matched == marker.size) {
                    val text = raw.toString("ISO-8859-1")
                    val lines = text.substringBefore("\r\n\r\n").split("\r\n")
                    val start = lines.firstOrNull() ?: return null
                    val parts = start.split(' ')
                    return if (request) {
                        if (parts.size < 2 || parts[0].isEmpty()) return null
                        Head(start, lines.drop(1), parts[0], parts[1], 0)
                    } else {
                        if (parts.size < 2 || !start.startsWith("HTTP/")) return null
                        Head(start, lines.drop(1), parts.getOrNull(1).orEmpty(), "", parts.getOrNull(1)?.toIntOrNull() ?: -1)
                    }
                }
            } else {
                matched = if (value == marker[0].toInt()) 1 else 0
            }
        }
        throw IOException("HTTP 头部超过 $MAX_HEADER_BYTES 字节")
    }

    private fun parseHeaders(lines: List<String>): Map<String, String> {
        val result = LinkedHashMap<String, String>()
        for (line in lines) {
            val colon = line.indexOf(':')
            if (colon <= 0) continue
            val key = line.substring(0, colon).trim().lowercase(Locale.ROOT)
            val value = line.substring(colon + 1).trim()
            // 重复的长度相关头是请求走私的经典向量；宁可拒绝解析也不猜正文。
            if (key == "content-length" || key == "transfer-encoding") {
                if (result.containsKey(key) && !result[key].equals(value, true)) {
                    throw IllegalArgumentException("HTTP $key 头重复且不一致")
                }
            }
            result[key] = value
        }
        return result
    }

    private fun copyExactly(
        input: InputStream,
        output: OutputStream,
        length: Long,
        body: ByteArrayOutputStream,
        onBytes: (Int) -> Unit,
    ) {
        val buffer = ByteArray(COPY_BUFFER)
        var remaining = length
        while (remaining > 0) {
            val wanted = remaining.coerceAtMost(buffer.size.toLong()).toInt()
            val n = input.read(buffer, 0, wanted)
            if (n < 0) throw IOException("HTTP 正文被提前关闭")
            output.write(buffer, 0, n)
            body.write(buffer, 0, n.coerceAtMost((MAX_CAPTURE_BYTES - body.size()).coerceAtLeast(0)))
            onBytes(n)
            remaining -= n
        }
    }

    private fun copyUntilEof(
        input: InputStream,
        output: OutputStream,
        body: ByteArrayOutputStream,
        onBytes: (Int) -> Unit,
    ) {
        val buffer = ByteArray(COPY_BUFFER)
        while (true) {
            val n = input.read(buffer)
            if (n < 0) return
            output.write(buffer, 0, n)
            body.write(buffer, 0, n.coerceAtMost((MAX_CAPTURE_BYTES - body.size()).coerceAtLeast(0)))
            onBytes(n)
        }
    }

    private fun copyChunked(
        input: InputStream,
        output: OutputStream,
        body: ByteArrayOutputStream,
        onBytes: (Int) -> Unit,
    ) {
        while (true) {
            val line = readLine(input, output, 1024) ?: throw IOException("chunk 长度行缺失")
            val size = line.substringBefore(';').trim().toLong(16)
            if (size < 0 || size > MAX_HTTP_BODY_BYTES) throw IOException("无效 chunk 长度")
            if (size == 0L) {
                //  trailers：逐行透传，空行结束。
                while (true) {
                    val trailer = readLine(input, output, MAX_HEADER_BYTES) ?: throw IOException("trailer 缺失")
                    if (trailer.isEmpty()) break
                }
                return
            }
            copyExactly(input, output, size, body, onBytes)
            val cr = input.read()
            val lf = input.read()
            if (cr != '\r'.code || lf != '\n'.code) throw IOException("chunk 结尾无效")
            output.write(cr)
            output.write(lf)
        }
    }

    private fun readLine(input: InputStream, output: OutputStream, limit: Int): String? {
        val line = ByteArrayOutputStream()
        while (line.size() <= limit) {
            val value = input.read()
            if (value < 0) return null
            output.write(value)
            if (value == '\n'.code) {
                val text = line.toString("ISO-8859-1")
                return text.removeSuffix("\n").removeSuffix("\r")
            }
            line.write(value)
        }
        throw IOException("HTTP 行过长")
    }

    private const val MAX_HTTP_BODY_BYTES = 64L * 1024 * 1024
}
