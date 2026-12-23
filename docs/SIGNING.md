# Signing + ownership — Jarvis is Jayesh Bablani's

Jarvis for Mac is the proprietary work of **Jayesh Bablani**.
© 2026 Jayesh Bablani. All rights reserved. See `LICENSE`
(personal use only; no redistribution, no claiming authorship).

Ownership is stamped in every place macOS and a human actually look:

| Where | What it says |
|---|---|
| `Resources/Info.plist` → `CFBundleIdentifier` | `com.jayeshbablani.jarvis` |
| `Resources/Info.plist` → `NSHumanReadableCopyright` | `© 2026 Jayesh Bablani. All rights reserved.` |
| `Resources/Info.plist` → `CFBundleShortVersionString` | `0.3.0` (`CFBundleVersion` `3`) |
| Every Swift source file header | Copyright © 2026 Jayesh Bablani, proprietary, bundle ID |
| `LICENSE` | Proprietary, personal use, no redistribution/claiming |
| Code signature (once the cert exists) | Authority: `Jayesh Bablani` |
| DMG `README-FIRST.txt` + bundled `LICENSE` | Authorship + checksum verification steps |
| About credits (text below) | Prepared; coordinator wires the UI (see "About credits") |

The bundle ID `com.jayeshbablani.jarvis` is the app's permanent identity
to macOS: privacy permissions (Microphone, Accessibility, Full Disk
Access…), launch-at-login, and saved settings all key off it. Never
change it casually — a new bundle ID looks like a brand-new app to macOS
and every permission must be re-granted.

## The one-time certificate (Jay, ~2 minutes, once)

Signing uses a **self-signed code-signing certificate named exactly
`Jayesh Bablani`** in the login Keychain. It is free and created on Jay's
own Mac; no Apple Developer account is involved.

### Preferred: Keychain Access GUI

1. Open **Keychain Access** (Applications → Utilities).
2. Menu: **Keychain Access → Certificate Assistant → Create a Certificate…**
3. Fill in exactly:
   - **Name:** `Jayesh Bablani`
   - **Identity Type:** `Self Signed Root`
   - **Certificate Type:** `Code Signing`
4. Optional but recommended: tick **Let me override defaults**, click
   Continue through the defaults, and set **Validity Period** to
   **3650 days** (10 years). An expired certificate stops signing and
   can reset macOS privacy grants, so a long validity matters.
5. Click **Create**. The certificate + private key land in the **login**
   keychain (My Certificates).
6. Verify from the project folder:

   ```bash
   ./sign.sh --check
   ```

   Expect a line like `1) <hash> "Jayesh Bablani"` and
   `OK: "Jayesh Bablani" is available.`

7. First signed build may pop a macOS prompt asking whether `codesign`
   may use the private key. Jay types his Mac password into that macOS
   prompt himself and chooses **Always Allow** so future builds do not
   prompt. No script ever sees that password.

If `--check` says the certificate exists but is not a valid identity:
Keychain Access → login → My Certificates → double-click
`Jayesh Bablani` → **Trust → Code Signing: Always Trust**, then
`./sign.sh --check` again.

### Alternative: terminal (openssl + security import)

```bash
./sign.sh --create-cert-openssl
```

This creates the same identity (RSA 2048, SHA-256, 10-year validity,
`extendedKeyUsage=codeSigning`, subject `CN=Jayesh Bablani`) and imports
it into `~/Library/Keychains/login.keychain-db`, granting
`/usr/bin/codesign` access to the private key. **Jay sets every password
himself at the interactive prompts** (private-key passphrase, .p12 export
password, import prompt). The script never stores, echoes, logs, or
passes a password as a command-line argument — a password in argv is
visible to every process on the Mac. Key material lives in a private
temp directory that is deleted on exit. If macOS still does not list the
identity as valid afterwards, set Trust → Code Signing: Always Trust as
above.

### Back the identity up (important)

Keychain Access → My Certificates → right-click `Jayesh Bablani` →
**Export…** as a password-protected `.p12`. Store it somewhere private —
**never in this repo, never shared, never uploaded**. Anyone holding the
`.p12` plus its password can sign software as Jayesh Bablani; treat it
like a house key. If the private key is lost (new Mac, wiped keychain),
a freshly created certificate is a *new* identity even with the same
name: builds will sign again, but macOS privacy permissions will need
re-granting once.

## Everyday signing

```bash
./build.sh                 # builds, then signs via ./sign.sh
./make-dmg.sh              # builds, signs the app, packages + signs the
                           # DMG, then writes Jarvis.dmg.sha256
./sign.sh                  # (re)sign build/Jarvis.app
./sign.sh build/Jarvis.app build/Jarvis.dmg
./sign.sh --check          # is Jay's identity ready? sign nothing
./sign.sh --require-identity build/Jarvis.app   # fail instead of fallback
```

`sign.sh` behaviour:

- Identity present → `codesign --force --deep --timestamp=none
  --identifier com.jayeshbablani.jarvis --sign "Jayesh Bablani"` for the
  app; the DMG container is signed the same way (without `--deep`).
- Identity missing, or signing with it fails → **ad-hoc fallback**
  (`--sign -`) with a loud warning banner, plus the one-time setup steps.
  An ad-hoc build is never silently passed off as Jay's signed build.
  `--require-identity` turns the fallback into a hard error (use it for
  any build Jay intends to keep or show as his).
- Every target is verified: `codesign --verify` (`--deep --strict` for
  the app) and `codesign -dvv` details (`Identifier`, `Authority`,
  `TeamIdentifier`, `Signature`) are printed.
- `spctl` assessment is run **report-only** (see honest limits below);
  a rejection there never fails the build.
- `--timestamp=none` is deliberate: no network call to a timestamp
  server, builds work offline, and a self-signed identity gains nothing
  from Apple's timestamp authority. No hardened runtime
  (`--options runtime`) either: that belongs to the Developer
  ID/notarisation path and, without matching entitlements, could break
  microphone / Apple Events access.

Why signing matters even on Jay's own Mac: macOS ties privacy grants to
the app's signing identity. Ad-hoc signatures change on every rebuild,
so Microphone/Accessibility/Full Disk Access grants can silently reset
and Jarvis "mysteriously" stops hearing. A stable `Jayesh Bablani`
identity keeps grants across rebuilds.

## Verifying a build is really Jay's

```bash
codesign -dvv /Applications/Jarvis.app
#   Identifier=com.jayeshbablani.jarvis
#   Authority=Jayesh Bablani          <- Jay's signature
#   (ad-hoc builds show Signature=adhoc and no Authority line)

codesign --verify --deep --strict --verbose=2 /Applications/Jarvis.app
codesign -dvv build/Jarvis.dmg

cd build && shasum -a 256 -c Jarvis.dmg.sha256
#   Jarvis.dmg: OK                    <- file unchanged since packaging
```

The `.sha256` is written **after** the DMG is signed (signing changes
the file), so the checksum covers the exact signed installer. Note the
checksum file sits *next to* the DMG, not inside it: a file cannot
contain its own checksum. `README-FIRST.txt` inside the DMG repeats
these steps.

## Honest limits — read this before trusting the signature

- **Self-signed ≠ Apple Developer ID, and ≠ notarisation.** A Developer
  ID certificate and notarisation require the paid Apple Developer
  Program (annual fee), which Jay's free rule excludes. Apple has not
  vetted this identity; the name in the certificate is true because Jay
  created it on his own Mac, not because Apple confirmed it. Anyone can
  create a self-signed certificate with any name — what makes *this* one
  Jay's is that only Jay holds the private key.
- **Gatekeeper will still warn on other Macs.** On a Mac where the
  certificate is not in the keychain, a self-signed (or ad-hoc) Jarvis
  gets the "unidentified developer" treatment: first launch needs
  right-click → Open → Open, and `spctl --assess` reports `rejected`.
  That is expected and is not a sign the build is broken. On Jay's own
  Mac, after the first right-click → Open, macOS remembers.
- **Signing + copyright + source history prove authorship; they cannot
  make theft impossible.** The signature proves a build came from the
  holder of Jay's key and was not altered afterwards. Copyright notices,
  the `LICENSE`, the bundle ID, and dated source/changelog history
  together evidence that Jarvis is Jayesh Bablani's work. None of that
  physically stops someone copying files, stripping notices, or
  re-signing with their own certificate — it makes such a copy
  *provably not Jay's signed build* and *legally not theirs to claim*,
  which is the strongest position available without paid services and
  lawyers. Keep the private key private; that is the whole ballgame.
- **No timestamp authority.** With `--timestamp=none`, if the
  certificate expires, old signatures cannot be validated against a
  trusted signing time. The 10-year validity period is the mitigation;
  re-signing with a renewed certificate is the fix.
- **Not verified on a Mac yet.** This module was written and checked on
  a Linux VM (`bash -n`, plist parsing). `codesign`, `security`, `spctl`,
  and `hdiutil` only exist on macOS, so the first `./sign.sh --check`
  and `./make-dmg.sh` on Jay's MacBook are the real test.

## Optional future: Apple Developer ID

If Jay ever chooses to pay for the Apple Developer Program, the upgrade
path is: Developer ID Application certificate → sign with hardened
runtime + entitlements → notarise (`xcrun notarytool`) → staple. That
buys Gatekeeper-quiet installs on any Mac and an Apple-vetted identity.
It is **not** required for Jarvis on Jay's own Mac and stays excluded
while the free rule stands. `sign.sh` would only need its identity name
and flags changed; the bundle ID and copyright stamps stay as they are.

## About credits (prepared text — coordinator wires the UI)

Module C does not edit Swift UI. The canonical About/credits text is:

```text
Jarvis for Mac
Version 0.3.0 (com.jayeshbablani.jarvis)

Created by Jayesh Bablani.
© 2026 Jayesh Bablani. All rights reserved.

Jarvis is Jay's personal voice assistant: hands-free Mac control,
health guardian, learning core, video edit engine, and a route to
Muse — built free, running on-device, signed by its author.

Proprietary software — personal use only. See LICENSE.
Original artwork; no Marvel assets. Not affiliated with or
endorsed by Marvel, Disney, or Apple.
```

Where the coordinator should wire it (pick one, in order of preference):

1. **Settings → About section** in `SettingsView.swift` (most visible;
   Jay already opens Settings for permissions/voiceprint), showing the
   text above plus the live version/bundle ID from `Bundle.main` so it
   can never drift from `Info.plist`.
2. And/or the standard macOS About panel: a menu item calling
   `NSApp.orderFrontStandardAboutPanel(options:)` with
   `.credits` set to the text above as an `NSAttributedString` and
   `.applicationVersion` from the bundle. `NSHumanReadableCopyright`
   already feeds that panel's copyright line automatically.
3. Alternatively drop the text in as `Resources/Credits.rtf` (or
   `Credits.html`) inside the app bundle — AppKit's standard About panel
   picks it up with no code. That file does not exist yet; creating it
   and copying it in `build.sh` is a coordinator step, since module C's
   file scope did not include new bundle resources.

Until one of those lands, authorship is still visible via Finder's
Get Info on Jarvis.app (copyright + version from `Info.plist`),
`codesign -dvv`, `LICENSE`, and the DMG's `README-FIRST.txt`.
