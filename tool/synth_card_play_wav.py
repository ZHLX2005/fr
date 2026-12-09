# -*- coding: utf-8 -*-
"""合成「出牌」音效 assets/audio/cardPlay.wav（16-bit / 44.1kHz / 单声道）。

为什么是合成而不是找素材：斗地主模块此前完全没有出牌提示音，而牌桌音效
只需要一段 0.16s 的「纸张拍击」短音，用确定性公式合成即可复现、可调参，
也不引入任何第三方音频授权问题。

三段叠加（全部确定性，随机种子固定）：
  1. 起音 click  —— 2.4kHz 正弦 12 个采样，模拟牌角磕到桌面；
  2. 纸张噪声    —— 一阶高通后的白噪声，指数衰减（tau 18ms），
                    在 50ms 处再叠一次更轻的「搓牌」尾音（tau 12ms）；
  3. 低频拍击    —— 190→70Hz 下扫正弦（相位积分，tau 30ms），给声音「肉感」。

用法：python tool/synth_card_play_wav.py [输出路径]
"""

import math
import os
import random
import struct
import sys
import wave

SR = 44100
DUR = 0.16
SEED = 20261210


def synth():
    random.seed(SEED)
    n = int(SR * DUR)
    out = []
    lp = 0.0
    phase = 0.0
    for i in range(n):
        t = i / SR

        # 1) 起音 click
        click = 0.5 * math.sin(2 * math.pi * 2400 * t) if i < 12 else 0.0

        # 2) 纸张噪声（一阶高通：white - 低通）
        white = random.uniform(-1.0, 1.0)
        hp = white - lp
        lp = lp + 0.35 * (white - lp)
        noise = hp * (0.9 * math.exp(-t / 0.018))
        if t >= 0.05:
            noise += hp * (0.35 * math.exp(-(t - 0.05) / 0.012))

        # 3) 低频拍击（频率下扫，相位积分避免啁啾）
        f = 190.0 * math.exp(-t / 0.05) + 70.0
        phase += 2 * math.pi * f / SR
        thump = 0.55 * math.sin(phase) * math.exp(-t / 0.03)

        out.append(click + noise + thump)

    # 尾部 10ms 淡出，避免截断爆音
    fade = int(SR * 0.01)
    for i in range(fade):
        out[n - 1 - i] *= i / fade

    peak = max(abs(s) for s in out) or 1.0
    scale = 0.89 / peak
    return b"".join(
        struct.pack("<h", int(max(-1.0, min(1.0, s * scale)) * 32767))
        for s in out
    )


def main():
    default = os.path.join("assets", "audio", "cardPlay.wav")
    path = sys.argv[1] if len(sys.argv) > 1 else default
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    data = synth()
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(data)
    print(f"wrote {path}: {len(data)} bytes, {DUR}s @ {SR}Hz mono")


if __name__ == "__main__":
    main()
