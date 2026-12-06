package io.github.xiaodouzi.fr.native.appgate

/**
 * IPv4 / TCP / UDP 校验和计算。
 *
 * 写回 TUN 的响应包必须带正确校验和，否则客户端内核会直接丢弃。
 * 采用 16 位反码求和（RFC 1071），伪首部覆盖 TCP/UDP。
 */
object AppGateChecksum {

    /** 通用 16 位反码校验和。 */
    fun checksum(data: ByteArray, offset: Int = 0, length: Int = data.size - offset): Int {
        var sum = 0L
        var i = offset
        val end = offset + length
        while (i + 1 < end) {
            sum += (((data[i].toInt() and 0xFF) shl 8) or (data[i + 1].toInt() and 0xFF))
            i += 2
        }
        if (i < end) sum += ((data[i].toInt() and 0xFF) shl 8) // 奇数尾部补 0
        while ((sum shr 16) != 0L) sum = (sum and 0xFFFF) + (sum shr 16)
        return (sum.inv() and 0xFFFF).toInt()
    }

    /** 回填 IPv4 头校验和（偏移 10-11）。 */
    fun fillIpHeader(packet: ByteArray, headerLength: Int) {
        packet[10] = 0
        packet[11] = 0
        val c = checksum(packet, 0, headerLength)
        packet[10] = (c shr 8).toByte()
        packet[11] = (c and 0xFF).toByte()
    }

    /** 回填 TCP 校验和（偏移 headerLength+16）。 */
    fun fillTcp(packet: ByteArray, headerLength: Int) {
        val src = packet.copyOfRange(12, 16)
        val dst = packet.copyOfRange(16, 20)
        val tcpOff = headerLength
        val tcpLen = packet.size - tcpOff
        packet[tcpOff + 16] = 0
        packet[tcpOff + 17] = 0
        val c = pseudoChecksum(src, dst, 6, packet, tcpOff, tcpLen)
        packet[tcpOff + 16] = (c shr 8).toByte()
        packet[tcpOff + 17] = (c and 0xFF).toByte()
    }

    /** 回填 UDP 校验和（偏移 headerLength+6）。 */
    fun fillUdp(packet: ByteArray, headerLength: Int) {
        val src = packet.copyOfRange(12, 16)
        val dst = packet.copyOfRange(16, 20)
        val udpOff = headerLength
        val udpLen = packet.size - udpOff
        packet[udpOff + 6] = 0
        packet[udpOff + 7] = 0
        val c = pseudoChecksum(src, dst, 17, packet, udpOff, udpLen)
        // UDP 校验和为 0 非法，用 0xFFFF 代替
        val v = if (c == 0) 0xFFFF else c
        packet[udpOff + 6] = (v shr 8).toByte()
        packet[udpOff + 7] = (v and 0xFF).toByte()
    }

    /** 回填 ICMP 校验和（偏移 headerLength+2，覆盖 ICMP 头+数据，无伪首部）。 */
    fun fillIcmp(packet: ByteArray, headerLength: Int) {
        packet[headerLength + 2] = 0
        packet[headerLength + 3] = 0
        val c = checksum(packet, headerLength, packet.size - headerLength)
        packet[headerLength + 2] = (c shr 8).toByte()
        packet[headerLength + 3] = (c and 0xFF).toByte()
    }

    private fun pseudoChecksum(
        src: ByteArray, dst: ByteArray, proto: Int,
        data: ByteArray, offset: Int, length: Int,
    ): Int {
        var sum = 0L
        sum += ((src[0].toInt() and 0xFF) shl 8) or (src[1].toInt() and 0xFF)
        sum += ((src[2].toInt() and 0xFF) shl 8) or (src[3].toInt() and 0xFF)
        sum += ((dst[0].toInt() and 0xFF) shl 8) or (dst[1].toInt() and 0xFF)
        sum += ((dst[2].toInt() and 0xFF) shl 8) or (dst[3].toInt() and 0xFF)
        sum += proto.toLong()
        sum += length.toLong()
        var i = offset
        val end = offset + length
        while (i + 1 < end) {
            sum += (((data[i].toInt() and 0xFF) shl 8) or (data[i + 1].toInt() and 0xFF))
            i += 2
        }
        if (i < end) sum += ((data[i].toInt() and 0xFF) shl 8)
        while ((sum shr 16) != 0L) sum = (sum and 0xFFFF) + (sum shr 16)
        return (sum.inv() and 0xFFFF).toInt()
    }
}
