#!/usr/bin/env python3
"""从 Resources/AppIcon.png 打包 macOS 图标。--preview 同时导出 PNG 预览。"""

import argparse
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
MASTER = ROOT / "Resources/AppIcon.png"
ICONSET = ROOT / "build/AppIcon.iconset"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preview", action="store_true")
    args = parser.parse_args()

    ICONSET.mkdir(parents=True, exist_ok=True)
    for points in (16, 32, 128, 256, 512):
        for scale, suffix in ((1, ""), (2, "@2x")):
            pixels = points * scale
            target = ICONSET / f"icon_{points}x{points}{suffix}.png"
            if pixels == 1024:
                shutil.copyfile(MASTER, target)
            else:
                subprocess.run(
                    ["sips", "-Z", str(pixels), MASTER, "--out", target],
                    check=True, stdout=subprocess.DEVNULL,
                )

    output = MASTER.with_suffix(".icns")
    subprocess.run(["iconutil", "-c", "icns", ICONSET, "-o", output], check=True)
    print(f"已生成 {output}")
    if args.preview:
        preview = ROOT / "build/AppIcon-preview.png"
        shutil.copyfile(MASTER, preview)
        print(f"预览图 {preview}")


if __name__ == "__main__":
    main()
