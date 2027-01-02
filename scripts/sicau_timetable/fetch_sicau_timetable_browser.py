#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""SICAU 教务系统课表抓取（Playwright 版：统一身份认证 + 图形验证码交接）

背景（2027-01 实测，见 .tool/180/REPORT.md）：
  * 主登录页（jiaowu.sicau.edu.cn/web/web/web/index.asp）没有验证码，但大量学生账号
    被服务端策略强制走"微信扫码 / 统一身份认证"，密码直投 check.asp 会在校验密码前被拒。
  * 统一身份认证（川农 e 认证）落在 https://auth.sicau.edu.cn/wui/ 的 Vue SPA 上，
    密码登录页需要"图形验证码"，其图片由 JS 运行时挂到 DOM（<img> 的 data URI），
    静态 HTML 里抓不到；接口 https://auth.sicau.edu.cn/api/v1/captcha 的响应体是
    AES-CBC 加密的 JSON。

本脚本的职责边界：
  1. 用真浏览器（Playwright + 本机 Chrome）走到统一身份认证的密码登录页；
  2. 把图形验证码图片取下来交给用户（存 PNG + 打印绝对路径，可选打印 base64）；
  3. 收下用户输入的验证码，填回页面并提交；
  4. 失败分型（验证码错 / 凭据错 / 策略拦截 / 其它）；
  5. 登录成功后继续抓课表。

本脚本**不做**验证码识别：不 OCR、不猜、不从 alt/title 推断答案。

用法：
  python fetch_sicau_timetable_browser.py --user <学号> --password <密码>
  python fetch_sicau_timetable_browser.py --user <学号> --password <密码> --captcha 1234
  type code.txt | python fetch_sicau_timetable_browser.py --user <学号> --password <密码> --captcha-stdin

退出码：
  0 成功（课表已写成 DSL）
  2 策略拦截（账号被强制扫码/统一身份认证，且本路径仍走不通）
  3 凭据错误（学号/工号或密码不对）
  4 验证码错误（服务端判定用户输入的验证码不对）
  5 验证码环节失败（图片取不到，或用户未提供验证码）
  6 其它未分型的登录失败
  7 运行异常（浏览器启动失败、网络超时等）
"""

import argparse
import base64
import datetime
import hashlib
import json
import os
import sys
from typing import Any, Dict, List, Optional, Tuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

# 复用老脚本的纯函数与常量，保证 Dart 侧 parseDsl 契约不漂移（不复制一份实现）
from fetch_sicau_timetable import (  # noqa: E402
    BASE,
    DEFAULT_SEMESTER,
    DEFAULT_TIMEOUT,
    LOGIN_PAGE,
    fetch_timetable_html,
    filter_online_courses,
    parse_courses,
    to_dsl,
)

# ----------------------------- 退出码 -----------------------------

EXIT_OK = 0
EXIT_POLICY = 2
EXIT_CREDENTIAL = 3
EXIT_CAPTCHA = 4
EXIT_CAPTCHA_STAGE = 5
EXIT_OTHER = 6
EXIT_RUNTIME = 7

EXIT_CODE_HELP = """退出码：
  0 成功（课表已写成 DSL）
  2 策略拦截（账号被强制扫码/统一身份认证）
  3 凭据错误（学号/工号或密码不对）
  4 验证码错误（服务端判定用户输入的验证码不对）
  5 验证码环节失败（图片取不到，或用户未提供验证码）
  6 其它未分型的登录失败
  7 运行异常（浏览器启动失败、网络超时等）"""

# ----------------------------- 站点常量 -----------------------------

SSO_HOST = "https://auth.sicau.edu.cn"
SSO_PAGE = f"{SSO_HOST}/wui/"
CAPTCHA_API = f"{SSO_HOST}/api/v1/captcha"
LOGIN_API = f"{SSO_HOST}/api/v1/cas/login"
# 站点 JS 用 AES-CBC 加密接口响应，key = MD5(requestId + ":sicau-cas")
CAPTCHA_KEY_SUFFIX = ":sicau-cas"

# 验证码图片的"正常"尺寸区间（实测：240x80 原图，显示 120x40）。
# 区间用来把 logo（300x300）、标题图（784x713）、扫码二维码（324x324）挡在外面。
CAPTCHA_MIN_NAT_W = 60
CAPTCHA_MAX_NAT_W = 400
CAPTCHA_MIN_NAT_H = 20
CAPTCHA_MAX_NAT_H = 200
CAPTCHA_MIN_ASPECT = 1.5  # 宽高比下限：验证码是横图（3:1），二维码/图标是正方形

# 装饰性图片的排除依据（alt / class 关键词，忽略大小写）
DECORATIVE_ALT_KEYWORDS = ("logo", "title", "二维码", "扫码", "校徽")
DECORATIVE_CLASS_KEYWORDS = ("imgscan", "logopc", "hero", "qrcode", "qr-code", "avatar")


# ----------------------------- 纯函数：验证码图片挑选 -----------------------------

def _is_decorative(cand: Dict[str, Any]) -> Optional[str]:
    """判断一张候选图是否是装饰图（logo / 标题图 / 扫码二维码 / svg 图标）。

    Returns:
        排除原因字符串；不是装饰图则返回 None。
    """
    src = (cand.get("src") or "").lower()
    alt = (cand.get("alt") or "").lower()
    cls = (cand.get("cls") or "").lower()

    if src.startswith("data:image/svg") or src.endswith(".svg"):
        return "svg-icon"
    if any(k in alt for k in DECORATIVE_ALT_KEYWORDS):
        return f"alt:{alt}"
    if any(k in cls for k in DECORATIVE_CLASS_KEYWORDS):
        return f"class:{cls}"
    return None


def _shape_reject_reason(cand: Dict[str, Any]) -> Optional[str]:
    """按原始尺寸/宽高比判断是否不像验证码图。"""
    nat_w = int(cand.get("nat_w") or 0)
    nat_h = int(cand.get("nat_h") or 0)
    if nat_w < CAPTCHA_MIN_NAT_W or nat_w > CAPTCHA_MAX_NAT_W:
        return f"nat-width:{nat_w}"
    if nat_h < CAPTCHA_MIN_NAT_H or nat_h > CAPTCHA_MAX_NAT_H:
        return f"nat-height:{nat_h}"
    if nat_w / max(nat_h, 1) < CAPTCHA_MIN_ASPECT:
        return f"aspect:{nat_w}x{nat_h}"
    return None


def pick_captcha_image(candidates: List[Dict[str, Any]],
                       input_rect: Optional[Dict[str, float]] = None) -> Optional[Dict[str, Any]]:
    """从页面上的候选 <img> 里挑出图形验证码图。

    判定顺序：
      1. 可见（渲染宽高 > 0）
      2. 不是装饰图（svg 图标 / logo / 标题图 / 扫码二维码）
      3. 尺寸与宽高比落在验证码区间（240x80 这类横图）
      4. 与验证码输入框同行且位于其右侧的优先（邻接判据）

    Args:
        candidates: 每项含 src/alt/cls/nat_w/nat_h/rect{ x, y, w, h }/visible。
        input_rect: 验证码输入框的 rect，用于邻接加权。

    Returns:
        选中的候选（含额外字段 "_why"），没有合适候选时返回 None。
    """
    scored: List[Tuple[int, int, Dict[str, Any]]] = []
    for cand in candidates:
        if not cand.get("visible"):
            continue
        if _is_decorative(cand) is not None:
            continue
        if _shape_reject_reason(cand) is not None:
            continue
        adjacency = 0
        if input_rect:
            rect = cand.get("rect") or {}
            overlap = min(input_rect["y"] + input_rect["h"], rect.get("y", 0) + rect.get("h", 0)) \
                - max(input_rect["y"], rect.get("y", 0))
            if overlap > 0 and rect.get("x", 0) >= input_rect["x"] + input_rect["w"] - 24:
                adjacency = 1
        area = int(cand.get("nat_w") or 0) * int(cand.get("nat_h") or 0)
        scored.append((adjacency, area, cand))

    if not scored:
        return None
    scored.sort(key=lambda t: (t[0], t[1]), reverse=True)
    best = dict(scored[0][2])
    best["_why"] = ("adjacent-to-captcha-input" if scored[0][0] else "only-captcha-shaped-image")
    return best


def describe_captcha_candidates(candidates: List[Dict[str, Any]]) -> List[str]:
    """给每个候选图一句话说明（保留或被排除的理由），用于证据输出。"""
    lines = []
    for i, cand in enumerate(candidates):
        src = (cand.get("src") or "")
        head = src[:48] + ("..." if len(src) > 48 else "")
        reason = _is_decorative(cand) or _shape_reject_reason(cand)
        verdict = f"排除({reason})" if reason else (
            "保留" if cand.get("visible") else "排除(不可见)")
        lines.append(
            f"  img[{i}] {verdict} alt={cand.get('alt')!r} cls={(cand.get('cls') or '')[:40]!r} "
            f"nat={cand.get('nat_w')}x{cand.get('nat_h')} src={head}"
        )
    return lines


# ----------------------------- 纯函数：验证码文件名与输入规范化 -----------------------------

def captcha_filename(out_dir: str, when: Optional[datetime.datetime] = None) -> str:
    """生成验证码图片的绝对路径：<out_dir>/sicau_captcha_<YYYYmmdd_HHMMSS>.png"""
    when = when or datetime.datetime.now()
    stamp = when.strftime("%Y%m%d_%H%M%S")
    return os.path.abspath(os.path.join(out_dir, f"sicau_captcha_{stamp}.png"))


def normalize_captcha(text: str) -> str:
    """规范化用户输入的验证码：去掉所有空白、去掉分隔符、转大写。

    图形验证码通常是 4 位数字或大小写混合的字母，用户可能带空格或小写，
    这里统一成服务端期望的形态（大小写不敏感的字母统一大写）。
    """
    if not text:
        return ""
    cleaned = "".join(ch for ch in text if not ch.isspace())
    cleaned = cleaned.replace("-", "").replace("_", "")
    return cleaned.upper()


# ----------------------------- 纯函数：错误分型 -----------------------------

POLICY_KEYWORDS = ("扫码", "统一身份认证", "必须采用", "微信")
CREDENTIAL_KEYWORDS = ("密码", "用户名", "账号", "学号", "工号", "不存在", "不正确")
CAPTCHA_KEYWORDS = ("验证码",)


def classify_login_failure(message: str) -> Tuple[str, int]:
    """把服务端的失败文案分型。

    Returns:
        (类型, 退出码)；类型 ∈ {captcha, policy, credential, other}。
    """
    msg = (message or "").strip()
    if any(k in msg for k in CAPTCHA_KEYWORDS):
        return "captcha", EXIT_CAPTCHA
    if any(k in msg for k in POLICY_KEYWORDS):
        return "policy", EXIT_POLICY
    if any(k in msg for k in CREDENTIAL_KEYWORDS):
        return "credential", EXIT_CREDENTIAL
    return "other", EXIT_OTHER


# ----------------------------- 纯函数：验证码图片解码 -----------------------------

def decode_data_uri(src: str) -> Optional[bytes]:
    """把 data:image/...;base64,XXXX 还原成原始字节；不是 data URI 时返回 None。"""
    if not src or not src.startswith("data:"):
        return None
    if ";base64," not in src:
        return None
    payload = src.split(";base64,", 1)[1]
    try:
        return base64.b64decode(payload)
    except Exception:
        return None


def decrypt_captcha_payload(payload: Dict[str, Any]) -> Tuple[bytes, str]:
    """解密 /api/v1/captcha 的响应体，取出验证码 PNG 字节与验证码 id。

    站点 JS 的做法：响应体 {"code":200,"data":"<base64 密文>","id":"...","requestId":"..."}，
    key = MD5(requestId + ":sicau-cas") 的 16 字节，IV = 密文前 16 字节，
    AES-CBC 解密后手工去 padding，剩下的是 JSON 字符串（data URI）。

    Args:
        payload: 已解析的响应体 dict。

    Returns:
        (png 字节, 验证码 id)。

    Raises:
        RuntimeError: 依赖缺失或解密失败。
    """
    try:
        from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
    except ImportError as exc:  # pragma: no cover - 环境缺依赖时才走到
        raise RuntimeError(
            "缺少 cryptography 依赖，无法解密验证码接口响应；"
            "请改用 DOM 路径或安装 cryptography"
        ) from exc

    request_id = payload.get("requestId")
    blob = payload.get("data")
    if not request_id or not isinstance(blob, str):
        raise RuntimeError(f"验证码接口响应缺少 requestId/data：{sorted(payload.keys())}")

    key = hashlib.md5((str(request_id) + CAPTCHA_KEY_SUFFIX).encode("utf-8")).digest()
    raw = base64.b64decode(blob)
    if len(raw) <= 16:
        raise RuntimeError("验证码密文长度异常")
    iv, ciphertext = raw[:16], raw[16:]
    decryptor = Cipher(algorithms.AES(key), modes.CBC(iv)).decryptor()
    plain = decryptor.update(ciphertext) + decryptor.finalize()
    pad = plain[-1]
    if 0 < pad <= len(plain):
        plain = plain[:-pad]
    try:
        parsed = json.loads(plain.decode("utf-8"))
    except Exception as exc:
        raise RuntimeError(f"验证码解密结果不是 JSON：{exc}") from exc
    if isinstance(parsed, str):
        data_uri = parsed
    elif isinstance(parsed, dict):
        data_uri = parsed.get("data") or ""
    else:
        raise RuntimeError(f"验证码解密结果类型异常：{type(parsed).__name__}")
    png = decode_data_uri(data_uri)
    if not png:
        raise RuntimeError("验证码解密结果里没有图片 data URI")
    return png, str(payload.get("id") or "")


# ----------------------------- 纯函数：cookie 搬运 -----------------------------

def cookies_to_session(cookies: List[Dict[str, Any]], session) -> None:
    """把浏览器上下文的 cookie 搬到 requests.Session（复用老脚本的抓课表函数）。"""
    for c in cookies:
        try:
            session.cookies.set(
                c["name"], c["value"],
                domain=c.get("domain", ""), path=c.get("path", "/"),
            )
        except Exception:
            continue


# ----------------------------- 纯函数：机器可读交接 -----------------------------

def captcha_handoff_json(png: bytes, captcha_id: Optional[str],
                         png_path: str, source: str) -> Dict[str, Any]:
    """组装「验证码交接」的机器可读 JSON（fr #181 --emit-captcha-json）。

    上层（App 桌面端 / nx-kv 面板 / 任意脚本）读这个 JSON 就能把验证码图渲染给
    用户，再把用户输入的验证码经 --captcha / --captcha-stdin 喂回同一进程。

    字段与 App 侧后端 428 契约同名（captcha_image_base64 / captcha_id），
    DOM 路径拿不到 id 时 captcha_id 为 None（页面内由站点 JS 自行管理）。
    不含任何凭据。
    """
    return {
        "captcha_image_base64": base64.b64encode(png).decode("ascii"),
        "captcha_id": captcha_id,
        "captcha_png_path": os.path.abspath(png_path),
        "captcha_bytes": len(png),
        "captcha_source": source,
    }


def write_captcha_json(path: str, payload: Dict[str, Any]) -> None:
    """把交接 JSON 写到 path（目录不存在则创建）；失败抛 OSError 交给主流程分型。"""
    os.makedirs(os.path.dirname(os.path.abspath(path)) or ".", exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False, indent=2)


# ----------------------------- 浏览器流程 -----------------------------

def _js_collect_candidates() -> str:
    """在页面里枚举 <img> 与可见的验证码输入框。"""
    return """() => {
        const vis = el => {
            const r = el.getBoundingClientRect();
            return r.width > 0 && r.height > 0;
        };
        const rectOf = el => {
            const r = el.getBoundingClientRect();
            return {x: r.x, y: r.y, w: r.width, h: r.height};
        };
        const inputs = Array.from(document.querySelectorAll('input')).filter(i => {
            const ph = i.placeholder || '';
            return ph.indexOf('验证码') >= 0 && ph.indexOf('短信') < 0 && vis(i);
        });
        const pw = Array.from(document.querySelectorAll('input[type=password]')).find(vis);
        let cap = null;
        if (inputs.length) {
            if (pw) {
                const pr = pw.getBoundingClientRect();
                cap = inputs.slice().sort(
                    (a, b) => Math.abs(a.getBoundingClientRect().y - pr.y)
                             - Math.abs(b.getBoundingClientRect().y - pr.y)
                )[0];
            } else {
                cap = inputs[0];
            }
        }
        const candidates = [];
        Array.from(document.querySelectorAll('img')).forEach((im, idx) => {
            candidates.push({
                idx: idx,
                src: im.getAttribute('src') || '',
                alt: im.getAttribute('alt') || '',
                cls: im.getAttribute('class') || '',
                nat_w: im.naturalWidth,
                nat_h: im.naturalHeight,
                rect: rectOf(im),
                visible: vis(im),
            });
        });
        return {
            captcha_input: cap ? {ph: cap.placeholder, rect: rectOf(cap)} : null,
            candidates: candidates,
        };
    }"""


def _js_click_login() -> str:
    """点"登录"按钮：取与可见密码框同行的那个可见登录按钮。"""
    return """() => {
        const vis = el => {
            const r = el.getBoundingClientRect();
            return r.width > 0 && r.height > 0;
        };
        const pw = Array.from(document.querySelectorAll('input[type=password]')).find(vis);
        const pr = pw ? pw.getBoundingClientRect() : null;
        const btns = Array.from(document.querySelectorAll('button')).filter(b => {
            const t = (b.textContent || '').replace(/\\s+/g, '');
            return t === '登录' && vis(b);
        });
        if (!btns.length) return 'no-visible-login-button';
        let target = btns[0];
        if (pr) {
            target = btns.slice().sort(
                (a, b) => Math.abs(a.getBoundingClientRect().y - pr.y)
                         - Math.abs(b.getBoundingClientRect().y - pr.y)
            )[0];
        }
        target.click();
        return 'clicked:' + (target.textContent || '').trim();
    }"""


class BrowserSession:
    """把 Playwright 的一小段流程包起来，方便在测试里 mock。"""

    def __init__(self, page, context, console_errors: List[Dict[str, str]],
                 page_errors: List[Dict[str, str]]):
        self.page = page
        self.context = context
        self.console_errors = console_errors
        self.page_errors = page_errors

    # -- 打开统一身份认证密码登录页 --
    def open_password_login_page(self, timeout_ms: int) -> None:
        page = self.page
        page.goto(LOGIN_PAGE, timeout=timeout_ms, wait_until="domcontentloaded")
        page.evaluate("""() => {
            const b = Array.from(document.querySelectorAll('button'))
                .find(x => (x.textContent || '').indexOf('统一身份认证') >= 0);
            if (b) b.click();
        }""")
        try:
            page.wait_for_url("**/wui/**", timeout=timeout_ms)
        except Exception:
            pass
        page.wait_for_timeout(2500)
        page.evaluate("""() => {
            const t = Array.from(document.querySelectorAll('*')).find(
                x => x.children.length === 0 && (x.textContent || '').trim() === '密码登录');
            if (t) t.click();
        }""")
        page.wait_for_timeout(3000)

    # -- 取验证码图片 --
    def capture_captcha(self, network_payloads: List[Dict[str, Any]]
                        ) -> Tuple[bytes, str, List[str], Optional[str]]:
        """取图形验证码图片。

        优先 DOM（<img> 的 data URI），DOM 不通则退回网络拦截（/api/v1/captcha 的
        加密响应，解密后拿 data URI）。两条路都不通则抛 RuntimeError。

        Returns:
            (png 字节, 来源说明, 候选图说明行, 验证码 id 或 None)
        """
        info = self.page.evaluate(_js_collect_candidates())
        candidates = info.get("candidates") or []
        input_rect = (info.get("captcha_input") or {}).get("rect")
        note_lines = describe_captcha_candidates(candidates)

        chosen = pick_captcha_image(candidates, input_rect)
        if chosen is not None:
            src = self.page.locator("img").nth(int(chosen["idx"])).get_attribute("src") or ""
            png = decode_data_uri(src)
            if png:
                note_lines.append(f"  => 选中：DOM <img> data URI，原始尺寸 "
                                  f"{chosen.get('nat_w')}x{chosen.get('nat_h')}，"
                                  f"判定依据 {chosen.get('_why')}")
                # DOM 命中时仍尝试从拦截到的 /api/v1/captcha 响应里拿外层 id，
                # 供机器可读交接（站点 JS 用它做登录 uuid）。
                net_id = next((str(p.get("id")) for p in reversed(network_payloads)
                              if p.get("id")), None)
                return png, "dom-img-data-uri", note_lines, net_id
            note_lines.append("  => DOM 候选的 src 不是 data URI，尝试网络拦截兜底")

        for payload in reversed(network_payloads):
            try:
                png, cap_id = decrypt_captcha_payload(payload)
            except Exception as exc:
                note_lines.append(f"  => 网络响应解密失败：{exc}")
                continue
            note_lines.append(
                f"  => 选中：网络响应 {CAPTCHA_API}（AES-CBC 解密），"
                f"{len(png)} 字节"
            )
            return png, "network-api-decrypted", note_lines, (cap_id or None)

        raise RuntimeError(
            "未能取得图形验证码图片：DOM 里没有符合尺寸/宽高比判据的图，"
            "网络拦截也没拿到可解密的 /api/v1/captcha 响应。"
            f"候选图情况：\n" + "\n".join(note_lines)
        )

    # -- 填表并提交 --
    def submit_login(self, user: str, password: str, captcha: str, timeout_ms: int) -> str:
        page = self.page
        page.locator("#name:visible").first.fill(user)
        page.locator("#password:visible").first.fill(password)
        page.locator("input[placeholder='请输入验证码']:visible").first.fill(captcha)
        result = page.evaluate(_js_click_login())
        page.wait_for_timeout(5000)
        return result

    def read_toast(self) -> str:
        return self.page.evaluate("""() => {
            const els = document.querySelectorAll('.el-message__content, .el-message');
            for (const el of els) {
                const t = (el.innerText || '').trim();
                if (t) return t;
            }
            return '';
        }""")

    def wait_for_jiaowu(self, timeout_ms: int) -> bool:
        # 注意：认证页自身的 URL 就带着 service=https%3A%2F%2Fjiaowu.sicau.edu.cn...，
        # 用通配符 **jiaowu** 会立刻误判成功，必须用"以教务域开头"的谓词。
        try:
            self.page.wait_for_url(
                lambda url: url.startswith("https://jiaowu.sicau.edu.cn"),
                timeout=timeout_ms,
            )
            return True
        except Exception:
            return False


# ----------------------------- 主流程 -----------------------------

def _build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        description="SICAU 教务课表抓取（统一身份认证 + 图形验证码交接）",
        epilog=EXIT_CODE_HELP,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    p.add_argument("--user", required=True, help="学号/工号")
    p.add_argument("--password", required=True, help="密码")
    p.add_argument("--semester", default=DEFAULT_SEMESTER, help="学期，如 2026-2027-1")
    p.add_argument("--output", "-o", default="timetable.dsl", help="DSL 输出文件路径")
    p.add_argument("--json-output", default=None, help="可选，结构化 JSON 输出路径")
    p.add_argument("--debug-html", default=None, help="解析失败时保存原始 HTML 到该路径")
    p.add_argument("--include-online", action="store_true", help="保留线上课（默认过滤）")
    p.add_argument("--timeout", type=int, default=DEFAULT_TIMEOUT,
                   help=f"单次请求/页面超时秒数（默认 {DEFAULT_TIMEOUT}；校外公网实测登录页需 20-50s）")
    p.add_argument("--captcha", default=None, help="直接给出图形验证码答案（非交互）")
    p.add_argument("--captcha-stdin", action="store_true", help="从标准输入读取图形验证码答案")
    p.add_argument("--captcha-out", default=None,
                   help="验证码图片输出目录（默认与 --output 同目录）")
    p.add_argument("--captcha-base64", action="store_true",
                   help="额外把验证码图片的 base64 打到 stdout（便于上层/ App 传输）")
    p.add_argument("--emit-captcha-json", default=None, metavar="PATH",
                   help="机器可读交接（fr #181）：取到验证码后把 "
                        "{captcha_image_base64, captcha_id, captcha_png_path, "
                        "captcha_bytes, captcha_source} 写到该 JSON 文件；"
                        "上层渲染图片收用户输入后，用 --captcha / --captcha-stdin "
                        "重新调用本脚本完成登录")
    p.add_argument("--headful", action="store_true", help="显示浏览器窗口（默认无头）")
    p.add_argument("--keep-open", action="store_true", help="结束后不关闭浏览器（调试用）")
    p.add_argument("--log", default=None, help="可选，把本次运行的证据日志写到这个文件")
    return p


def _read_captcha(args) -> str:
    """按 --captcha / --captcha-stdin / 交互提示 的顺序取用户输入的验证码。"""
    if args.captcha is not None:
        return normalize_captcha(args.captcha)
    if args.captcha_stdin:
        line = sys.stdin.readline()
        if not line:
            return ""
        return normalize_captcha(line)
    if not sys.stdin.isatty():
        # 非交互环境（管道/CI）：没有可用的输入源，如实报错而不是挂住
        return ""
    try:
        raw = input("请输入图片中的验证码（直接回车放弃）：")
    except EOFError:
        return ""
    return normalize_captcha(raw)


def _write_log(path: Optional[str], payload: Dict[str, Any]) -> None:
    if not path:
        return
    try:
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(payload, f, ensure_ascii=False, indent=2)
    except OSError as exc:
        print(f"[日志] 写入 {path} 失败：{exc}", file=sys.stderr)


def main() -> int:
    args = _build_parser().parse_args()
    timeout_ms = int(args.timeout * 1000)

    captcha_out_dir = args.captcha_out or os.path.dirname(os.path.abspath(args.output)) or "."
    os.makedirs(captcha_out_dir, exist_ok=True)

    try:
        from playwright.sync_api import sync_playwright
    except ImportError:
        print("缺少依赖，请先运行： pip install playwright（并确保本机装了 Chrome）",
              file=sys.stderr)
        return EXIT_RUNTIME

    console_errors: List[Dict[str, str]] = []
    page_errors: List[Dict[str, str]] = []
    captcha_payloads: List[Dict[str, Any]] = []
    login_results: List[Dict[str, Any]] = []
    evidence: Dict[str, Any] = {"console_errors": [], "page_errors": [],
                                "captcha_payloads": [], "login_results": []}

    try:
        with sync_playwright() as pw:
            browser = pw.chromium.launch(
                channel="chrome",
                headless=not args.headful,
                args=["--no-sandbox", "--disable-dev-shm-usage"],
            )
            context = browser.new_context(viewport={"width": 1400, "height": 1000})
            page = context.new_page()

            page.on("console", lambda m: console_errors.append(
                {"url": page.url, "type": m.type, "text": m.text[:200]})
                if m.type in ("error", "warning") else None)
            page.on("pageerror", lambda e: page_errors.append(
                {"url": page.url, "text": str(e)[:200]}))

            def on_response(resp):
                url = resp.url
                if "/api/v1/captcha" in url:
                    try:
                        body = resp.body()
                    except Exception:
                        return
                    try:
                        captcha_payloads.append(json.loads(body.decode("utf-8")))
                    except Exception:
                        pass
                elif "/api/v1/cas/login" in url:
                    try:
                        body = resp.body()
                    except Exception:
                        return
                    try:
                        obj = json.loads(body.decode("utf-8"))
                    except Exception:
                        obj = {"raw": body[:200].decode("utf-8", "replace")}
                    login_results.append(obj)

            page.on("response", on_response)

            session = BrowserSession(page, context, console_errors, page_errors)

            print(f"[1/5] 打开 SICAU 登录页并进入统一身份认证（用户 {args.user}） ...")
            session.open_password_login_page(timeout_ms)
            if "auth.sicau.edu.cn" not in page.url:
                print("[失败] 未跳转到统一身份认证页面（auth.sicau.edu.cn），"
                      "当前地址：" + page.url, file=sys.stderr)
                return EXIT_RUNTIME
            print(f"      已到达 {page.url}")

            print("[2/5] 定位图形验证码图片 ...")
            png, source, note_lines, captcha_id = session.capture_captcha(captcha_payloads)
            for line in note_lines:
                print(line)
            captcha_path = captcha_filename(captcha_out_dir)
            with open(captcha_path, "wb") as f:
                f.write(png)
            print(f"      验证码图片已保存（来源：{source}，{len(png)} 字节）")
            print(f"      绝对路径：{captcha_path}")
            if args.captcha_base64:
                print(f"CAPTCHA_BASE64:{base64.b64encode(png).decode('ascii')}")
            if args.emit_captcha_json:
                handoff = captcha_handoff_json(png, captcha_id, captcha_path, source)
                try:
                    write_captcha_json(args.emit_captcha_json, handoff)
                    print(f"      交接 JSON 已写入 "
                          f"{os.path.abspath(args.emit_captcha_json)}")
                except OSError as exc:
                    print(f"[失败] 交接 JSON 写入失败：{exc}", file=sys.stderr)
                    return EXIT_RUNTIME

            print("[3/5] 请打开该图片查看验证码并输入 ...")
            captcha = _read_captcha(args)
            if not captcha:
                print("[失败] 未提供验证码输入（用 --captcha / --captcha-stdin 或交互输入）",
                      file=sys.stderr)
                evidence.update({
                    "captcha_path": captcha_path, "captcha_source": source,
                    "captcha_id": captcha_id,
                    "captcha_bytes": len(png), "captcha_notes": note_lines,
                })
                _write_log(args.log, evidence)
                return EXIT_CAPTCHA_STAGE

            print("[4/5] 提交账号密码与验证码 ...")
            session.submit_login(args.user, args.password, captcha, timeout_ms)
            toast = session.read_toast()
            api_msg = ""
            api_code: Any = None
            if login_results:
                last = login_results[-1]
                api_msg = str(last.get("msg") or "")
                api_code = last.get("code")
            message = api_msg or toast
            evidence.update({
                "captcha_path": captcha_path, "captcha_source": source,
                "captcha_id": captcha_id,
                "captcha_bytes": len(png), "captcha_notes": note_lines,
                "api_code": api_code, "api_msg": api_msg, "toast": toast,
                "page_url_after_submit": page.url,
            })

            if api_code == 200:
                # 接口说成功：等页面跳回教务系统（跳不过去也算失败）
                if not session.wait_for_jiaowu(timeout_ms):
                    print("[失败] 登录接口返回成功但没有跳回教务系统，"
                          f"当前地址：{page.url}", file=sys.stderr)
                    evidence["login_result"] = "no-redirect"
                    evidence.update({"console_errors": console_errors,
                                     "page_errors": page_errors})
                    _write_log(args.log, evidence)
                    return EXIT_OTHER
                print("      登录成功，已回到教务系统 ✓")
            else:
                # 接口没抓到或返回失败：给一小段窗口确认真的没跳转，再按文案分型
                if session.wait_for_jiaowu(min(8000, timeout_ms)):
                    print("      登录成功，已回到教务系统 ✓")
                else:
                    kind, code = classify_login_failure(message)
                    print(f"[失败] 服务端提示：{message or '(空)'}（分类：{kind}）",
                          file=sys.stderr)
                    evidence.update({"login_result": kind,
                                     "console_errors": console_errors,
                                     "page_errors": page_errors})
                    _write_log(args.log, evidence)
                    return code

            print(f"[5/5] 抓取 {args.semester} 学期课表 ...")
            import requests
            from fetch_sicau_timetable import HEADERS

            req_session = requests.Session()
            req_session.headers.update(HEADERS)
            cookies_to_session(context.cookies(), req_session)
            html = fetch_timetable_html(req_session, args.semester, timeout=args.timeout)
            courses = parse_courses(html, debug_html_path=args.debug_html)
            kept, dropped = filter_online_courses(courses, skip=not args.include_online)
            dsl = to_dsl(kept)
            with open(args.output, "w", encoding="utf-8") as f:
                f.write(dsl)
            print(f"      解析到 {len(courses)} 门课程，过滤线上课 {len(dropped)} 门，"
                  f"DSL 已写入 {os.path.abspath(args.output)} ✓")

            if args.json_output:
                with open(args.json_output, "w", encoding="utf-8") as f:
                    json.dump(kept, f, ensure_ascii=False, indent=2)

            if args.keep_open:
                print("      --keep-open：浏览器保持打开，按 Ctrl+C 结束")
                try:
                    while True:
                        page.wait_for_timeout(1000)
                except KeyboardInterrupt:
                    pass

            evidence.update({
                "console_errors": console_errors,
                "page_errors": page_errors,
                "login_results": login_results,
                "output": os.path.abspath(args.output),
                "courses": len(courses),
                "dropped": len(dropped),
            })
            _write_log(args.log, evidence)
            return EXIT_OK
    except Exception as exc:
        print(f"[运行异常] {type(exc).__name__}: {exc}", file=sys.stderr)
        evidence.update({"exception": f"{type(exc).__name__}: {exc}",
                         "console_errors": console_errors, "page_errors": page_errors})
        _write_log(args.log, evidence)
        return EXIT_RUNTIME


if __name__ == "__main__":
    sys.exit(main())
