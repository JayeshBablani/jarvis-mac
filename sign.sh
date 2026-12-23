#!/bin/bash
# sign.sh — sign Jarvis.app / Jarvis.dmg as Jayesh Bablani (free, self-signed).
#
# Copyright (c) 2026 Jayesh Bablani. All rights reserved.
# Proprietary — personal use only. See LICENSE. Bundle ID: com.jayeshbablani.jarvis
#
# What this does
#   Signs with the self-signed code-signing certificate named exactly
#   "Jayesh Bablani" in Jay's login Keychain, then verifies the result
#   (codesign --verify + codesign -dvv). If that identity is missing or
#   signing with it fails, it falls back to ad-hoc signing and says so
#   LOUDLY — an ad-hoc build is never silently passed off as Jay's signed
#   build. Use --require-identity to make a missing identity a hard error.
#
# One-time certificate setup (Jay does this once, on his Mac)
#   Preferred GUI route — see docs/SIGNING.md for the full walkthrough:
#     Keychain Access > Certificate Assistant > Create a Certificate...
#       Name:             Jayesh Bablani        (exactly this)
#       Identity Type:    Self Signed Root
#       Certificate Type: Code Signing
#       (tick "Let me override defaults" only if you want a longer expiry;
#        10 years is a sensible choice — an expired cert breaks signing)
#     It lands in the login keychain. Then re-run ./sign.sh --check.
#   Alternative terminal route: ./sign.sh --create-cert-openssl
#     Creates the same self-signed identity with openssl and imports it
#     into the login keychain. Jay types every password himself at the
#     interactive prompts; this script never stores, echoes, logs, or
#     passes a password as a command-line argument.
#
# Usage
#   ./sign.sh                      sign build/Jarvis.app (default)
#   ./sign.sh build/Jarvis.app build/Jarvis.dmg
#   ./sign.sh --check              report identity status, sign nothing
#   ./sign.sh --require-identity [paths...]   no ad-hoc fallback
#   ./sign.sh --create-cert-openssl           one-time identity creation
#   ./sign.sh --help
#
# Honest limits: a self-signed certificate is NOT an Apple Developer ID
# and is NOT notarisation (both need the paid Apple Developer Program,
# excluded by Jay's free rule). Gatekeeper on another Mac will still warn.
# Signing proves "this build came from the holder of Jay's key and was not
# altered since" — it cannot make copying/theft impossible. See
# docs/SIGNING.md.
set -euo pipefail

cd "$(dirname "$0")"

IDENTITY="Jayesh Bablani"
BUNDLE_ID="com.jayeshbablani.jarvis"
REQUIRE_IDENTITY=0
CHECK_ONLY=0
CREATE_CERT=0
TARGETS=()

usage() {
  sed -n '2,45p' "$0" | sed 's/^# \{0,1\}//'
}

for arg in "$@"; do
  case "$arg" in
    --require-identity|--no-fallback) REQUIRE_IDENTITY=1 ;;
    --check) CHECK_ONLY=1 ;;
    --create-cert-openssl) CREATE_CERT=1 ;;
    -h|--help) usage; exit 0 ;;
    --*) echo "Unknown option: $arg (try --help)"; exit 1 ;;
    *) TARGETS+=("$arg") ;;
  esac
done

if [ "${#TARGETS[@]}" -eq 0 ]; then
  TARGETS=("build/Jarvis.app")
fi

# --- Platform / tool checks -------------------------------------------
if [ "$(uname -s)" != "Darwin" ]; then
  echo "ERROR: codesign only exists on macOS. Run ./sign.sh on Jay's MacBook."
  echo "       (On Linux this script can only be syntax-checked: bash -n sign.sh)"
  exit 1
fi
for tool in codesign security; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "ERROR: $tool not found. Install the free command line tools:"
    echo "  xcode-select --install"
    exit 1
  fi
done

# --- Identity detection -------------------------------------------------
# Valid code-signing identities only (-v). A certificate that exists but is
# expired or not trusted for code signing will not appear here, which is
# exactly the case Jay needs told about rather than a cryptic codesign error.
identity_available() {
  security find-identity -v -p codesigning 2>/dev/null \
    | grep -F "\"$IDENTITY\"" >/dev/null 2>&1
}

certificate_present_but_unusable() {
  security find-certificate -c "$IDENTITY" >/dev/null 2>&1
}

print_identity_help() {
  cat <<EOF

--------------------------------------------------------------------
ONE-TIME SETUP: create Jay's self-signed code-signing certificate
--------------------------------------------------------------------
Preferred (GUI, ~2 minutes, once):
  1. Open Keychain Access (Applications > Utilities).
  2. Menu: Keychain Access > Certificate Assistant > Create a Certificate...
  3. Name:             $IDENTITY        (exactly this spelling)
     Identity Type:    Self Signed Root
     Certificate Type: Code Signing
  4. Optional: tick "Let me override defaults", Continue through the
     defaults, and set Validity Period to 3650 days (10 years) so the
     certificate does not expire and break signing/TCC permissions.
  5. Create. It is stored in the login keychain. macOS may ask for
     Jay's Mac password to allow codesign to use the private key —
     Jay types it into the macOS prompt himself; choose "Always Allow"
     for /usr/bin/codesign if offered, so builds do not prompt each time.
  6. Verify:  ./sign.sh --check
     Expect a line like:  1) <hash> "$IDENTITY"

If --check still finds no valid identity but the certificate exists:
  Keychain Access > login > My Certificates > "$IDENTITY" >
  double-click > Trust > Code Signing: Always Trust. Then --check again.

Alternative (terminal):  ./sign.sh --create-cert-openssl
  openssl creates the same identity and imports it into the login
  keychain. Jay sets every password himself at the interactive prompts.
  This script never stores, echoes, or logs passwords.

After creating it, back it up: Keychain Access > My Certificates >
right-click "$IDENTITY" > Export... as a password-protected .p12, stored
somewhere private (never in this repo, never shared). If the private key
is lost, a new certificate is a NEW identity: macOS privacy permissions
(Microphone/Accessibility/...) will need re-granting. Anyone holding the
.p12 + its password can sign as Jay — treat it like a house key.
--------------------------------------------------------------------
EOF
}

# --- Optional openssl certificate creation ------------------------------
create_cert_openssl() {
  if identity_available; then
    echo "Identity \"$IDENTITY\" already exists and is valid — nothing to do."
    security find-identity -v -p codesigning | grep -F "\"$IDENTITY\"" || true
    return 0
  fi
  if ! command -v openssl >/dev/null 2>&1; then
    echo "ERROR: openssl not found. Use the Keychain Access GUI route instead"
    echo "       (./sign.sh --check prints the steps)."
    return 1
  fi

  local tmpdir
  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/jarvis-sign.XXXXXX")"
  chmod 700 "$tmpdir"
  # Private key material exists only inside this temp dir and is removed
  # on exit, success or failure. Passwords are typed by Jay directly into
  # openssl/security prompts — never captured by this script.
  trap 'rm -rf "$tmpdir"' EXIT

  echo "Creating self-signed code-signing certificate: $IDENTITY"
  echo "openssl will ask Jay to set a passphrase for the private key,"
  echo "then an export password for the .p12. Type them at the prompts;"
  echo "nothing is echoed, stored, or logged by this script."
  echo ""

  # Extended key usage codeSigning is what makes this a code-signing
  # identity rather than a generic TLS/self-signed cert.
  openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 \
    -keyout "$tmpdir/key.pem" \
    -out "$tmpdir/cert.pem" \
    -subj "/CN=$IDENTITY/O=$IDENTITY" \
    -addext "basicConstraints=critical,CA:false" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning"

  # OpenSSL 3's default .p12 encryption (AES-256/PBKDF2) is rejected by
  # macOS Keychain import ("MAC verification failed"); -legacy produces
  # the older format macOS accepts. macOS's bundled LibreSSL does not
  # need (or accept) the flag, so only add it for OpenSSL 3+.
  local pkcs12_legacy=""
  case "$(openssl version 2>/dev/null)" in
    "OpenSSL 3."*|"OpenSSL 4."*) pkcs12_legacy="-legacy" ;;
  esac

  # shellcheck disable=SC2086  # $pkcs12_legacy is empty or a single flag
  openssl pkcs12 -export $pkcs12_legacy \
    -inkey "$tmpdir/key.pem" \
    -in "$tmpdir/cert.pem" \
    -name "$IDENTITY" \
    -out "$tmpdir/identity.p12"

  echo ""
  echo "Importing into the login keychain (security will prompt Jay for"
  echo "the export password he just set)..."
  # No -P flag on purpose: a password on the command line is visible in
  # the process list. Without it, `security` prompts interactively.
  # -T grants /usr/bin/codesign access to the private key.
  security import "$tmpdir/identity.p12" \
    -k "$HOME/Library/Keychains/login.keychain-db" \
    -T /usr/bin/codesign

  echo ""
  if identity_available; then
    echo "Done. Valid code-signing identity:"
    security find-identity -v -p codesigning | grep -F "\"$IDENTITY\"" || true
    echo "Now back it up as a password-protected .p12 from Keychain Access"
    echo "(My Certificates > right-click > Export...), stored privately."
  else
    echo "Imported, but macOS does not yet list it as a VALID code-signing"
    echo "identity. Open Keychain Access > login > My Certificates >"
    echo "\"$IDENTITY\" > Trust > Code Signing: Always Trust, then run:"
    echo "  ./sign.sh --check"
  fi
}

if [ "$CREATE_CERT" -eq 1 ]; then
  create_cert_openssl
  exit $?
fi

# --- --check -------------------------------------------------------------
if [ "$CHECK_ONLY" -eq 1 ]; then
  echo "Code-signing identities macOS currently trusts on this Mac:"
  security find-identity -v -p codesigning || true
  echo ""
  if identity_available; then
    echo "OK: \"$IDENTITY\" is available. ./sign.sh will sign as Jayesh Bablani."
    exit 0
  fi
  if certificate_present_but_unusable; then
    echo "A certificate named \"$IDENTITY\" exists but is not a valid/trusted"
    echo "code-signing identity (expired, missing private key, or trust not"
    echo "set). Fix trust in Keychain Access (see below) or recreate it."
  else
    echo "No certificate named \"$IDENTITY\" found in the keychain yet."
  fi
  print_identity_help
  echo "Until then, ./sign.sh and ./build.sh fall back to AD-HOC signing"
  echo "(clearly reported; macOS privacy grants may reset between builds)."
  exit 1
fi

# --- Signing -------------------------------------------------------------
sign_one() {
  local target="$1"
  local use_identity="$2"   # 1 = Jay's identity, 0 = ad-hoc fallback
  local is_app=0
  case "$target" in
    *.app) is_app=1 ;;
  esac

  if [ "$use_identity" -eq 1 ]; then
    echo "==> Signing $target as \"$IDENTITY\" ..."
    if [ "$is_app" -eq 1 ]; then
      # --identifier pins the signature to the bundle ID so the signed
      # identity and Info.plist can never drift apart.
      # --timestamp=none: no network call to a timestamp server; a
      # self-signed identity gains nothing from Apple's TSA, and the
      # build must work offline. No --options runtime: hardened runtime
      # + entitlements belong to the paid Developer ID/notarisation path
      # (docs/SIGNING.md); enabling it here could break microphone /
      # Apple Events access without the matching entitlements.
      codesign --force --deep --timestamp=none \
        --identifier "$BUNDLE_ID" \
        --sign "$IDENTITY" "$target"
    else
      # DMG (or other file): sign the container itself.
      codesign --force --timestamp=none \
        --sign "$IDENTITY" "$target"
    fi
  else
    echo "==> AD-HOC signing $target (fallback — NOT Jay's identity) ..."
    if [ "$is_app" -eq 1 ]; then
      codesign --force --deep --timestamp=none \
        --identifier "$BUNDLE_ID" \
        --sign - "$target"
    else
      codesign --force --timestamp=none --sign - "$target"
    fi
  fi
}

verify_one() {
  local target="$1"
  echo "--- Verifying $target"
  # --deep/--strict only make sense for bundles; DMGs verify as a file.
  case "$target" in
    *.app)
      codesign --verify --deep --strict --verbose=2 "$target"
      ;;
    *)
      codesign --verify --verbose=2 "$target"
      ;;
  esac
  echo "    Signature details (codesign -dvv):"
  codesign -dvv "$target" 2>&1 \
    | grep -E '^(Identifier|Authority|TeamIdentifier|Signature|Format)=' \
    | sed 's/^/      /' || true
}

spctl_note() {
  local target="$1"
  # Report-only: self-signed / ad-hoc builds are EXPECTED to be rejected
  # by Gatekeeper assessment (that needs Developer ID + notarisation).
  # Never fail the build on this; just show Jay the truth.
  echo "    Gatekeeper assessment (spctl, report-only):"
  case "$target" in
    *.app)
      spctl --assess --type execute -vv "$target" 2>&1 | sed 's/^/      /' || true
      ;;
    *.dmg)
      spctl --assess --type open --context context:primary-signature -vv "$target" 2>&1 \
        | sed 's/^/      /' || true
      ;;
    *)
      echo "      (skipped for non-app/non-DMG target)"
      return 0
      ;;
  esac
  echo "      A 'rejected' result here is expected for a free self-signed"
  echo "      build: spctl acceptance requires paid Developer ID +"
  echo "      notarisation. On Jay's own Mac, first launch is"
  echo "      right-click > Open > Open; after that macOS remembers."
}

USE_IDENTITY=0
if identity_available; then
  USE_IDENTITY=1
  echo "Identity found: \"$IDENTITY\""
  security find-identity -v -p codesigning | grep -F "\"$IDENTITY\"" || true
else
  echo ""
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  echo "WARNING: No valid code-signing identity named \"$IDENTITY\""
  echo "         was found in the login Keychain."
  if [ "$REQUIRE_IDENTITY" -eq 1 ]; then
    echo "         --require-identity was given, so NOTHING was signed."
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    print_identity_help
    exit 1
  fi
  echo "         Falling back to AD-HOC signing for this build."
  echo "         This build will NOT carry Jay's signature, and macOS"
  echo "         privacy permissions may need re-granting after rebuilds."
  echo "         Create the certificate once (steps at the end) and"
  echo "         rebuild to get a properly signed Jarvis."
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  echo ""
fi

for target in "${TARGETS[@]}"; do
  if [ ! -e "$target" ]; then
    echo "ERROR: $target does not exist. Build first: ./build.sh"
    exit 1
  fi
  if ! sign_one "$target" "$USE_IDENTITY"; then
    if [ "$USE_IDENTITY" -eq 1 ] && [ "$REQUIRE_IDENTITY" -eq 0 ]; then
      echo ""
      echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
      echo "WARNING: Signing as \"$IDENTITY\" FAILED for $target."
      echo "         Falling back to AD-HOC signing so the build is"
      echo "         still usable. This build does NOT carry Jay's"
      echo "         signature. Common causes: keychain locked, private"
      echo "         key access denied (click Always Allow for codesign),"
      echo "         or certificate expired. Diagnose: ./sign.sh --check"
      echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
      echo ""
      sign_one "$target" 0
    else
      echo "ERROR: codesign failed for $target."
      exit 1
    fi
  fi
  verify_one "$target"
  spctl_note "$target"
  echo ""
done

if [ "$USE_IDENTITY" -eq 1 ]; then
  echo "Signed as: $IDENTITY  (bundle ID: $BUNDLE_ID)"
else
  echo "Signed AD-HOC (fallback). Create Jay's certificate once, then rebuild:"
  print_identity_help
fi
