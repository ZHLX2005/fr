// lib/core/timetable/service/config/sicau_sso.dart
//
// 统一身份认证（auth.sicau.edu.cn）直连客户端：图形验证码取得 + 登录提交。
//
// 为什么需要它（fr #181）：
//   仓库外后端 47.110.80.47:81/api/sicau/timetable 实测不返回 HTTP 428
//   （坏凭据直接 401，且静默忽略 captcha_id/captcha_code 字段），
//   导致 App 里唯一触发验证码面板的分支（_captchaImage != null）永不成立，
//   用户「更新后看不到验证码图片」。本客户端让 App 直接向认证站取验证码并解密，
//   不依赖那个后端；用的是 http + crypto + cryptography（均已是本仓依赖），
//   Android / 桌面 / Web 都可运行（App 实际只发 Android APK，无法 Process 调本机 Python）。
//
// 站点契约（2027-01-02 实测，见 .tool/181/REPORT.md）：
//   GET  {SSO}/api/v1/captcha?appid=<APPID>
//     -> {"code":200,"data":"<AES-CBC 密文 base64>","id":"<验证码id>",
//         "msg":"...","requestId":"<32位十六进制>"}
//     data 的明文（去 PKCS7 后）是一段 JSON 字符串，其值即 data URI
//     （"data:image/png;base64,..."），key = MD5(requestId + ":sicau-cas")，
//     IV = 密文前 16 字节。登录时 uuid 取响应【外层】id（解密体里没有 id）。
//   POST {SSO}/api/v1/cas/login
//     body {"number","password","appid","uuid","code"}（明文 JSON，无密码加密）
//     -> {"code":200|500,"msg":"验证码错误|...","data":{"st":"<ticket>","uuid":"..."}}
//     成功回 code=200 且 data.st，前端把 st 拼进 service 回调地址换 jiaowu 会话。
//
// 本类只做「取图 / 解密 / 提交并分型」，不做任何验证码识别（不 OCR、不猜答案）。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

/// 统一身份认证站点常量。
class SicauSso {
  SicauSso._();

  static const String host = 'https://auth.sicau.edu.cn';
  static const String captchaPath = '/api/v1/captcha';
  static const String loginPath = '/api/v1/cas/login';

  /// 教务系统对应的统一身份认证 appid（实测从 jiaowu 登录页跳转 URL 抓取，固定值）。
  static const String jiaowuAppId = 'b54a2f27-f7ba-4b91-bbf0-3b2b12244d14';

  /// 站点前端 JS 使用的验证码解密 key 后缀。
  static const String captchaKeySuffix = ':sicau-cas';
}

/// 取得的一张图形验证码（图片字节 + 提交登录时要带的 id）。
class CaptchaChallenge {
  const CaptchaChallenge({required this.id, required this.pngBytes});

  /// 提交登录时放进 `uuid` 字段的验证码 id（响应外层 id）。
  final String id;

  /// 解密后的 PNG 原始字节。
  final Uint8List pngBytes;
}

/// 登录提交结果的语义分类。
enum SicauLoginKind {
  /// 成功：拿到 service ticket（[SicauLoginResult.st] 非空）。
  success,

  /// 服务端判定验证码错误。
  captcha,

  /// 服务端判定凭据错误（学号 / 密码 / 账号不存在）。
  credential,

  /// 服务端策略拦截（强制扫码 / 统一身份认证）。
  policy,

  /// 其它未分型失败。
  other,
}

/// 登录提交结果。
class SicauLoginResult {
  const SicauLoginResult({
    required this.kind,
    required this.message,
    this.st,
    this.raw,
  });

  final SicauLoginKind kind;

  /// 服务端返回的可读提示文案（可能是中文）。
  final String message;

  /// 成功时的 CAS service ticket（用于换 jiaowu 会话）。
  final String? st;

  /// 原始响应体，便于上层记录证据。
  final Map<String, dynamic>? raw;

  bool get isSuccess =>
      kind == SicauLoginKind.success && (st?.isNotEmpty ?? false);
}

/// 把中文失败文案分型（口径与 Python 侧 classify_login_failure 一致）。
///
/// 关键词命中优先级：验证码 > 策略 > 凭据 > 其它。
/// 注意「验证码错误」同时含「验证码」，必须先于凭据类关键词判定，
/// 否则会被「密码」误分类为 credential。
({SicauLoginKind kind, int exitCode}) classifySicauLoginFailure(
  String message,
) {
  const captchaKw = ['验证码'];
  const policyKw = ['扫码', '统一身份认证', '必须采用', '微信'];
  const credKw = ['密码', '用户名', '账号', '学号', '工号', '不存在', '不正确'];

  final msg = message.trim();
  if (captchaKw.any(msg.contains)) {
    return (kind: SicauLoginKind.captcha, exitCode: 4);
  }
  if (policyKw.any(msg.contains)) {
    return (kind: SicauLoginKind.policy, exitCode: 2);
  }
  if (credKw.any(msg.contains)) {
    return (kind: SicauLoginKind.credential, exitCode: 3);
  }
  return (kind: SicauLoginKind.other, exitCode: 6);
}

/// 规范化用户输入的验证码：去空白、去分隔符、转大写（与 Python normalize_captcha 对齐）。
String normalizeSicauCaptcha(String text) {
  if (text.isEmpty) return '';
  final noSpace = text.replaceAll(RegExp(r'\s'), '');
  return noSpace.replaceAll('-', '').replaceAll('_', '').toUpperCase();
}

/// 校验并取出响应里的 data URI。
///
/// 站点解密后得到的是「一段 JSON 字符串，其值是 data URI」，也可能直接是
/// 对象 {"data": "data:..."}。返回 (png 字节)；解析失败抛 [FormatException]。
Uint8List _pngFromDecryptedJson(String decryptedText) {
  final trimmed = decryptedText.trim();
  String dataUri = trimmed;
  try {
    final parsed = jsonDecode(trimmed);
    if (parsed is String) {
      dataUri = parsed;
    } else if (parsed is Map && parsed['data'] is String) {
      dataUri = parsed['data'] as String;
    }
  } on FormatException {
    // 解密结果本身直接是 data URI（无外层引号），沿用 trimmed。
    dataUri = trimmed;
  }
  if (!dataUri.startsWith('data:')) {
    throw const FormatException('验证码解密结果不是 data URI');
  }
  final marker = ';base64,';
  final i = dataUri.indexOf(marker);
  if (i < 0) {
    throw const FormatException('验证码 data URI 缺少 base64 段');
  }
  return base64Decode(dataUri.substring(i + marker.length));
}

/// 手工去 PKCS#7 padding（cryptography 的 AesCbc 不做 padding 处理）。
Uint8List _stripPkcs7(Uint8List padded) {
  if (padded.isEmpty) return padded;
  final pad = padded.last;
  if (pad > 0 && pad <= 16 && pad <= padded.length) {
    return Uint8List.sublistView(padded, 0, padded.length - pad);
  }
  return padded;
}

/// 解密 /api/v1/captcha 的 data 密文，返回验证码 PNG 字节。
///
/// 算法与站点前端一致：key = MD5(requestId + ":sicau-cas")，IV = 密文前 16 字节，
/// AES-128-CBC，去 PKCS7 padding，明文 JSON 里取 data URI。
/// 本函数为纯函数，已在 .tool/181 用真实响应与 Python 参考实现对拍（字节全等）。
Future<Uint8List> decryptSicauCaptcha({
  required String dataB64,
  required String requestId,
}) async {
  final key = Uint8List.fromList(
    md5.convert(utf8.encode(requestId + SicauSso.captchaKeySuffix)).bytes,
  );
  final raw = base64Decode(dataB64);
  if (raw.length <= 16) {
    throw const FormatException('验证码密文长度异常');
  }
  final iv = Uint8List.sublistView(raw, 0, 16);
  final cipher = Uint8List.sublistView(raw, 16);
  final aesCbc = AesCbc.with128bits(macAlgorithm: MacAlgorithm.empty);
  final padded = await aesCbc.decrypt(
    SecretBox(cipher, nonce: iv, mac: Mac(<int>[])),
    secretKey: SecretKey(key),
  );
  final plain = _stripPkcs7(Uint8List.fromList(padded));
  final text = utf8.decode(plain, allowMalformed: true);
  return _pngFromDecryptedJson(text);
}

/// 统一身份认证客户端。http 客户端可注入，便于测试。
class SicauSsoClient {
  SicauSsoClient({http.Client? client, String? appId})
    : _client = client ?? http.Client(),
      _appId = appId ?? SicauSso.jiaowuAppId;

  final http.Client _client;
  final String _appId;

  Uri get _captchaUri => Uri.parse(
    '${SicauSso.host}${SicauSso.captchaPath}',
  ).replace(queryParameters: {'appid': _appId});

  Uri get _loginUri => Uri.parse('${SicauSso.host}${SicauSso.loginPath}');

  /// 取一张验证码（GET captcha -> 解密为 PNG 字节）。
  Future<CaptchaChallenge> fetchCaptcha({
    Map<String, String>? headers,
    Duration? timeout,
  }) async {
    final resp = await _client
        .get(
          _captchaUri,
          headers: {
            'Origin': SicauSso.host,
            'Referer': '${SicauSso.host}/wui/',
            ...?headers,
          },
        )
        .timeout(timeout ?? const Duration(seconds: 30));
    final obj = _jsonMap(resp);
    if (obj['code'] != 200) {
      throw StateError('验证码接口返回异常 code=${obj['code']} msg=${obj['msg']}');
    }
    final data = obj['data'];
    final requestId = obj['requestId'];
    final id = obj['id'];
    if (data is! String || requestId is! String || id is! String) {
      throw StateError('验证码响应缺少 data/requestId/id 字段');
    }
    final png = await decryptSicauCaptcha(dataB64: data, requestId: requestId);
    return CaptchaChallenge(id: id, pngBytes: png);
  }

  /// 提交账号 / 密码 / 验证码登录。
  ///
  /// [captchaCode] 会先经 [normalizeSicauCaptcha] 规范化。
  Future<SicauLoginResult> submitLogin({
    required String number,
    required String password,
    required String captchaId,
    required String captchaCode,
    Map<String, String>? headers,
    Duration? timeout,
  }) async {
    final body = jsonEncode({
      'number': number.trim(),
      'password': password,
      'appid': _appId,
      'uuid': captchaId,
      'code': normalizeSicauCaptcha(captchaCode),
    });
    final resp = await _client
        .post(
          _loginUri,
          headers: {
            'Content-Type': 'application/json',
            'Origin': SicauSso.host,
            'Referer': '${SicauSso.host}/wui/',
            ...?headers,
          },
          body: body,
        )
        .timeout(timeout ?? const Duration(seconds: 30));
    final obj = _jsonMap(resp);
    final code = obj['code'];
    final msg = (obj['msg'] ?? '').toString();
    final data = obj['data'];
    String? st;
    if (data is Map && data['st'] is String) {
      st = data['st'] as String;
    }
    if (code == 200 && st != null && st.isNotEmpty) {
      return SicauLoginResult(
        kind: SicauLoginKind.success,
        message: msg,
        st: st,
        raw: obj,
      );
    }
    final cls = classifySicauLoginFailure(msg);
    return SicauLoginResult(kind: cls.kind, message: msg, st: null, raw: obj);
  }

  /// 把响应体按 UTF-8 解码为 JSON 对象。
  ///
  /// 站点返回的 msg 是中文；http.Response.body 在缺 charset 时按 latin1 解码会乱码，
  /// 因此统一走 bodyBytes + utf8（allowMalformed 兜底，绝不抛）。
  static Map<String, dynamic> _jsonMap(http.Response resp) {
    final text = utf8.decode(resp.bodyBytes, allowMalformed: true);
    final decoded = jsonDecode(text);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return decoded.cast<String, dynamic>();
    // fr #184：带上 HTTP 状态码，上层报错才能定位真实原因（网关 502/HTML 等）。
    throw FormatException('HTTP ${resp.statusCode}：响应不是 JSON 对象');
  }

  void close() => _client.close();
}
