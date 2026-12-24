#!/bin/bash
# Build Jarvis.app on Jay's Mac. Free: no Apple Developer account needed.
#
# Copyright (c) 2026 Jayesh Bablani. All rights reserved.
# Proprietary — personal use only. See LICENSE.
# Bundle ID: com.jayeshbablani.jarvis · Version: 0.8.0 (Resources/Info.plist)
#
# Signing: ./sign.sh signs as "Jayesh Bablani" (self-signed certificate in
# the login Keychain, one-time setup in docs/SIGNING.md). If that identity
# does not exist yet, sign.sh falls back to ad-hoc signing and says so
# loudly. A stable identity keeps macOS privacy grants across rebuilds.
#
# Usage:
#   ./build.sh            build build/Jarvis.app
#   ./build.sh --install  build and copy to /Applications
#   ./build.sh --zip      build and zip to build/Jarvis.zip
#   ./build.sh --dmg      build and create build/Jarvis.dmg (installer)
set -euo pipefail
trap 'echo "::error::build.sh failed at line $LINENO: $BASH_COMMAND"' ERR

cd "$(dirname "$0")"

if ! command -v swift >/dev/null 2>&1; then
  echo "Swift toolchain not found."
  echo "Install the free Xcode Command Line Tools first:"
  echo "  xcode-select --install"
  echo "Then run ./build.sh again."
  exit 1
fi

# Double-check gate (docs/DOUBLE_CHECK.md): the full compiler output goes
# to build/last-build.log so Jay never has to copy a giant terminal dump.
# On failure ONLY the 'error:' lines are printed, plus the log path.
mkdir -p build
BUILD_LOG="build/last-build.log"
echo "==> Building (release)... (full log: $BUILD_LOG)"
if ! swift build -c release >"$BUILD_LOG" 2>&1; then
  echo ""
  echo "BUILD FAILED — sirf asli errors ye hain (warnings ignore karo):"
  echo "----------------------------------------------------------------"
  grep -E 'error:' "$BUILD_LOG" || echo "(koi 'error:' line nahi mili — poora log dekho)"
  echo "----------------------------------------------------------------"
  echo "Poora log: $(pwd)/$BUILD_LOG"
  echo "Bas upar wali error lines bhej do, poora terminal copy mat karo."
  exit 1
fi
WARNINGS="$(grep -c 'warning:' "$BUILD_LOG" || true)"
echo "    Build OK. ($WARNINGS warnings log me hain — build rokne wali nahi.)"

BIN_PATH="$(swift build -c release --show-bin-path)/JarvisMac"
if [ ! -f "$BIN_PATH" ]; then
  echo "Build finished but binary not found at: $BIN_PATH"
  exit 1
fi

APP_DIR="build/Jarvis.app"
echo "==> Assembling $APP_DIR ..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/JarvisMac"
cp "Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
# App icon (Info.plist CFBundleIconFile=AppIcon) + Ultron variant + menu-bar
# template. Regenerate the .icns with iconutil on Mac if it is missing.
if [ ! -f "Resources/AppIcon.icns" ] && [ -x "scripts/make-icon.sh" ]; then
  ./scripts/make-icon.sh || echo "WARNING: icon generation failed; app will use the generic icon."
fi
for icon in AppIcon.icns AppIconUltron.icns MenuBarIconTemplate.png \
            "MenuBarIconTemplate@1x.png" "MenuBarIconTemplate@3x.png"; do
  if [ -f "Resources/$icon" ]; then
    cp "Resources/$icon" "$APP_DIR/Contents/Resources/$icon"
  else
    echo "WARNING: Resources/$icon missing — run ./scripts/make-icon.sh"
  fi
done
chmod +x "$APP_DIR/Contents/MacOS/JarvisMac"

echo "==> Signing as Jayesh Bablani (self-signed, free; ad-hoc fallback)..."
if [ -x "./sign.sh" ]; then
  ./sign.sh "$APP_DIR" || {
    echo "WARNING: sign.sh failed; the app may still run via right-click > Open."
    echo "         Diagnose with: ./sign.sh --check   (see docs/SIGNING.md)"
  }
else
  echo "WARNING: sign.sh missing/not executable — ad-hoc signing instead."
  echo "         This build will NOT carry Jay's signature."
  codesign --force --deep --timestamp=none \
    --identifier "com.jayeshbablani.jarvis" --sign - "$APP_DIR" || {
    echo "codesign failed; the app may still run via right-click > Open."
  }
fi

for arg in "$@"; do
  case "$arg" in
    --install)
      echo "==> Installing to /Applications/Jarvis.app ..."
      rm -rf "/Applications/Jarvis.app"
      cp -R "$APP_DIR" "/Applications/Jarvis.app"
      echo "Installed. First launch: right-click /Applications/Jarvis.app > Open > Open."
      ;;
    --zip)
      echo "==> Zipping..."
      (cd build && rm -f Jarvis.zip && zip -r -q Jarvis.zip Jarvis.app)
      echo "Created build/Jarvis.zip"
      ;;
    --dmg)
      echo "==> Creating DMG installer..."
      ./make-dmg.sh --skip-build
      ;;
  esac
done

echo ""
echo "Done: $APP_DIR  (Jarvis 0.8.0, com.jayeshbablani.jarvis)"
echo "Verify authorship: codesign -dvv $APP_DIR   (look for Authority=Jayesh Bablani)"
echo "First launch: right-click Jarvis.app > Open > Open (self-signed, not notarised)."
echo "Then grant Microphone, Speech Recognition, Accessibility, and Full Disk Access when asked."
