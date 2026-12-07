import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'appgate_models.dart';

/// APPGate 原生桥接服务（单例）。
///
/// 与 Kotlin `AppGateChannel` 对齐：
/// - MethodChannel `io.github.xiaodouzi.fr/appgate` 命令式调用
/// - EventChannel `.../captures` 抓包流、`.../state` 状态流
class AppGateService {
  AppGateService._();
  static final AppGateService instance = AppGateService._();

  static const _method = MethodChannel('io.github.xiaodouzi.fr/appgate');
  static const _captureEvents = EventChannel('io.github.xiaodouzi.fr/appgate/captures');
  static const _stateEvents = EventChannel('io.github.xiaodouzi.fr/appgate/state');

  bool get isSupported => defaultTargetPlatform == TargetPlatform.android;

  Stream<CaptureRecord>? _captureStream;
  Stream<VpnStatus>? _stateStream;

  Stream<CaptureRecord> get captures {
    _captureStream ??= _captureEvents
        .receiveBroadcastStream()
        .where((e) => e is Map)
        .map((e) => CaptureRecord.fromMap(e as Map));
    return _captureStream!;
  }

  Stream<VpnStatus> get states {
    _stateStream ??= _stateEvents.receiveBroadcastStream().map((e) {
      if (e is Map) return vpnStatusFrom(e['state']?.toString() ?? '');
      return vpnStatusFrom(e.toString());
    });
    return _stateStream!;
  }

  Future<bool> prepare() async {
    if (!isSupported) return false;
    return await _method.invokeMethod<bool>('prepare') ?? false;
  }

  /// 返回 true 表示已直接启动；false 表示需要先授权（prepare）。
  Future<bool> start() async {
    if (!isSupported) return false;
    return await _method.invokeMethod<bool>('start') ?? false;
  }

  Future<void> stop() async {
    if (!isSupported) return;
    await _method.invokeMethod('stop');
  }

  Future<Map<dynamic, dynamic>> state() async {
    if (!isSupported) return {};
    return await _method.invokeMethod('getState') as Map? ?? {};
  }

  Future<List<AppGateApp>> listApps({bool includeSystem = false}) async {
    if (!isSupported) return [];
    final result = await _method.invokeMethod('listApps', {
      'includeSystem': includeSystem,
    }) as List?;
    if (result == null) return [];
    return result
        .whereType<Map>()
        .map((e) => AppGateApp.fromMap(e))
        .toList();
  }

  /// null = 未设置（跟随默认），true = 允许，false = 拦截。
  Future<bool?> getRule(int uid, GateNetwork network) async {
    if (!isSupported) return null;
    return await _method.invokeMethod<bool?>('getRule', {
      'uid': uid,
      'network': network.wireName,
    });
  }

  Future<void> setRule(int uid, GateNetwork network, bool allow) async {
    if (!isSupported) return;
    await _method.invokeMethod('setRule', {
      'uid': uid,
      'network': network.wireName,
      'allow': allow,
    });
  }

  Future<void> clearRules(int uid) async {
    if (!isSupported) return;
    await _method.invokeMethod('clearRules', {'uid': uid});
  }

  Future<bool> getBlockByDefault() async {
    if (!isSupported) return false;
    return await _method.invokeMethod<bool>('getBlockByDefault') ?? false;
  }

  Future<void> setBlockByDefault(bool value) async {
    if (!isSupported) return;
    await _method.invokeMethod('setBlockByDefault', {'value': value});
  }

  Future<void> setRecordRaw(bool value) async {
    if (!isSupported) return;
    await _method.invokeMethod('setRecordRaw', {'value': value});
  }

  Future<void> clearCaptures() async {
    if (!isSupported) return;
    await _method.invokeMethod('clearCaptures');
  }

  Future<List<CaptureRecord>> recentCaptures({int limit = 100}) async {
    if (!isSupported) return [];
    final result = await _method.invokeMethod('recentCaptures', {'limit': limit}) as List?;
    if (result == null) return [];
    return result.whereType<Map>().map((e) => CaptureRecord.fromMap(e)).toList();
  }

  /// 按应用查看其抓包历史（uid 优先，兼容 packageName）。
  Future<List<CaptureRecord>> capturesForUid({
    required int uid,
    String packageName = '',
    int limit = 200,
  }) async {
    if (!isSupported) return [];
    final result = await _method.invokeMethod('capturesForUid', {
      'uid': uid,
      'packageName': packageName,
      'limit': limit,
    }) as List?;
    if (result == null) return [];
    return result.whereType<Map>().map((e) => CaptureRecord.fromMap(e)).toList();
  }

  /// HTTPS 解密状态：enabled + 目标域名 + 目标应用（包名）。
  Future<Map<String, dynamic>> mitmStatus() async {
    if (!isSupported) {
      return const {'enabled': false, 'hosts': <String>[], 'packages': <String>[]};
    }
    final raw = await _method.invokeMethod('getMitmStatus') as Map? ?? {};
    return {
      'enabled': raw['enabled'] == true,
      'hosts': (raw['hosts'] as List?)?.whereType<String>().toList() ?? const <String>[],
      'packages': (raw['packages'] as List?)?.whereType<String>().toList() ?? const <String>[],
    };
  }

  Future<void> setMitmEnabled(bool value) async {
    if (!isSupported) return;
    await _method.invokeMethod('setMitmEnabled', {'value': value});
  }

  Future<List<String>> setMitmHosts(List<String> hosts) async {
    if (!isSupported) return hosts;
    final result = await _method.invokeMethod('setMitmHosts', {'hosts': hosts}) as List?;
    return result?.whereType<String>().toList() ?? hosts;
  }

  /// 设置解密目标应用（包名）。返回原生规范化后的集合。
  Future<List<String>> setMitmPackages(List<String> packages) async {
    if (!isSupported) return packages;
    final result =
        await _method.invokeMethod('setMitmPackages', {'packages': packages}) as List?;
    return result?.whereType<String>().toList() ?? packages;
  }

  /// 清空「握手失败回退」缓存：安装 CA / 调整目标后让失败过的主机重试解密。
  Future<void> clearMitmFailures() async {
    if (!isSupported) return;
    await _method.invokeMethod('clearMitmFailures');
  }

  /// Root CA PEM + SHA-256 指纹（用于核对系统证书页显示的指纹）。
  Future<Map<String, String>> certificate() async {
    if (!isSupported) return const {};
    final raw = await _method.invokeMethod('getCaFingerprint') as Map? ?? {};
    return {
      'pem': raw['pem']?.toString() ?? '',
      'fingerprint': raw['fingerprint']?.toString() ?? '',
    };
  }

  /// 导出 PEM 到用户可见的下载目录（Download/APPGate/），返回展示路径。
  Future<Map<String, String>> exportCertificate() async {
    if (!isSupported) return const {};
    final raw = await _method.invokeMethod('exportCa') as Map? ?? {};
    return {
      'path': raw['path']?.toString() ?? '',
      'fingerprint': raw['fingerprint']?.toString() ?? '',
    };
  }

  /// 唤起系统「安装证书」页（证书内容已预填，确认命名即装进用户凭据库）。
  Future<bool> installCertificate() async {
    if (!isSupported) return false;
    final raw = await _method.invokeMethod('installCa') as Map? ?? {};
    return raw['launched'] == true;
  }

  /// 通过系统分享面板把 PEM 文件发出去（发到电脑/网盘等）。
  Future<bool> shareCertificate() async {
    if (!isSupported) return false;
    final raw = await _method.invokeMethod('shareCa') as Map? ?? {};
    return raw['launched'] == true;
  }
}
