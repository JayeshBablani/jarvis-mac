#!/bin/bash
# Regenerate Jarvis app icons (original artwork, drawn by generate-icon.py).
# Copyright (c) 2026 Jayesh Bablani. All rights reserved.
#
# On macOS this uses Apple's iconutil to build Resources/AppIcon.icns
# (+ AppIconUltron.icns) from the committed .iconset PNGs. If the PNGs are
# missing it first redraws them with python3+PIL. Off-Mac (no iconutil) it
# falls back to generate-icon.py, which writes the same PNG-entry ICNS
# container layout iconutil produces.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -f Resources/AppIcon.iconset/icon_512x512@2x.png ]; then
  echo "==> Icon PNGs missing; drawing them with python3 + PIL..."
  python3 scripts/generate-icon.py
fi

if command -v iconutil >/dev/null 2>&1; then
  echo "==> iconutil: Resources/AppIcon.icns + AppIconUltron.icns"
  iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
  iconutil -c icns Resources/AppIconUltron.iconset -o Resources/AppIconUltron.icns
else
  echo "==> iconutil not found (not on macOS); python fallback writes .icns"
  python3 scripts/generate-icon.py
fi
ls -lh Resources/AppIcon.icns Resources/AppIconUltron.icns Resources/MenuBarIconTemplate.png
