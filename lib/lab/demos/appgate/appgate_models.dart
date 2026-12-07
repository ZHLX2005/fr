// APPGate 数据模型（与 Kotlin 侧 Map 字段一一对应）。

/// 单条抓包记录。
class CaptureRecord {
  final int id;
  final int tsMillis;
  final String protocol;
  final String srcIp;
  final String dstIp;
  final int srcPort;
  final int dstPort;
  final int uid;
  final String packageName;
  final String appName;
  final int bytes;
  final int flags;
  final String summary;
  final String rawHex;
  final bool blocked;

  /// TLS 终结后的完整明文块（请求/状态行 + 头部 + 正文）。
  /// 非空即「已解密记录」；空 = 原始记录（密文，只有 Hex 可看）。
  final String plaintext;

  const CaptureRecord({
    required this.id,
    required this.tsMillis,
    required this.protocol,
    required this.srcIp,
    required this.dstIp,
    required this.srcPort,
    required this.dstPort,
    required this.uid,
    required this.packageName,
    required this.appName,
    required this.bytes,
    required this.flags,
    required this.summary,
    required this.rawHex,
    required this.blocked,
    this.plaintext = '',
  });

  factory CaptureRecord.fromMap(Map<dynamic, dynamic> m) {
    return CaptureRecord(
      id: (m['id'] as num?)?.toInt() ?? 0,
      tsMillis: (m['tsMillis'] as num?)?.toInt() ?? 0,
      protocol: m['protocol']?.toString() ?? 'IP',
      srcIp: m['srcIp']?.toString() ?? '',
      dstIp: m['dstIp']?.toString() ?? '',
      srcPort: (m['srcPort'] as num?)?.toInt() ?? 0,
      dstPort: (m['dstPort'] as num?)?.toInt() ?? 0,
      uid: (m['uid'] as num?)?.toInt() ?? -1,
      packageName: m['packageName']?.toString() ?? '',
      appName: m['appName']?.toString() ?? '未知应用',
      bytes: (m['bytes'] as num?)?.toInt() ?? 0,
      flags: (m['flags'] as num?)?.toInt() ?? 0,
      summary: m['summary']?.toString() ?? '',
      rawHex: m['rawHex']?.toString() ?? '',
      blocked: m['blocked'] as bool? ?? false,
      plaintext: m['plaintext']?.toString() ?? '',
    );
  }

  String get endpoint => '$srcIp:$srcPort → $dstIp:$dstPort';

  /// 明文记录（MITM 解密成功，详情页有「明文」视图）。
  bool get hasPlaintext => plaintext.isNotEmpty;

  String get timeLabel {
    final dt = DateTime.fromMillisecondsSinceEpoch(tsMillis);
    return '${_two(dt.hour)}:${_two(dt.minute)}:${_two(dt.second)}';
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
}

/// 已安装应用。
class AppGateApp {
  final int uid;
  final String packageName;
  final String appName;
  final bool system;

  const AppGateApp({
    required this.uid,
    required this.packageName,
    required this.appName,
    required this.system,
  });

  factory AppGateApp.fromMap(Map<dynamic, dynamic> m) => AppGateApp(
        uid: (m['uid'] as num?)?.toInt() ?? -1,
        packageName: m['packageName']?.toString() ?? '',
        appName: m['appName']?.toString() ?? '',
        system: m['system'] as bool? ?? false,
      );
}

/// 网络类型。
enum GateNetwork { wifi, mobile }

extension GateNetworkX on GateNetwork {
  String get wireName => this == GateNetwork.wifi ? 'WIFI' : 'MOBILE';
  String get label => this == GateNetwork.wifi ? 'WiFi' : '移动数据';
}

/// VPN 状态。
enum VpnStatus { idle, starting, running, stopping, error }

VpnStatus vpnStatusFrom(String s) => switch (s) {
      'STARTING' => VpnStatus.starting,
      'RUNNING' => VpnStatus.running,
      'STOPPING' => VpnStatus.stopping,
      'ERROR' => VpnStatus.error,
      _ => VpnStatus.idle,
    };
