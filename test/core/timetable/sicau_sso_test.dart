// SICAU 统一认证站直连客户端（fr #181）单测：本地自造样本 + 注入 fake http，
// 不连真认证站、不含任何凭据。
//
// 站点契约与真实样本见 lib/core/timetable/service/config/sicau_sso.dart 头注释；
// 解密算法（MD5+AES-128-CBC+PKCS7+data URI）已在 .tool/181 与 Python 参考实现对拍
// （对真实捕获响应字节全等）。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:xiaodouzi_fr/core/timetable/service/config/sicau_sso.dart';

final String _fixtureDir =
    '${Directory.current.path}/test/core/timetable/fixtures';

http.Response jsonResponse(Map<String, dynamic> obj) => http.Response.bytes(
      utf8.encode(jsonEncode(obj)), 200,
      headers: {'content-type': 'application/json; charset=utf-8'});

Map<String, dynamic> _fixture(String name) => jsonDecode(
      File('$_fixtureDir/$name').readAsStringSync(),
    ) as Map<String, dynamic>;

/// 真实捕获的验证码 PNG（240x80，统一认证站直连取得），作为解密比对基准。
Uint8List get _expectedPng =>
    File('$_fixtureDir/sicau_captcha_expected.png').readAsBytesSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('decryptSicauCaptcha', () {
    test('真实站点响应样本 → 解出与 Python 参考实现一致的 PNG 字节', () async {
      final resp = _fixture('sicau_captcha_response.json');
      final png = await decryptSicauCaptcha(
        dataB64: resp['data'] as String,
        requestId: resp['requestId'] as String,
      );
      final expected = _expectedPng;
      expect(png.length, expected.length);
      expect(png, equals(expected));
      // PNG 签名 + 240x80（真实验证码尺寸）
      expect(png.sublist(0, 8),
          equals(<int>[137, 80, 78, 71, 13, 10, 26, 10]));
      expect(png.buffer.asByteData().getUint32(16), 240);
      expect(png.buffer.asByteData().getUint32(20), 80);
    });

    test('密文过短抛 FormatException', () async {
      expect(
        () => decryptSicauCaptcha(
            dataB64: base64.encode(List.filled(8, 0)), requestId: 'r'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('classifySicauLoginFailure', () {
    test('验证码错误 优先于 密码 关键词', () {
      final r = classifySicauLoginFailure('验证码错误');
      expect(r.kind, SicauLoginKind.captcha);
      expect(r.exitCode, 4);
    });

    test('请输入正确的图形验证码 判 captcha 而非 credential', () {
      expect(classifySicauLoginFailure('请输入正确的图形验证码').kind,
          SicauLoginKind.captcha);
    });

    test('账号或密码错误 判 credential', () {
      final r = classifySicauLoginFailure('账号或密码错误');
      expect(r.kind, SicauLoginKind.credential);
      expect(r.exitCode, 3);
    });

    test('必须采用扫码 判 policy', () {
      final r =
          classifySicauLoginFailure('该账号必须采用扫码或统一身份认证方式登录！');
      expect(r.kind, SicauLoginKind.policy);
      expect(r.exitCode, 2);
    });

    test('空文案 判 other', () {
      expect(classifySicauLoginFailure('').kind, SicauLoginKind.other);
      expect(classifySicauLoginFailure('服务处理错误').kind,
          SicauLoginKind.other);
    });

    test('退出码互不冲突', () {
      final codes = [
        classifySicauLoginFailure('验证码错误').exitCode,
        classifySicauLoginFailure('账号或密码错误').exitCode,
        classifySicauLoginFailure('必须采用扫码登录').exitCode,
        classifySicauLoginFailure('其它').exitCode,
      ];
      expect(codes.toSet().length, 4);
    });
  });

  group('normalizeSicauCaptcha', () {
    test('去空白/去分隔/大写', () {
      expect(normalizeSicauCaptcha(' a1 -2_3 '), 'A123');
      expect(normalizeSicauCaptcha(''), '');
    });
  });

  group('SicauSsoClient.fetchCaptcha', () {
    test('GET captcha → 解密，返回 id 与 PNG 字节', () async {
      final resp = _fixture('sicau_captcha_response.json');
      var requestedUri = '';
      final client = SicauSsoClient(
        client: MockClient((req) async {
          requestedUri = req.url.toString();
          return jsonResponse(resp);
        }),
      );
      final challenge = await client.fetchCaptcha();
      expect(challenge.id, resp['id']);
      expect(challenge.pngBytes, equals(_expectedPng));
      expect(requestedUri, contains('/api/v1/captcha'));
      expect(requestedUri, contains('appid='));
      client.close();
    });

    test('接口 code!=200 抛 StateError', () async {
      final client = SicauSsoClient(
        client: MockClient((_) async =>
            jsonResponse({'code': 500, 'msg': 'x'})),
      );
      await expectLater(client.fetchCaptcha(), throwsA(isA<StateError>()));
      client.close();
    });

    test('缺 id/data/requestId 抛 StateError', () async {
      final client = SicauSsoClient(
        client: MockClient((_) async =>
            jsonResponse({'code': 200})),
      );
      await expectLater(client.fetchCaptcha(), throwsA(isA<StateError>()));
      client.close();
    });
  });

  group('SicauSsoClient.submitLogin', () {
    test('code=200 且 data.st → success 并带 st', () async {
      late http.Request captured;
      final client = SicauSsoClient(
        client: MockClient((req) async {
          captured = req;
          return jsonResponse({
            'code': 200,
            'msg': 'ok',
            'data': {'st': 'ST-abc', 'uuid': 'u1'}
          });
        }),
      );
      final r = await client.submitLogin(
          number: '202400000',
          password: 'pw',
          captchaId: 'cap-1',
          captchaCode: ' a1 -2');
      expect(r.isSuccess, isTrue);
      expect(r.st, 'ST-abc');
      expect(r.kind, SicauLoginKind.success);
      // 请求体为明文 JSON，字段名与站点契约一致，验证码已规范化
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['number'], '202400000');
      expect(body['uuid'], 'cap-1');
      expect(body['code'], 'A12');
      expect(body.containsKey('appid'), isTrue);
      client.close();
    });

    test('验证码错误 分型 captcha', () async {
      final client = SicauSsoClient(
        client: MockClient((_) async =>
            jsonResponse({'code': 500, 'msg': '验证码错误', 'data': null})),
      );
      final r = await client.submitLogin(
          number: 'n',
          password: 'p',
          captchaId: 'c',
          captchaCode: '9999');
      expect(r.isSuccess, isFalse);
      expect(r.kind, SicauLoginKind.captcha);
      expect(r.message, '验证码错误');
      client.close();
    });

    test('账号或密码错误 分型 credential', () async {
      final client = SicauSsoClient(
        client: MockClient((_) async =>
            jsonResponse({'code': 500, 'msg': '账号或密码错误'})),
      );
      final r = await client.submitLogin(
          number: 'n', password: 'p', captchaId: 'c', captchaCode: '1');
      expect(r.kind, SicauLoginKind.credential);
      client.close();
    });
  });
}
