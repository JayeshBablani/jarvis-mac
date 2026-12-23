#!/usr/bin/env python3
"""Rebuild .icns files from the committed iconset PNGs (v0.6.0 icon).

The professional icon artwork lives in Resources/AppIcon.iconset and
Resources/AppIconUltron.iconset. This script NEVER redraws artwork;
it only packs the existing PNGs into .icns containers, so it cannot
overwrite the new icon with old art.
"""
import os, struct, sys

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "Resources")
ENTRIES = [  # (icns type, iconset filename)
    (b"icp4", "icon_16x16.png"), (b"icp5", "icon_16x16@2x.png"),
    (b"ic11", "icon_16x16@2x.png"), (b"ic12", "icon_32x32@2x.png"),
    (b"ic07", "icon_128x128.png"), (b"ic13", "icon_128x128@2x.png"),
    (b"ic08", "icon_256x256.png"), (b"ic14", "icon_256x256@2x.png"),
    (b"ic09", "icon_512x512.png"), (b"ic10", "icon_512x512@2x.png"),
]

def pack(iconset, out):
    chunks = b""
    for typ, name in ENTRIES:
        path = os.path.join(ROOT, iconset, name)
        with open(path, "rb") as f:
            data = f.read()
        chunks += typ + struct.pack(">I", len(data) + 8) + data
    with open(os.path.join(ROOT, out), "wb") as f:
        f.write(b"icns" + struct.pack(">I", len(chunks) + 8) + chunks)
    print("packed", out)

if __name__ == "__main__":
    pack("AppIcon.iconset", "AppIcon.icns")
    pack("AppIconUltron.iconset", "AppIconUltron.icns")
