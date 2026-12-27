#!/usr/bin/env python3
"""生成 NodeBar 的应用图标（AppIcon.icns）。

设计意图
--------
深蓝圆角方块 + 一支绿→青渐变的粗箭头，取「直达」之意，对应本程序最关心的
「Tailscale 打洞成功、链路直连」。单主体构图在 16px 缩略图下仍是一个可辨识的
箭头，不会退化成无意义的色块。

几何依据
--------
macOS Big Sur 之后的图标网格：1024 画布中内容区 824x824，圆角半径 185.4，
即 content = 0.8047 * size、radius = 0.225 * content。所有坐标均以 contents
区的比例表示，因此可无损缩放到任意尺寸。

用法
----
    python3 tools/make_icon.py            # 生成 Resources/AppIcon.icns
    python3 tools/make_icon.py --preview  # 额外输出 1024 PNG 便于肉眼检查
"""

import os
import subprocess
import sys

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ICONSET_DIR = os.path.join(ROOT, "build", "AppIcon.iconset")
OUT_ICNS = os.path.join(ROOT, "Resources", "AppIcon.icns")
OUT_PREVIEW = os.path.join(ROOT, "build", "AppIcon-preview.png")

CONTENT_RATIO = 824.0 / 1024.0
CORNER_RATIO = 185.4 / 824.0

ARROW_X0 = 0.155
ARROW_TIP_X = 0.845
ARROW_HEAD_LEN = 0.255
ARROW_HALF = 0.085
ARROW_HEAD_HALF = 0.212

BG_TOP = (38, 70, 112)
BG_BOTTOM = (13, 24, 40)
ARROW_LEFT = (52, 211, 153)
ARROW_RIGHT = (34, 211, 238)

SUPERSAMPLE = 4


def optical_scale(size):
    """小尺寸光学补偿：缩略图下细节会被稀释，适当加粗笔画以维持识别度。"""
    if size >= 64:
        return 1.0
    if size >= 32:
        return 1.10
    return 1.22


ICONSET_SPECS = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def vertical_gradient(size, top, bottom):
    grad = Image.new("RGBA", (1, size))
    for y in range(size):
        grad.putpixel((0, y), lerp(top, bottom, y / max(1, size - 1)) + (255,))
    return grad.resize((size, size), Image.NEAREST)


def horizontal_gradient(size, left, right, x_start, x_end):
    grad = Image.new("RGBA", (1, size))
    span = max(1.0, float(x_end - x_start))
    for x in range(size):
        t = min(1.0, max(0.0, (x - x_start) / span))
        grad.putpixel((0, x), lerp(left, right, t) + (255,))
    return grad.resize((size, size), Image.NEAREST)


def render(size):
    """按目标像素尺寸渲染，内部 4x 超采样后降采样，保证小尺寸边缘干净。"""
    s = size * SUPERSAMPLE
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))

    margin = s * (1.0 - CONTENT_RATIO) / 2.0
    content = s * CONTENT_RATIO
    corner = content * CORNER_RATIO

    plate_mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(plate_mask).rounded_rectangle(
        [margin, margin, s - margin - 1, s - margin - 1],
        radius=corner,
        fill=255,
    )
    img.paste(vertical_gradient(s, BG_TOP, BG_BOTTOM), (0, 0), plate_mask)

    cy = margin + content * 0.5
    boost = optical_scale(size)
    x0 = margin + content * ARROW_X0
    tip = margin + content * ARROW_TIP_X
    neck = tip - content * ARROW_HEAD_LEN
    half = content * ARROW_HALF * boost
    head_half = content * ARROW_HEAD_HALF * boost

    arrow_mask = Image.new("L", (s, s), 0)
    am = ImageDraw.Draw(arrow_mask)
    am.ellipse([x0, cy - half, x0 + 2 * half, cy + half], fill=255)
    am.rectangle([x0 + half, cy - half, neck, cy + half], fill=255)
    am.polygon([(neck, cy - head_half), (tip, cy), (neck, cy + head_half)], fill=255)

    arrow_paint = horizontal_gradient(s, ARROW_LEFT, ARROW_RIGHT, x0, tip)
    img.paste(arrow_paint, (0, 0), arrow_mask)

    return img.resize((size, size), Image.LANCZOS)


def main():
    preview = "--preview" in sys.argv

    os.makedirs(ICONSET_DIR, exist_ok=True)
    os.makedirs(os.path.dirname(OUT_ICNS), exist_ok=True)

    cache = {}
    for size, filename in ICONSET_SPECS:
        if size not in cache:
            cache[size] = render(size)
        cache[size].save(os.path.join(ICONSET_DIR, filename))
    print("已渲染 %d 个 iconset 切片 -> %s" % (len(ICONSET_SPECS), ICONSET_DIR))

    subprocess.run(["iconutil", "-c", "icns", ICONSET_DIR, "-o", OUT_ICNS], check=True)
    print("已生成 %s (%d bytes)" % (OUT_ICNS, os.path.getsize(OUT_ICNS)))

    if preview:
        if 1024 not in cache:
            cache[1024] = render(1024)
        cache[1024].save(OUT_PREVIEW)
        print("预览图 -> %s" % OUT_PREVIEW)


if __name__ == "__main__":
    main()
