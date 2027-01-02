#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""fetch_sicau_timetable_browser.py 纯函数单测（无网络、无浏览器、无凭据）

运行： python -m pytest scripts/sicau_timetable/ -q
覆盖：
  - pick_captcha_image: 挑出验证码图、排除 logo/标题图/二维码/svg 图标/不可见图
  - describe_captcha_candidates: 每张候选图的保留/排除说明
  - captcha_filename: 绝对路径、时间戳命名
  - normalize_captcha: 去空格/去分隔/大写
  - classify_login_failure: 验证码错 / 凭据错 / 策略拦截 / 其它 -> 退出码分型
  - decode_data_uri: data URI 还原字节
  - decrypt_captcha_payload: AES-CBC 解密（用与站点一致的算法自造样本）
  - cookies_to_session: 浏览器 cookie 搬到 requests.Session
  - 纯函数复用：新脚本 import 老脚本的 to_dsl，两边产出 DSL 一致
"""

import base64
import datetime
import hashlib
import json
import os
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_sicau_timetable as base_m  # noqa: E402
import fetch_sicau_timetable_browser as br  # noqa: E402


def _img(src="data:image/png;base64,AAAA", alt="", cls="",
         nat_w=240, nat_h=80, x=0, y=0, w=120, h=40, visible=True, idx=0):
    return {
        "idx": idx, "src": src, "alt": alt, "cls": cls,
        "nat_w": nat_w, "nat_h": nat_h,
        "rect": {"x": x, "y": y, "w": w, "h": h}, "visible": visible,
    }


class TestPickCaptchaImage(unittest.TestCase):
    def test_picks_shaped_data_uri(self):
        cands = [_img(src="data:image/png;base64,ZZZZ", nat_w=240, nat_h=80, idx=0)]
        chosen = br.pick_captcha_image(cands)
        self.assertIsNotNone(chosen)
        self.assertEqual(chosen["idx"], 0)

    def test_excludes_logo(self):
        cands = [
            _img(alt="Sicau logo", cls="logopc", nat_w=300, nat_h=300, idx=0),
            _img(src="data:image/png;base64,QQQQ", nat_w=240, nat_h=80, idx=1),
        ]
        chosen = br.pick_captcha_image(cands)
        self.assertEqual(chosen["idx"], 1)

    def test_excludes_title_image(self):
        cands = [_img(alt="Sicau title", cls="object-cover", nat_w=784, nat_h=713, idx=0)]
        self.assertIsNone(br.pick_captcha_image(cands))

    def test_excludes_qr_scan_image(self):
        # 扫码二维码是 324x324 正方形，宽高比 < 1.5 应被排除
        cands = [_img(cls="imgscan", nat_w=324, nat_h=324, idx=0)]
        self.assertIsNone(br.pick_captcha_image(cands))

    def test_excludes_svg_icons(self):
        cands = [
            _img(src="data:image/svg+xml,%3csvg%3e", nat_w=16, nat_h=16, idx=0),
            _img(src="data:image/png;base64,WWWW", nat_w=240, nat_h=80, idx=1),
        ]
        chosen = br.pick_captcha_image(cands)
        self.assertEqual(chosen["idx"], 1)

    def test_excludes_invisible(self):
        cands = [_img(src="data:image/png;base64,AAAA", nat_w=240, nat_h=80,
                      visible=False, idx=0)]
        self.assertIsNone(br.pick_captcha_image(cands))

    def test_prefers_adjacent_to_input(self):
        # 两张都符合验证码形状，右侧邻接输入框的那张优先
        input_rect = {"x": 100, "y": 500, "w": 180, "h": 42}
        far = _img(src="data:image/png;base64,AAAA", nat_w=240, nat_h=80,
                   x=20, y=10, idx=0)
        near = _img(src="data:image/png;base64,BBBB", nat_w=240, nat_h=80,
                    x=290, y=501, idx=1)
        chosen = br.pick_captcha_image([far, near], input_rect)
        self.assertEqual(chosen["idx"], 1)
        self.assertEqual(chosen["_why"], "adjacent-to-captcha-input")

    def test_rejects_square_aspect(self):
        # 200x200 在宽高区间内但宽高比=1，应被 aspect 判据排除
        cands = [_img(src="data:image/png;base64,CCCC", nat_w=200, nat_h=200, idx=0)]
        self.assertIsNone(br.pick_captcha_image(cands))


class TestDescribeCandidates(unittest.TestCase):
    def test_lines_for_each_candidate(self):
        cands = [
            _img(alt="Sicau logo", cls="logopc", nat_w=300, nat_h=300, idx=0),
            _img(src="data:image/png;base64,DDDD", nat_w=240, nat_h=80, idx=1),
        ]
        lines = br.describe_captcha_candidates(cands)
        self.assertEqual(len(lines), 2)
        self.assertIn("排除", lines[0])
        self.assertIn("保留", lines[1])


class TestCaptchaFilename(unittest.TestCase):
    def test_absolute_path_with_timestamp(self):
        when = datetime.datetime(2027, 1, 1, 20, 30, 45)
        path = br.captcha_filename("/tmp/out", when=when)
        self.assertTrue(os.path.isabs(path))
        self.assertIn("sicau_captcha_20270101_203045.png", path.replace("\\", "/"))

    def test_uses_out_dir_basename(self):
        path = br.captcha_filename("captcha_dir", when=datetime.datetime(2027, 1, 1))
        self.assertTrue(path.replace("\\", "/").endswith("captcha_dir/sicau_captcha_20270101_000000.png"))


class TestNormalizeCaptcha(unittest.TestCase):
    def test_strip_spaces(self):
        self.assertEqual(br.normalize_captcha(" 1 6 0 7 "), "1607")

    def test_uppercase(self):
        self.assertEqual(br.normalize_captcha("ab12"), "AB12")

    def test_remove_separators(self):
        self.assertEqual(br.normalize_captcha("12-34_56"), "123456")

    def test_empty(self):
        self.assertEqual(br.normalize_captcha(""), "")
        self.assertEqual(br.normalize_captcha("   "), "")


class TestClassifyLoginFailure(unittest.TestCase):
    def test_captcha_error(self):
        kind, code = br.classify_login_failure("验证码错误")
        self.assertEqual(kind, "captcha")
        self.assertEqual(code, br.EXIT_CAPTCHA)

    def test_captcha_error_does_not_leak_to_credential(self):
        # "请输入正确的图形验证码" 含"验证码"，应判为 captcha 而非 credential
        kind, code = br.classify_login_failure("请输入正确的图形验证码")
        self.assertEqual(kind, "captcha")
        self.assertEqual(code, br.EXIT_CAPTCHA)

    def test_credential_error(self):
        kind, code = br.classify_login_failure("账号或密码错误")
        self.assertEqual(kind, "credential")
        self.assertEqual(code, br.EXIT_CREDENTIAL)

    def test_policy_error(self):
        kind, code = br.classify_login_failure("该账号必须采用扫码或统一身份认证方式登录！")
        self.assertEqual(kind, "policy")
        self.assertEqual(code, br.EXIT_POLICY)

    def test_other(self):
        kind, code = br.classify_login_failure("服务处理错误，请稍后重试！")
        self.assertEqual(kind, "other")
        self.assertEqual(code, br.EXIT_OTHER)

    def test_exit_codes_distinct(self):
        codes = {br.EXIT_POLICY, br.EXIT_CREDENTIAL, br.EXIT_CAPTCHA,
                 br.EXIT_CAPTCHA_STAGE, br.EXIT_OTHER, br.EXIT_RUNTIME}
        self.assertEqual(len(codes), 6)  # 互不冲突
        self.assertNotIn(br.EXIT_OK, codes)


class TestDecodeDataUri(unittest.TestCase):
    def test_decodes_png(self):
        raw = b"\x89PNG\r\n\x1a\nhello"
        uri = "data:image/png;base64," + base64.b64encode(raw).decode()
        self.assertEqual(br.decode_data_uri(uri), raw)

    def test_non_data_uri_returns_none(self):
        self.assertIsNone(br.decode_data_uri("https://x/y.png"))
        self.assertIsNone(br.decode_data_uri(""))

    def test_non_base64_data_uri_returns_none(self):
        self.assertIsNone(br.decode_data_uri("data:image/png,notbase64"))


class TestDecryptCaptchaPayload(unittest.TestCase):
    """用与站点一致的 AES-CBC 算法自造一个加密样本，验证解密路径。"""

    def _encrypt(self, plaintext: str, request_id: str) -> str:
        from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
        key = hashlib.md5((request_id + ":sicau-cas").encode()).digest()
        iv = os.urandom(16)
        pad_len = 16 - (len(plaintext) % 16)
        if pad_len == 0:
            pad_len = 16
        padded = plaintext.encode() + bytes([pad_len]) * pad_len
        enc = Cipher(algorithms.AES(key), modes.CBC(iv)).encryptor()
        ct = iv + enc.update(padded) + enc.finalize()
        return base64.b64encode(ct).decode()

    def test_roundtrip(self):
        data_uri = "data:image/png;base64," + base64.b64encode(b"\x89PNGfake").decode()
        request_id = "abc123"
        payload = {
            "code": 200,
            "id": "capid-1",
            "requestId": request_id,
            "data": self._encrypt(json.dumps({"data": data_uri}), request_id),
        }
        png, cap_id = br.decrypt_captcha_payload(payload)
        self.assertEqual(png, b"\x89PNGfake")
        self.assertEqual(cap_id, "capid-1")

    def test_plain_string_payload(self):
        # 站点解密后有时直接是 data URI 字符串，不是 dict
        data_uri = "data:image/png;base64," + base64.b64encode(b"IMAGEDATA").decode()
        request_id = "req-9"
        payload = {
            "code": 200, "id": "x", "requestId": request_id,
            "data": self._encrypt(json.dumps(data_uri), request_id),
        }
        png, _ = br.decrypt_captcha_payload(payload)
        self.assertEqual(png, b"IMAGEDATA")

    def test_missing_request_id_raises(self):
        with self.assertRaises(RuntimeError):
            br.decrypt_captcha_payload({"code": 200, "data": "zzz"})


class TestCookiesToSession(unittest.TestCase):
    def test_copies_cookies(self):
        session = mock.Mock()
        session.cookies = mock.Mock()
        cookies = [
            {"name": "ASPSESSIONID", "value": "abc", "domain": "jiaowu.sicau.edu.cn", "path": "/"},
            {"name": "st", "value": "xyz", "domain": ".sicau.edu.cn"},
        ]
        br.cookies_to_session(cookies, session)
        self.assertEqual(session.cookies.set.call_count, 2)

    def test_skips_bad_cookie(self):
        session = mock.Mock()
        session.cookies = mock.Mock()
        cookies = [
            {"name": "a", "value": "1", "domain": "d"},
            {"name": "bad"},  # 缺 value：取 c["value"] 时抛 KeyError，应被跳过
            {"name": "c", "value": "3", "domain": "d"},
        ]
        br.cookies_to_session(cookies, session)  # 不应抛异常
        # 只有两条合法 cookie 被写入
        self.assertEqual(session.cookies.set.call_count, 2)


class TestPureFunctionReuse(unittest.TestCase):
    """新脚本必须复用老脚本的 to_dsl，两边产出 DSL 一致（不重复实现）。"""

    def test_to_dsl_is_same_object(self):
        self.assertIs(br.to_dsl, base_m.to_dsl)

    def test_dsl_output_identical(self):
        courses = [
            {"课程名称": "高等数学", "教师": "张老师", "教室": "10-A309",
             "周次": "1-16", "上课时间": "1-1,1-2"},
            {"课程名称": "体育", "教师": "王老师", "教室": "操场",
             "周次": "1-16(单)", "上课时间": "4-9,4-10"},
        ]
        dsl_base = base_m.to_dsl(courses)
        dsl_br = br.to_dsl(courses)
        # 去掉注释头（含抓取时间行）再逐行比正文，证明两边 DSL 正文一致
        body_base = [l for l in dsl_base.splitlines() if l and not l.startswith("#")]
        body_br = [l for l in dsl_br.splitlines() if l and not l.startswith("#")]
        self.assertEqual(body_base, body_br)
        self.assertTrue(any("高等数学" in l for l in body_br))

    def test_reuses_parse_and_filter(self):
        self.assertIs(br.parse_courses, base_m.parse_courses)
        self.assertIs(br.filter_online_courses, base_m.filter_online_courses)
        self.assertIs(br.fetch_timetable_html, base_m.fetch_timetable_html)


class TestWaitForJiaowu(unittest.TestCase):
    """回归：认证页自身的 URL 带 service=https%3A%2F%2Fjiaowu...，
    用"包含 jiaowu"的通配符会立刻误判登录成功，必须以教务域开头才算。"""

    def _session_on(self, url):
        page = mock.Mock()
        page.url = url

        def fake_wait(predicate, timeout=None):
            # 复刻 wait_for_url：谓词通过才算成功
            if predicate(url):
                return None
            raise RuntimeError("timeout")
        page.wait_for_url = fake_wait
        return br.BrowserSession(page, mock.Mock(), [], [])

    def test_sso_url_containing_jiaowu_in_service_param_is_not_success(self):
        sso_url = ("https://auth.sicau.edu.cn/wui/#/?appid=abc&service="
                   "https%3A%2F%2Fjiaowu.sicau.edu.cn%2Fjiaoshi%2Faspsso%2Fcaslogin.asp")
        self.assertFalse(self._session_on(sso_url).wait_for_jiaowu(1000))

    def test_jiaowu_host_is_success(self):
        self.assertTrue(self._session_on(
            "https://jiaowu.sicau.edu.cn/web/web/web/index.asp").wait_for_jiaowu(1000))


class TestConstants(unittest.TestCase):
    def test_timeout_inherited_relaxed(self):
        # 沿用 #179 放宽后的口径，校外公网实测 22-49s
        self.assertGreaterEqual(br.DEFAULT_TIMEOUT, 30)

    def test_semester_inherited_current(self):
        self.assertEqual(br.DEFAULT_SEMESTER, "2026-2027-1")

    def test_sso_host(self):
        self.assertIn("auth.sicau.edu.cn", br.SSO_PAGE)


class TestCaptchaHandoffJson(unittest.TestCase):
    """fr #181 机器可读交接：上层（App/面板）凭 JSON 渲染验证码并回收用户输入。"""

    def test_fields_and_base64_roundtrip(self):
        png = b"\x89PNG\r\n\x1a\n" + bytes(range(48))
        payload = br.captcha_handoff_json(png, "cap-id-9", "out/cap.png", "dom-img-data-uri")
        self.assertEqual(payload["captcha_id"], "cap-id-9")
        self.assertEqual(payload["captcha_source"], "dom-img-data-uri")
        self.assertEqual(payload["captcha_bytes"], len(png))
        self.assertTrue(os.path.isabs(payload["captcha_png_path"]))
        self.assertEqual(base64.b64decode(payload["captcha_image_base64"]), png)
        # 交接 JSON 不含任何凭据字段
        for banned in ("password", "user", "number", "pwd"):
            self.assertNotIn(banned, payload)

    def test_dom_path_id_may_be_none(self):
        payload = br.captcha_handoff_json(b"IMG", None, "cap.png", "dom-img-data-uri")
        self.assertIsNone(payload["captcha_id"])
        # JSON 可序列化（App 侧 jsonDecode 要求）
        json.dumps(payload, ensure_ascii=False)

    def test_write_captcha_json_creates_dirs(self):
        with tempfile.TemporaryDirectory() as td:
            path = os.path.join(td, "nested", "deep", "handoff.json")
            br.write_captcha_json(path, {"captcha_id": "x"})
            with open(path, encoding="utf-8") as f:
                self.assertEqual(json.load(f)["captcha_id"], "x")

    def test_capture_returns_id_from_network_payload(self):
        """DOM 命中时，若拦截到过 /api/v1/captcha，交接要带上其外层 id。"""
        png = b"\x89PNG\r\n\x1a\nfake"
        data_uri = "data:image/png;base64," + base64.b64encode(png).decode()
        page = mock.Mock()
        page.evaluate.return_value = {
            "candidates": [_img(src=data_uri, nat_w=240, nat_h=80, idx=0)],
            "captcha_input": None,
        }
        page.locator.return_value.nth.return_value.get_attribute.return_value = data_uri
        session = br.BrowserSession(page, mock.Mock(), [], [])
        out, source, notes, cap_id = session.capture_captcha(
            [{"code": 200, "id": "net-id-7", "requestId": "r", "data": "x"}])
        self.assertEqual(source, "dom-img-data-uri")
        self.assertEqual(out, png)
        self.assertEqual(cap_id, "net-id-7")

    def test_capture_dom_only_no_payload_id_none(self):
        png = b"\x89PNG\r\n\x1a\nfake"
        data_uri = "data:image/png;base64," + base64.b64encode(png).decode()
        page = mock.Mock()
        page.evaluate.return_value = {
            "candidates": [_img(src=data_uri, nat_w=240, nat_h=80, idx=0)],
            "captcha_input": None,
        }
        page.locator.return_value.nth.return_value.get_attribute.return_value = data_uri
        session = br.BrowserSession(page, mock.Mock(), [], [])
        _, _, _, cap_id = session.capture_captcha([])
        self.assertIsNone(cap_id)


if __name__ == "__main__":
    unittest.main(verbosity=2)
