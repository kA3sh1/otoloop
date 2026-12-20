#!/usr/bin/env python3
"""アプリアイコン(1024x1024 PNG)を標準ライブラリだけで生成する。

リポジトリにはバイナリを置かず、CIビルド時にこのスクリプトで生成する。
"""
import math
import random
import struct
import zlib
from pathlib import Path

S = 1024
rows = [bytearray(S * 3) for _ in range(S)]


def set_px(x, y, rgb):
    if 0 <= x < S and 0 <= y < S:
        rows[y][x * 3:x * 3 + 3] = bytes(rgb)


# 背景グラデーション
for y in range(S):
    t = y / S
    rgb = bytes((int(18 + 40 * t), int(20 + 10 * t), int(38 + 70 * t)))
    rows[y][:] = rgb * S

# 波形バー
random.seed(7)
bars, margin = 24, 140
w = (S - 2 * margin) / bars
for i in range(bars):
    x0 = int(margin + i * w) + 4
    x1 = int(margin + (i + 1) * w) - 4
    h = 140 + 520 * abs(math.sin(i * 0.55)) * (0.55 + 0.45 * random.random())
    y0, y1 = int((S - h) / 2), int((S + h) / 2)
    color = (255, 159, 67) if 10 <= i <= 13 else (240, 242, 255)
    for y in range(y0, y1):
        for x in range(x0, x1):
            set_px(x, y, color)

# ループの円弧（上部に切れ目）
cx = cy = S // 2
for deg10 in range(3000, 6000):  # 300度 -> 240度（上部の切れ目を除く）
    theta = math.radians(deg10 / 10)
    for r in range(353, 388):
        set_px(int(cx + r * math.cos(theta)), int(cy + r * math.sin(theta)),
               (255, 159, 67))

raw = b"".join(b"\x00" + bytes(row) for row in rows)


def chunk(tag, data):
    return (struct.pack(">I", len(data)) + tag + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))


png = (b"\x89PNG\r\n\x1a\n"
       + chunk(b"IHDR", struct.pack(">IIBBBBB", S, S, 8, 2, 0, 0, 0))
       + chunk(b"IDAT", zlib.compress(raw, 9))
       + chunk(b"IEND", b""))

out = Path(__file__).resolve().parent.parent / \
    "OtoLoop/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
out.parent.mkdir(parents=True, exist_ok=True)
out.write_bytes(png)
print(f"wrote {out} ({len(png)} bytes)")
