package io.github.xiaodouzi.fr.native.appgate

import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.InputStream
import java.io.PushbackInputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import javax.net.ssl.SSLSocket

/**
 * 回环地址上的单连接 TLS 终结器。
 *
 * 不实现完整 HTTP 代理协议，只接受 APPGate 自己的 TCP 转发连接；因此无需监听
 * 0.0.0.0，也不暴露给设备上的其他应用。协议栈保持为：
 * TUN → 本地回环 TCP → CONNECT + 上游 TLS → 本地服务端 TLS → 双向 HTTP 流。
 */
class AppGateLocalProxy(
    private val config: AppGateMitmConfig,
    private val ca: AppGateCertificateAuthority,
    private val protect: (Socket) -> Boolean,
    private val onMessage: (AppGateDecryptedMessage, String) -> Unit,
    /** 连接 5 元组 key -> 归属应用包名（uid 解析失败返回 null）；用于按应用解密。 */
    private val appOfKey: (String) -> String? = { null },
    /** 客户端拒绝自签证书时回调（主机, 包名, key, 目标端口），供上层上报一条抓包记录。 */
    private val onMitmFailure: (String, String?, String, Int) -> Unit = { _, _, _, _ -> },
) : Closeable {
    private val running = AtomicBoolean(false)
    private val sockets = CopyOnWriteArrayList<Socket>()
    // 进程级共享失败缓存：跨 VPN 重启存活，Channel 侧可复位。
    private val failures = AppGateMitmFailureCache.shared
    private val pool = Executors.newCachedThreadPool { runnable ->
        Thread(runnable, "appgate-mitm").apply { isDaemon = true }
    }
    private var server: ServerSocket? = null
    private var acceptThread: Thread? = null

    @Volatile
    var port: Int = 0
        private set

    @Synchronized
    fun start(): Int {
        if (running.get()) return port
        val listener = ServerSocket().apply {
            reuseAddress = true
            bind(InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 64)
        }
        server = listener
        port = listener.localPort
        running.set(true)
        acceptThread = Thread({ acceptLoop(listener) }, "appgate-mitm-accept").apply { start() }
        return port
    }

    private fun acceptLoop(listener: ServerSocket) {
        while (running.get()) {
            val client = try {
                listener.accept()
            } catch (_: Exception) {
                if (running.get()) continue else break
            }
            track(client)
            pool.execute {
                try {
                    client.soTimeout = CONNECT_AND_HANDSHAKE_TIMEOUT_MS
                    handle(client)
                } catch (_: Exception) {
                    // 单连接失败不影响其他连接；关闭后转发器会向应用回 RST。
                } finally {
                    untrack(client)
                    runCatching { client.close() }
                }
            }
        }
    }

    private fun handle(client: Socket) {
        val target = readTarget(client.getInputStream())
        // 容量必须覆盖 TLS 窥探上限，否则窥探后的字节回推会抛异常。
        val input = PushbackInputStream(client.getInputStream(), AppGateTlsPeek.MAX_PEEK_BYTES)
        val output = client.getOutputStream()
        if (target.port == 80) {
            // 明文 HTTP 解析同样只在开关开启时进行：关闭解密后代理可能因懒启动
            // 仍在运行，不能继续替用户解析全部应用的明文流量。
            if (config.enabled) {
                plaintextHttp(input, output, target.host, target.port, target.key)
            } else {
                relay(input, output, target)
            }
            return
        }
        val packageName = appOfKey(target.key)
        val peek = AppGateTlsPeek.read(input)
        // 无 SNI 的直连 IP TLS：只有当连接归属「目标应用」时才按 IP 终结，
        // 其余情况没有主机名可匹配，保持原始透传。
        val host = peek.host
            ?: target.host.takeIf { peek.isTls && config.shouldInterceptApp(packageName) }
        val failureKey = host?.let { AppGateMitmFailureCache.keyOf(it, packageName) }
        val decryptable = peek.isTls && host != null &&
            (failureKey == null || !failures.isFailed(failureKey)) &&
            config.shouldIntercept(host, packageName)
        if (!decryptable) {
            relay(input, output, target)
            return
        }
        client.soTimeout = 0
        val upstream = Socket()
        track(upstream)
        var bridge: TlsBridge? = null
        try {
            if (!protect(upstream)) throw IllegalStateException("无法保护上游连接")
            upstream.connect(InetSocketAddress(InetAddress.getByName(host), target.port), UPSTREAM_CONNECT_TIMEOUT_MS)
            upstream.soTimeout = 0
            upstream.getOutputStream().apply {
                write("CONNECT $host:${target.port} HTTP/1.1\r\nHost: $host:${target.port}\r\n\r\n".toByteArray(Charsets.US_ASCII))
                flush()
            }
            val connectStatus = readConnectStatus(upstream.getInputStream())
            if (!connectStatus) throw IllegalStateException("上游 CONNECT 失败")

            // JSSE 只提供基于 Socket 的服务端 TLS：用回环 socket 承载已窥探的字节，
            // 避免 ClientHello 在流与 socket 之间丢失。
            val handshakeBytesSent = AtomicBoolean(false)
            val tlsBridge = try {
                serveTls(input, output, host, target.port, handshakeBytesSent)
            } catch (e: Exception) {
                // 客户端拒绝自签证书（SSL Pinning / 未信任用户 CA）：本条连接必然失败，
                // 记录失败键让同「应用 + 主机」的后续连接直接透传，避免应用持续断网。
                // 两种拒绝形态都覆盖（判定逻辑见 isRejection，纯函数可单测）：
                // 回 alert 的走 SSLException；不回 alert 直接断 TCP 的（部分精简
                // 实现）在服务端已发出握手消息后表现为 IOException——此时连接被拒
                // 几乎必然与证书有关；未发出任何字节就断开视为客户端正常取消，
                // 不标记（否则正常取消会误伤可解密主机）。
                if (AppGateMitmFailureCache.isRejection(e, handshakeBytesSent.get()) &&
                    failureKey != null
                ) {
                    failures.markFailed(failureKey)
                    onMitmFailure(host, packageName, target.key, target.port)
                }
                throw e
            }
            bridge = tlsBridge
            val clientTls = tlsBridge.tls
            val serverTls = runCatching { ca.sslSocketOver(upstream, host) }.getOrElse {
                tlsBridge.close()
                // 上游腿握手失败（真实服务器证书不可信：自签名端点 / 私有 CA /
                // captive portal）：与客户端腿同构——部分应用自带自定义信任库，
                // 直连本可成功，不能替它持续失败。标记失败键回退透传。
                if (it is javax.net.ssl.SSLException && failureKey != null) {
                    failures.markFailed(failureKey)
                    onMitmFailure(host, packageName, target.key, target.port)
                }
                throw it
            }
            serverTls.soTimeout = 0

            // 任一侧失败或关闭时关闭双向连接，避免残留线程与 TLS 会话。
            val responseFailure = AtomicBoolean(false)
            val sink: (AppGateDecryptedMessage) -> Unit = { msg -> onMessage(msg, target.key) }
            val responseThread = Thread({
                try {
                    var keepAlive = true
                    while (keepAlive && !responseFailure.get()) {
                        keepAlive = AppGateHttpStream.exchange(
                            serverTls.inputStream, clientTls.outputStream, host, target.port, false, sink,
                        )
                    }
                } catch (_: Exception) {
                    responseFailure.set(true)
                    runCatching { clientTls.close() }
                    runCatching { serverTls.close() }
                }
            }, "appgate-mitm-response").apply { isDaemon = true; start() }

            try {
                var keepAlive = true
                while (keepAlive && !responseFailure.get()) {
                    keepAlive = AppGateHttpStream.exchange(
                        clientTls.inputStream, serverTls.outputStream, host, target.port, true, sink,
                    )
                }
            } finally {
                responseFailure.set(true)
                runCatching { clientTls.close() }
                runCatching { serverTls.close() }
                runCatching { responseThread.join(500) }
            }
        } finally {
            runCatching { bridge?.close() }
            untrack(upstream)
            runCatching { upstream.close() }
        }
    }

    /** 回环 socket 桥：应用明文 → TLS 引擎，TLS 密文 → 应用。 */
    private class TlsBridge(
        val tls: SSLSocket,
        private val links: List<Socket>,
        private val listener: ServerSocket,
    ) : Closeable {
        override fun close() {
            runCatching { tls.close() }
            links.forEach { runCatching { it.close() } }
            runCatching { listener.close() }
        }
    }

    /**
     * 以服务端身份终结 TLS：把 [input]（含已窥探回推的 ClientHello）灌入回环 socket，
     * 再把 SSLSocket 产出的密文写回 [output]。两条泵线程随连接关闭自然结束。
     *
     * [handshakeBytesSent] 在 egress 泵首次向客户端写出 TLS 记录时置位：握手失败时
     * 调用方据此区分「客户端看到了我们的证书才拒绝」（应记失败键）与
     * 「客户端未收到任何握手消息就断开」（正常取消，不记）。
     */
    private fun serveTls(
        input: InputStream,
        output: java.io.OutputStream,
        host: String,
        port: Int,
        handshakeBytesSent: AtomicBoolean,
    ): TlsBridge {
        val listener = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
        var engine: Socket? = null
        var pump: Socket? = null
        try {
            engine = Socket().apply {
                tcpNoDelay = true
                connect(listener.localSocketAddress, UPSTREAM_CONNECT_TIMEOUT_MS)
            }
            pump = listener.accept().apply { tcpNoDelay = true }
            val ingest = pump
            Thread({
                try {
                    input.copyTo(ingest.getOutputStream(), 8192)
                } catch (_: Exception) {
                    // 应用侧结束或连接被关闭
                } finally {
                    runCatching { ingest.shutdownOutput() }
                }
            }, "appgate-mitm-in").apply { isDaemon = true; start() }
            val egress = pump
            Thread({
                try {
                    // 逐块写出并置位 handshakeBytesSent：握手失败发生在传输中途，
                    // 不能等流结束（copyTo 返回）才标记，否则标志永远来不及置位。
                    val buf = ByteArray(8192)
                    val source = egress.getInputStream()
                    while (true) {
                        val n = source.read(buf)
                        if (n < 0) break
                        output.write(buf, 0, n)
                        handshakeBytesSent.set(true)
                    }
                    output.flush()
                } catch (_: Exception) {
                    // 应用侧结束或连接被关闭
                }
            }, "appgate-mitm-out").apply { isDaemon = true; start() }
            val tls = ca.sslContextFor(host).socketFactory
                .createSocket(engine, host, port, true) as SSLSocket
            tls.useClientMode = false
            tls.enabledProtocols = arrayOf("TLSv1.2", "TLSv1.3")
            // 握手阶段必须有超时，否则客户端不发数据会永久占用线程。
            tls.soTimeout = CONNECT_AND_HANDSHAKE_TIMEOUT_MS
            tls.startHandshake()
            tls.soTimeout = 0
            return TlsBridge(tls, listOf(engine, pump), listener)
        } catch (e: Exception) {
            runCatching { engine?.close() }
            runCatching { pump?.close() }
            runCatching { listener.close() }
            throw e
        }
    }

    private fun plaintextHttp(input: InputStream, output: java.io.OutputStream, host: String, port: Int, key: String) {
        val sink: (AppGateDecryptedMessage) -> Unit = { msg -> onMessage(msg, key) }
        while (AppGateHttpStream.exchange(input, output, host, port, true, sink)) {
            // keep-alive：继续处理下一条请求。
        }
    }

    private fun readConnectStatus(input: InputStream): Boolean {
        val response = ByteArrayOutputStream()
        var matched = 0
        val marker = "\r\n\r\n".toByteArray()
        while (response.size() <= 16384) {
            val value = input.read()
            if (value < 0) return false
            response.write(value)
            if (value == marker[matched].toInt()) {
                matched++
                if (matched == marker.size) {
                    val status = response.toString("ISO-8859-1").substringBefore("\r\n")
                    return status.startsWith("HTTP/1.0 200 ") || status.startsWith("HTTP/1.1 200 ")
                }
            } else {
                matched = if (value == marker[0].toInt()) 1 else 0
            }
        }
        return false
    }

    private fun relay(input: InputStream, output: java.io.OutputStream, target: Target) {
        // 非目标流量不做协议解析，原样双向透传。
        val upstream = Socket()
        track(upstream)
        try {
            if (!protect(upstream)) throw IllegalStateException("无法保护上游连接")
            upstream.connect(InetSocketAddress(InetAddress.getByName(target.host), target.port), UPSTREAM_CONNECT_TIMEOUT_MS)
            upstream.soTimeout = 0
            val clientToServer = Thread({
                input.copyTo(upstream.getOutputStream(), 8192)
                runCatching { upstream.shutdownOutput() }
            }, "appgate-relay-c2s").apply { isDaemon = true; start() }
            try {
                upstream.getInputStream().copyTo(output, 8192)
            } finally {
                runCatching { clientToServer.join(500) }
                runCatching { clientToServer.interrupt() }
            }
        } finally {
            untrack(upstream)
            runCatching { upstream.close() }
        }
    }

    /** 转发器传入的握手数据：地址长度 + 地址 + 端口 + 5 元组 key（长度 + ASCII）。 */
    private data class Target(val host: String, val port: Int, val key: String)

    private fun readTarget(input: InputStream): Target {
        val length = input.read()
        if (length !in 4..16) throw IllegalStateException("无效目标地址长度")
        val bytes = ByteArray(length)
        var offset = 0
        while (offset < length) {
            val n = input.read(bytes, offset, length - offset)
            if (n < 0) throw IllegalStateException("目标地址被截断")
            offset += n
        }
        val high = input.read()
        val low = input.read()
        if (high < 0 || low < 0) throw IllegalStateException("目标端口被截断")
        val keyLength = input.read()
        if (keyLength !in 0..255) throw IllegalStateException("无效连接 key 长度")
        val keyBytes = ByteArray(keyLength)
        var keyOffset = 0
        while (keyOffset < keyLength) {
            val n = input.read(keyBytes, keyOffset, keyLength - keyOffset)
            if (n < 0) throw IllegalStateException("连接 key 被截断")
            keyOffset += n
        }
        val address = InetAddress.getByAddress(bytes).hostAddress
            ?: throw IllegalStateException("无效目标地址")
        return Target(address, (high shl 8) or low, String(keyBytes, Charsets.US_ASCII))
    }

    private fun track(socket: Socket) {
        sockets.add(socket)
    }

    private fun untrack(socket: Socket) {
        sockets.remove(socket)
    }

    override fun close() {
        if (!running.compareAndSet(true, false)) return
        runCatching { server?.close() }
        sockets.forEach { runCatching { it.close() } }
        sockets.clear()
        pool.shutdownNow()
    }

    companion object {
        private const val CONNECT_AND_HANDSHAKE_TIMEOUT_MS = 15_000
        private const val UPSTREAM_CONNECT_TIMEOUT_MS = 10_000
    }
}
