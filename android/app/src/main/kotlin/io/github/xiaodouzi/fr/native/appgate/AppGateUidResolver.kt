package io.github.xiaodouzi.fr.native.appgate

import android.net.ConnectivityManager
import android.os.Build
import java.io.File
import java.net.InetAddress
import java.net.InetSocketAddress

/**
 * 连接归属 UID 解析器（反馈第 2 轮新增，第 5 轮重写）。
 *
 * 上一轮抓包的 uid 恒为 -1——因为 Flutter 侧从未调用 registerUid，
 * 全局 uidMap 永远为空，导致「按应用查看抓包 / 分应用联网控制」缺少数据基础。
 *
 * 第 2 轮的原始实现反射 `VpnService.getConnectionOwnerUid`——该方法是
 * `@SystemApi`，需要 NETWORK_STACK 签名级权限，普通应用 invoke 必抛
 * SecurityException（被 runCatching 吞掉）→ 恒返回 -1，等于没有解析。
 *
 * 第 5 轮按 PCAPdroid 的实现路线重写（uid_resolver.c / CaptureService.getUidQ）：
 *
 * 1. **API 29+（主力路径）**：`ConnectivityManager.getConnectionOwnerUid(
 *    protocol, InetSocketAddress(local), InetSocketAddress(remote))` ——
 *    这是 public API（API 29 加入），但只对「当前持有活跃 VPN 的应用」生效，
 *    因此必须在 [AppGateVpnService]（VPN 活跃期间）内调用。PCAPdroid 正是
 *    在 CaptureService（extends VpnService）里直接调它。
 *
 * 2. **API 21~28（兜底）**：解析 `/proc/net/{tcp,udp,tcp6,udp6}`，
 *    按 5 元组（本地端口 + 远端地址/端口）匹配表项并读取 uid 列。
 *    /proc/net 在 Android 10+ 对普通应用被 selinux 限制，但 <Q 全量可读。
 *    注意 IPv4 地址在 /proc 里是**小端 hex**（127.0.0.1 → `0100007F`）。
 *
 * 两路都失败返回 -1（规则默认放行，保证 demo 不被误伤）。
 * 仅支持 TCP/UDP（ getConnectionOwnerUid 与内核表都只覆盖这两类）。
 */
object AppGateUidResolver {

    /** API 29+ 可用官方精确解析。 */
    val supported: Boolean get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q

    /**
     * 按 5 元组解析 uid；失败或不支持返回 -1。
     *
     * @param cm       ConnectivityManager（VPN 服务进程内传入，Q+ 路径必需）
     * @param protocol IP 协议号（6=TCP / 17=UDP，见 AppGatePacket）
     * @param srcIp    源 IP（出站包为本地 VPN 地址）
     * @param srcPort  源端口
     * @param dstIp    目的 IP
     * @param dstPort  目的端口
     */
    fun resolve(
        cm: ConnectivityManager?,
        protocol: Int,
        srcIp: String,
        srcPort: Int,
        dstIp: String,
        dstPort: Int,
    ): Int {
        if (srcIp.isEmpty() || dstIp.isEmpty()) return -1
        if (protocol != AppGatePacket.PROTO_TCP && protocol != AppGatePacket.PROTO_UDP) return -1
        return if (supported) {
            resolveViaConnectionOwner(cm, protocol, srcIp, srcPort, dstIp, dstPort)
        } else {
            resolveViaProc(protocol, srcIp, srcPort, dstIp, dstPort)
        }
    }

    // ---------------- API 29+：ConnectivityManager.getConnectionOwnerUid ----------------

    private fun resolveViaConnectionOwner(
        cm: ConnectivityManager?,
        protocol: Int,
        srcIp: String,
        srcPort: Int,
        dstIp: String,
        dstPort: Int,
    ): Int {
        if (cm == null) return -1
        val local = runCatching { InetSocketAddress(InetAddress.getByName(srcIp), srcPort) }
            .getOrNull() ?: return -1
        val remote = runCatching { InetSocketAddress(InetAddress.getByName(dstIp), dstPort) }
            .getOrNull() ?: return -1
        // 与 PCAPdroid CaptureService.getUidQ 一致：直接调用 public API；
        // 不支持的场景（无活跃 VPN / 连接已被回收）可能抛 IllegalArgumentException
        // 或返回 -1，统一吞掉。
        return runCatching {
            cm.getConnectionOwnerUid(protocol, local, remote)
        }.getOrDefault(-1)
    }

    // ---------------- API 21~28：/proc/net 解析兜底 ----------------

    // /proc/net/tcp 表项格式（sscanf 语义，参考 PCAPdroid get_uid_proc）：
    //   sl: local_address:port remote_address:port st tx:rx tr:tm ...
    // IPv4 地址为小端 hex（0100007F = 127.0.0.1），uid 是最后一个目标列。
    private val PROC_TABLES = listOf(
        "/proc/net/tcp" to false,
        "/proc/net/udp" to false,
        "/proc/net/tcp6" to true,
        "/proc/net/udp6" to true,
    )

    private fun resolveViaProc(
        protocol: Int,
        srcIp: String,
        srcPort: Int,
        dstIp: String,
        dstPort: Int,
    ): Int {
        val srcBytes = runCatching { InetAddress.getByName(srcIp).address }.getOrNull() ?: return -1
        val dstBytes = runCatching { InetAddress.getByName(dstIp).address }.getOrNull() ?: return -1
        if (srcBytes.size != 4 || dstBytes.size != 4) return -1

        // /proc/net/tcp（IPv4）：小端 hex；tcp6：大端 hex，v4-mapped 行为
        // "::ffff:a.b.c.d" -> 0000000000000000FFFF0000 + a.b.c.d 的大端 hex
        val srcHex4 = hexLe(srcBytes)
        val dstHex4 = hexLe(dstBytes)
        val srcHexMapped = "0000000000000000FFFF0000" + hexBe(srcBytes)
        val dstHexMapped = "0000000000000000FFFF0000" + hexBe(dstBytes)

        // 协议决定读 tcp* 还是 udp*（ipver 由表自身决定，v6 表兜底 v4-mapped）
        val tables = PROC_TABLES.filter { (path, _) ->
            when (protocol) {
                AppGatePacket.PROTO_TCP -> path.contains("tcp")
                AppGatePacket.PROTO_UDP -> path.contains("udp")
                else -> false
            }
        }

        for ((path, _) in tables) {
            val uid = parseProcTable(path, srcHex4, dstHex4, srcHexMapped, dstHexMapped, srcPort, dstPort)
            if (uid >= 0) return uid
        }
        return -1
    }

    /** 逐表匹配：本地端口 + 远端地址/端口（含 0.0.0.0:0 的 ANY 通配行）。 */
    private fun parseProcTable(
        path: String,
        srcHex4: String,
        dstHex4: String,
        srcHexMapped: String,
        dstHexMapped: String,
        srcPort: Int,
        dstPort: Int,
    ): Int {
        val file = runCatching { File(path) }.getOrNull() ?: return -1
        val lines = runCatching { file.readLines() }.getOrDefault(emptyList())
        for (line in lines) {
            val cols = line.trim().split(WHITESPACE)
            // 表头/短行跳过；uid 在第 7 列（sl local rem st tx:rx tr:tm retrnsmt uid ...）
            if (cols.size < 8) continue
            val local = cols[1]; val remote = cols[2]
            val uid = cols[7].toIntOrNull() ?: continue

            val (lAddr, lPort) = splitAddr(local) ?: continue
            val (rAddr, rPort) = splitAddr(remote) ?: continue

            // 本地地址/端口必须精确匹配（ANY 通配的本地行不归属具体连接）
            if (lPort != srcPort) continue
            val addrMatch = lAddr.equals(srcHex4, true) || lAddr.equals(srcHexMapped, true)
            if (!addrMatch) continue

            // 远端：精确匹配，或 ANY（地址 00000000、端口 0）
            val remoteAny = (rPort == 0) &&
                (rAddr.equals("00000000", true) || rAddr.equals("00000000000000000000000000000000", true))
            val remoteMatch = remoteAny ||
                rPort == dstPort &&
                (rAddr.equals(dstHex4, true) || rAddr.equals(dstHexMapped, true))
            if (!remoteMatch) continue

            return uid
        }
        return -1
    }

    private val WHITESPACE = Regex("\\s+")

    /** "0100007F:1F90" -> ("0100007F", 8080)；端口号是普通大端 hex。 */
    private fun splitAddr(s: String): Pair<String, Int>? {
        val idx = s.lastIndexOf(':')
        if (idx <= 0) return null
        val port = s.substring(idx + 1).toIntOrNull(16) ?: return null
        return s.substring(0, idx) to port
    }

    /** IPv4 网络序字节 -> /proc 小端 hex（a.b.c.d -> DCBA）。 */
    private fun hexLe(bytes: ByteArray): String =
        "%02X%02X%02X%02X".format(bytes[3], bytes[2], bytes[1], bytes[0])

    /** IPv4 网络序字节 -> 大端 hex（a.b.c.d -> ABCD，tcp6 / v4-mapped 用）。 */
    private fun hexBe(bytes: ByteArray): String =
        "%02X%02X%02X%02X".format(bytes[0], bytes[1], bytes[2], bytes[3])
}
