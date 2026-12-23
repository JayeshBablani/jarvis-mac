#!/usr/bin/env python3
"""Pack Jay's FINAL icon (Design 17 filled) as the Jarvis macOS icon.

Source: particle-ring arc reactor + gold accent, full-bleed dark, no
white outline — confirmed final by Jay 2026-12-24 after 20 designs.
Output: Resources/AppIcon-master-1024.png (824/1024 squircle, transparent
corners = exact Dock look), AppIcon.iconset/*, AppIcon.icns, plus red
Ultron variant from same art. Menu-bar template untouched.
"""
import glob, os, struct
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.join(os.path.dirname(__file__), "..", "Resources")
SRC = os.path.join(ROOT, "icon-candidates",
    "media-generation-edit-the-first-image-fill-the-0-f3198d36-52ce-44a4-ba98-ef570605e019.webp")  # Design 17 filled — Jay FINAL
SIZES = [(16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
         (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
         (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
         (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
         (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png")]
ENTRIES = [(b"icp4", "icon_16x16.png"), (b"icp5", "icon_16x16@2x.png"),
           (b"ic11", "icon_16x16@2x.png"), (b"ic12", "icon_32x32@2x.png"),
           (b"ic07", "icon_128x128.png"), (b"ic13", "icon_128x128@2x.png"),
           (b"ic08", "icon_256x256.png"), (b"ic14", "icon_256x256@2x.png"),
           (b"ic09", "icon_512x512.png"), (b"ic10", "icon_512x512@2x.png")]

def squircle_mask(size=824, ss=4):
    """Apple-style squircle (superellipse n=5), supersampled."""
    n = size * ss
    m = Image.new("L", (n, n), 0)
    px = m.load()
    half = n / 2
    for y in range(n):
        dy = abs((y + 0.5 - half) / half) ** 5
        if dy >= 1: continue
        xmax = (1 - dy) ** 0.2 * half
        x0, x1 = int(half - xmax), int(half + xmax)
        for x in range(x0, x1): px[x, y] = 255
    return m.resize((size, size), Image.LANCZOS)

def master(art):
    art = art.resize((824, 824), Image.LANCZOS).convert("RGBA")
    art.putalpha(squircle_mask())
    canvas = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    canvas.alpha_composite(art, (100, 100))
    return canvas

def ultron(img):
    """Cyan core -> red: swap R/B where blue dominates (glow only)."""
    r, g, b, a = img.split()
    px_r, px_b = r.load(), b.load()
    w, h = img.size
    for y in range(h):
        for x in range(w):
            if px_b[x, y] > px_r[x, y] + 20:
                px_r[x, y], px_b[x, y] = px_b[x, y], px_r[x, y] // 2
    return Image.merge("RGBA", (r, g, b, a))

def emit(img, name):
    img.save(os.path.join(ROOT, f"{name}-master-1024.png"))
    d = os.path.join(ROOT, f"{name}.iconset"); os.makedirs(d, exist_ok=True)
    for px, fn in SIZES:
        img.resize((px, px), Image.LANCZOS).save(os.path.join(d, fn))
    chunks = b""
    for typ, fn in ENTRIES:
        data = open(os.path.join(d, fn), "rb").read()
        chunks += typ + struct.pack(">I", len(data) + 8) + data
    with open(os.path.join(ROOT, f"{name}.icns"), "wb") as f:
        f.write(b"icns" + struct.pack(">I", len(chunks) + 8) + chunks)

art = Image.open(SRC).convert("RGB")
m = master(art)
emit(m, "AppIcon")
emit(ultron(m), "AppIconUltron")
print("packed", SRC)
