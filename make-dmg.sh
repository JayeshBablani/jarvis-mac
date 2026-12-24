#!/bin/bash
# Make Jarvis.dmg — the Mac installer (like an .exe installer on Windows).
#
# Run this ON JAY'S MAC (a DMG can only be created on macOS, because it
# needs Apple's hdiutil). It cannot run on Linux.
#
# Usage:
#   ./make-dmg.sh            build Jarvis.app and create build/Jarvis.dmg
#   ./make-dmg.sh --install  same, and also copy Jarvis.app to /Applications
#
# Copyright (c) 2026 Jayesh Bablani. All rights reserved.
# Proprietary — personal use only. See LICENSE.
# Bundle ID: com.jayeshbablani.jarvis · Version: 0.9.2 (Resources/Info.plist)
#
# Free: self-signed "Jayesh Bablani" certificate via ./sign.sh (one-time
# setup in docs/SIGNING.md), ad-hoc fallback loudly reported if the
# identity is missing. No Apple Developer account, no notarisation, so
# first launch needs right-click > Open > Open (Gatekeeper), which
# README-FIRST.txt inside the DMG explains. The DMG itself is signed too,
# and Jarvis.dmg.sha256 is written AFTER signing so the checksum covers
# the exact signed installer.
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
INSTALL=0
SKIP_BUILD=0
for arg in ${@+"$@"}; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --skip-build) SKIP_BUILD=1 ;;
    -h|--help)
      echo "Usage: ./make-dmg.sh [--install]"
      echo "  Builds Jarvis.app via ./build.sh and packages build/Jarvis.dmg"
      echo "  --install also copies Jarvis.app to /Applications"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg (try --help)"
      exit 1
      ;;
  esac
done

echo "==> Jarvis DMG packager"
echo "    Project: $ROOT"

# --- Friendly prerequisite checks -------------------------------------
if [ "$(uname -s)" != "Darwin" ]; then
  echo ""
  echo "ERROR: A DMG can only be created on macOS (it needs Apple's hdiutil)."
  echo "Copy this project to Jay's MacBook and run ./make-dmg.sh there."
  exit 1
fi

if ! command -v swift >/dev/null 2>&1; then
  echo ""
  echo "ERROR: Swift toolchain not found."
  echo "Install the free Xcode Command Line Tools once, then re-run:"
  echo "  xcode-select --install"
  exit 1
fi

if ! command -v hdiutil >/dev/null 2>&1; then
  echo ""
  echo "ERROR: hdiutil not found. It ships with macOS at /usr/bin/hdiutil;"
  echo "if it is really missing, your macOS install needs repair."
  exit 1
fi

if ! command -v codesign >/dev/null 2>&1; then
  echo ""
  echo "ERROR: codesign not found. Install the free command line tools:"
  echo "  xcode-select --install"
  exit 1
fi

# --- 1. Build the app --------------------------------------------------
echo ""
if [ "$SKIP_BUILD" = "1" ] && [ -d "build/Jarvis.app" ]; then
  echo "==> Step 1/6: Reusing existing build/Jarvis.app (--skip-build)"
else
  echo "==> Step 1/6: Building Jarvis.app via ./build.sh ..."
  # build.sh captures the full compiler log to build/last-build.log and
  # on failure prints ONLY the 'error:' lines (docs/DOUBLE_CHECK.md).
  if ! ./build.sh; then
    echo ""
    echo "DMG nahi bana kyunki build fail hua. Upar wali error lines hi"
    echo "bhejni hain. Poora log: $ROOT/build/last-build.log"
    exit 1
  fi
fi

APP_DIR="build/Jarvis.app"
if [ ! -d "$APP_DIR" ]; then
  echo "ERROR: Build finished but $APP_DIR was not created."
  exit 1
fi

# --- 2. Sign the app as Jayesh Bablani (self-signed, free) -------------
echo ""
echo "==> Step 2/6: Signing Jarvis.app via ./sign.sh ..."
echo "    (identity \"Jayesh Bablani\" if the one-time certificate exists;"
echo "     otherwise a clearly reported ad-hoc fallback — docs/SIGNING.md)"
if [ -x "./sign.sh" ]; then
  ./sign.sh "$APP_DIR" || {
    echo "    WARNING: sign.sh failed; the app may still run via right-click > Open."
    echo "             Diagnose with: ./sign.sh --check"
  }
else
  echo "    WARNING: sign.sh missing/not executable — ad-hoc signing instead."
  echo "             This build will NOT carry Jay's signature."
  codesign --force --deep --timestamp=none \
    --identifier "com.jayeshbablani.jarvis" --sign - "$APP_DIR" || {
    echo "    WARNING: codesign failed; the app may still run via right-click > Open."
  }
fi

# --- 3. Assemble DMG staging folder ------------------------------------
echo ""
echo "==> Step 3/6: Assembling DMG contents ..."
STAGING="build/dmg-staging"
rm -rf "$STAGING"
mkdir -p "$STAGING"
cp -R "$APP_DIR" "$STAGING/Jarvis.app"
ln -s /Applications "$STAGING/Applications"
# DMG volume icon: Finder shows .VolumeIcon.icns when the volume's custom
# icon attribute is set (SetFile ships with the Xcode Command Line Tools).
# Cosmetic only — the DMG is fully usable if either step is unavailable.
if [ -f "Resources/AppIcon.icns" ]; then
  cp "Resources/AppIcon.icns" "$STAGING/.VolumeIcon.icns"
  if command -v SetFile >/dev/null 2>&1; then
    SetFile -a C "$STAGING" || echo "    Volume icon attribute skipped (SetFile failed)."
  else
    echo "    SetFile not found; .VolumeIcon.icns staged but attribute not set."
  fi
fi
if [ -f "LICENSE" ]; then
  cp "LICENSE" "$STAGING/LICENSE.txt"
fi

cat > "$STAGING/README-FIRST.txt" <<'EOF'
Jarvis — pehle ye padho (read this first)
==========================================

Jarvis for Mac 0.9.2
Created by Jayesh Bablani.
(c) 2026 Jayesh Bablani. All rights reserved.
Bundle ID: com.jayeshbablani.jarvis
Proprietary software — personal use only, no redistribution.
Poori shartein LICENSE.txt me hain (isi DMG me).
Original artwork; koi Marvel asset nahi. Marvel/Disney/Apple se
koi affiliation ya endorsement nahi hai.

INSTALL
1. Jarvis.app ko drag karke Applications folder par chhodo.
2. Applications me Jarvis.app par RIGHT-CLICK karo -> Open -> Open.
   (Ye ek baar karna hai. Jarvis Jayesh Bablani ke apne self-signed
   certificate se signed hai — Apple Developer account wala paid
   signature / notarisation nahi hai, isliye macOS pehli baar
   poochta hai. Right-click > Open se macOS ko pata chal jata hai
   ki tumne khud allow kiya hai. Dusre Mac par bhi ye warning
   aayegi; ye expected hai, build kharab nahi hai.)
3. Jarvis menu bar me aa jayega. Pehli baar Setup Centre khulega.

SETUP CENTRE (app ke andar)
- Jo extra cheezein chahiye (video engine ffmpeg, voice models,
  wake word), woh Setup Centre me list hongi.
- Download button dabao — sab app ke andar hi download hoga.
  Connection gaya toh Pause/Resume se wahin se aage badhega.
- Download ke baad fingerprint dikhega. Confirm install dabane
  par hi install hoga. Kuch bhi automatically run nahi hota.
- Download ke baad sab offline chalta hai.
- Daniel British voice macOS ki apni voice hai: Setup Centre ka
  button System Settings khol dega, wahan se ek baar download
  karna hai (app Apple ki system voice download nahi kar sakta).

PERMISSIONS (macOS poochega)
- Microphone + Speech Recognition: awaaz sunne ke liye
- Accessibility: dictation / app control ke liye
- Full Disk Access: storage scan ke liye

SAB FREE HAI
Koi subscription nahi, koi API key nahi. Awaaz aur data isi
Mac par rehte hain.

YE BUILD SACH ME JAY KA HAI? VERIFY KARO
1. Checksum (DMG badla toh nahi gaya):
   DMG ke saath Jarvis.dmg.sha256 file hoti hai (DMG ke andar nahi —
   koi file apna khud ka checksum apne andar nahi rakh sakti).
   Terminal me usi folder se:
       shasum -a 256 -c Jarvis.dmg.sha256
   "Jarvis.dmg: OK" aana chahiye.
2. Signature (kisne sign kiya):
       codesign -dvv /Applications/Jarvis.app
   Ye lines dikhni chahiye:
       Identifier=com.jayeshbablani.jarvis
       Authority=Jayesh Bablani
   Agar "Signature=adhoc" dikhe aur Authority line na ho, toh ye
   ad-hoc fallback build hai — certificate banakar dobara build
   karo (docs/SIGNING.md). DMG ke liye: codesign -dvv Jarvis.dmg
3. Gatekeeper check (spctl) is build ko "rejected" bolega — ye
   expected hai. spctl acceptance ke liye paid Apple Developer ID
   + notarisation chahiye, jo free rule ke kaaran nahi liya gaya.
EOF
echo "    Staged: Jarvis.app + Applications shortcut + README-FIRST.txt + LICENSE.txt"

# Optional background image: a simple dark-cyan PNG if python3 is
# available. Purely cosmetic — skipped gracefully if anything fails,
# and note the Finder window layout (icon positions/background) is
# only applied if the volume is mounted and arranged once in Finder;
# the DMG is fully usable without it.
BACKGROUND_DIR="$STAGING/.background"
if command -v python3 >/dev/null 2>&1; then
  mkdir -p "$BACKGROUND_DIR"
  if python3 - "$BACKGROUND_DIR/background.png" <<'PYEOF'
import struct, sys, zlib

# Minimal 660x400 dark navy PNG with a cyan band, written by hand
# (no PIL needed). Cosmetic only.
width, height = 660, 400
rows = []
for y in range(height):
    row = bytearray()
    row.append(0)  # PNG filter: none
    for _x in range(width):
        if 170 <= y <= 176:
            row += bytes((51, 217, 255))   # holographic cyan band
        else:
            row += bytes((3, 13, 26))      # deep HUD navy
    rows.append(bytes(row))
raw = b"".join(rows)

def chunk(kind, data):
    body = kind + data
    return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

png = b"\x89PNG\r\n\x1a\n"
png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(raw))
png += chunk(b"IEND", b"")
with open(sys.argv[1], "wb") as fh:
    fh.write(png)
PYEOF
  then
    echo "    Background image generated (.background/background.png)."
  else
    echo "    Background image skipped (generation failed) — DMG still fine."
    rm -rf "$BACKGROUND_DIR"
  fi
else
  echo "    Background image skipped (no python3) — DMG still fine."
fi

# --- 4. Create the DMG --------------------------------------------------
echo ""
echo "==> Step 4/6: Creating build/Jarvis.dmg (volume name: Jarvis) ..."
DMG_PATH="build/Jarvis.dmg"
rm -f "$DMG_PATH"
hdiutil create \
  -volname "Jarvis" \
  -srcfolder "$STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

if [ ! -f "$DMG_PATH" ]; then
  echo "ERROR: hdiutil finished but $DMG_PATH was not created."
  exit 1
fi

# --- 5. Sign the DMG container -----------------------------------------
# Signing changes the DMG file, so this MUST happen before the checksum
# in step 6 — otherwise Jarvis.dmg.sha256 would not match the signed DMG.
echo ""
echo "==> Step 5/6: Signing build/Jarvis.dmg via ./sign.sh ..."
if [ -x "./sign.sh" ]; then
  ./sign.sh "$DMG_PATH" || {
    echo "    WARNING: DMG signing failed; the DMG is still usable and the"
    echo "             checksum below still covers the exact file produced."
  }
else
  echo "    WARNING: sign.sh missing/not executable — DMG left unsigned."
fi

# --- 6. Checksum + optional install ------------------------------------
echo ""
echo "==> Step 6/6: Writing checksum ..."
if command -v shasum >/dev/null 2>&1; then
  (cd build && shasum -a 256 Jarvis.dmg > Jarvis.dmg.sha256)
  echo "    $(cat build/Jarvis.dmg.sha256)"
else
  echo "    shasum not found — checksum skipped."
fi

if [ "$INSTALL" -eq 1 ]; then
  echo ""
  echo "==> Installing Jarvis.app to /Applications ..."
  rm -rf "/Applications/Jarvis.app"
  cp -R "$APP_DIR" "/Applications/Jarvis.app"
  echo "    Installed. First launch: right-click /Applications/Jarvis.app > Open > Open."
fi

echo ""
echo "Done."
echo "  Installer : $ROOT/build/Jarvis.dmg"
echo "  Checksum  : $ROOT/build/Jarvis.dmg.sha256"
echo ""
echo "To install from the DMG: double-click Jarvis.dmg, drag Jarvis.app"
echo "onto the Applications shortcut, then right-click Jarvis.app > Open."
echo "Verify:  (cd build && shasum -a 256 -c Jarvis.dmg.sha256)"
echo "         codesign -dvv build/Jarvis.dmg   # Authority=Jayesh Bablani"
echo "First run opens the Setup Centre for the free in-app downloads."
