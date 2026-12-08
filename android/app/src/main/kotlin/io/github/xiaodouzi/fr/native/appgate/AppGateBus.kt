package io.github.xiaodouzi.fr.native.appgate

import java.util.ArrayDeque
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList

/**
 * 抓包事件：Kotlin 侧 <-> Flutter EventChannel 之间传递的单条记录。
 *
 * 保留三态：
 * - rawHex：原始报文十六进制（满足「显示原生二进制」需求）
 * - summary：协议解析摘要（DNS 查询名 / HTTP 方法+URL / TLS SNI 等）
 * - plaintext：TLS 终结后的完整明文块（请求/状态行 + 头部 + 正文，见
 *   [AppGateHttpStream.toPlainText]）；非空即「已解密记录」，与 rawHex 记录
 *   在 UI 上明确区分。空 = 原始记录（未解密 / 无明文）。
 */
data class CaptureEvent(
    val id: Long,
    val tsMillis: Long,
    val protocol: String,
    val srcIp: String,
    val dstIp: String,
    val srcPort: Int,
    val dstPort: Int,
    val uid: Int,
    val packageName: String,
    val appName: String,
    val bytes: Int,
    val flags: Int,
    val summary: String,
    val rawHex: String,
    val blocked: Boolean,
    val plaintext: String = "",
) {
    fun toMap(): Map<String, Any> = mapOf(
        "id" to id,
        "tsMillis" to tsMillis,
        "protocol" to protocol,
        "srcIp" to srcIp,
        "dstIp" to dstIp,
        "srcPort" to srcPort,
        "dstPort" to dstPort,
        "uid" to uid,
        "packageName" to packageName,
        "appName" to appName,
        "bytes" to bytes,
        "flags" to flags,
        "summary" to summary,
        "rawHex" to rawHex,
        "blocked" to blocked,
        "plaintext" to plaintext,
    )
}

/** VPN 运行状态。 */
enum class VpnState { IDLE, STARTING, RUNNING, STOPPING, ERROR }

/**
 * 进程内事件总线。
 *
 * VpnService 运行在独立进程组件但同一 app 进程内，Channel 通过它订阅状态与抓包流，
 * 避免直接持有 Service 引用（Service 可能尚未 bound）。
 */
object AppGateBus {
    private const val MAX_CAPTURES = 500

    private val listeners = CopyOnWriteArrayList<(CaptureEvent) -> Unit>()
    private val stateListeners = CopyOnWriteArrayList<(VpnState, String) -> Unit>()
    private val _recent = ArrayDeque<CaptureEvent>()
    private var seq = 0L

    @Volatile
    var state: VpnState = VpnState.IDLE
        private set

    @Volatile
    var lastError: String = ""
        private set

    @Volatile
    var packetsCaptured: Long = 0
        private set

    @Volatile
    var packetsBlocked: Long = 0
        private set

    @Volatile
    var bytesTotal: Long = 0
        private set

    /** 是否记录原始 hex（默认开，可关闭以省内存）。 */
    @Volatile
    var recordRaw: Boolean = true

    /**
     * 5 元组 -> uid 映射（由 Module 在建立连接时预置）。
     * key 形如 "6:1.2.3.4:1234>5.6.7.8:80"。
     * VpnService 读取到包后据此归属应用；未命中返回 -1（默认放行）。
     */
    private val uidMap = ConcurrentHashMap<String, Int>()

    fun putUid(key: String, uid: Int) {
        uidMap[key] = uid
        if (uidMap.size > 4000) uidMap.clear()
    }

    fun getUid(key: String): Int = uidMap[key] ?: -1

    fun clearUidMap() = uidMap.clear()

    fun setState(state: VpnState, error: String = "") {
        this.state = state
        this.lastError = error
        stateListeners.forEach { runCatching { it(state, error) } }
    }

    fun onState(listener: (VpnState, String) -> Unit) {
        stateListeners.add(listener)
    }

    fun offState(listener: (VpnState, String) -> Unit) {
        stateListeners.remove(listener)
    }

    @Synchronized
    fun emit(event: CaptureEvent) {
        seq++
        // id 唯一化（反馈第 4 轮评审）：调用方传的 id 是 System.currentTimeMillis()，
        // 并发突发时同毫秒两条记录会碰撞，明文 tab 的按 id 去重会静默丢行。
        // 用进程内单调 seq 重编：tsMillis × 1000 + seq 低位，Long 容量足够，
        // 且 < 2^53 可被 Flutter StandardMessageCodec 的 double 精确表示。
        val unique = event.copy(id = event.tsMillis * 1000 + seq % 1000)
        packetsCaptured++
        bytesTotal += event.bytes
        if (event.blocked) packetsBlocked++
        _recent.addLast(unique)
        while (_recent.size > MAX_CAPTURES) _recent.removeFirst()
        listeners.forEach { runCatching { it(unique) } }
    }

    fun onCapture(listener: (CaptureEvent) -> Unit) {
        listeners.add(listener)
    }

    fun offCapture(listener: (CaptureEvent) -> Unit) {
        listeners.remove(listener)
    }

    @Synchronized
    fun recent(limit: Int = 100): List<CaptureEvent> {
        val n = limit.coerceIn(0, MAX_CAPTURES)
        val all = _recent.toList()
        return if (n >= all.size) all else all.subList(all.size - n, all.size)
    }

    @Synchronized
    fun clear() {
        _recent.clear()
        packetsCaptured = 0
        packetsBlocked = 0
        bytesTotal = 0
    }

    fun stats(): Map<String, Any> = mapOf(
        "state" to state.name,
        "error" to lastError,
        "packetsCaptured" to packetsCaptured,
        "packetsBlocked" to packetsBlocked,
        "bytesTotal" to bytesTotal,
    )
}
