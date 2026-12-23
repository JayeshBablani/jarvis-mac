# Setup Centre, downloads & the DMG installer

## Autonomous mode (ON by default)

Per Jay's instruction, catalog modules download in the background after
launch and install automatically once the SHA-256 fingerprint verifies —
no per-item approval tap. A changed fingerprint is still refused and
nothing installs. Pause/disable in Settings → App access & autonomous
downloads. The fingerprint/confirm flow below applies when autonomous
mode is OFF.


Jarvis ships as a DMG (the Mac equivalent of a Windows `.exe` installer).
The DMG contains just `Jarvis.app` — everything else Jarvis can use
(voice models, wake word, the ffmpeg video engine) is downloaded
**inside the app** from the Setup Centre, so Jay never has to hunt for
files in a browser, and a dropped connection pauses/resumes instead of
leaving a broken half-file. Everything is free, and everything works
offline after download.

Code: `Sources/JarvisMac/SetupCentre.swift`
(`DownloadItem`, `DownloadState`, `DownloadManager`,
`SetupCentreView`, `FirstRunSetupView`).
Packaging: `make-dmg.sh` in the project root.

> **Verification status:** written and statically checked on a Linux VM
> (brace/symbol checks, `bash -n`). A DMG can only be created on macOS
> (`hdiutil` does not exist on Linux), and the Swift has not been
> compiled yet — the first `./make-dmg.sh` on Jay's MacBook Air M5 is
> the real test.

---

## First-run flow

1. Double-click `Jarvis.dmg`, drag **Jarvis.app** onto the
   **Applications** shortcut in the same window.
2. First launch: **right-click** `/Applications/Jarvis.app` → **Open**
   → **Open** (Gatekeeper, see below).
3. Jarvis opens **FirstRunSetupView**: a welcome line plus the Setup
   Centre checklist. Jay can download what he wants now, or press
   **Continue** and do it later (Jarvis Settings → Setup Centre).
   Continuing with the REQUIRED item missing is allowed — the screen
   warns, but never blocks.
4. Each row shows: status icon, name, REQUIRED/OPTIONAL, kind
   (tool/model/voice/guide), why it is needed (plain Hinglish-friendly
   English), estimated size, licence, and the right buttons for its
   state: Download / Pause / Resume / Retry / Remove, with a progress
   bar while downloading.
5. When a download finishes, nothing installs silently. Jarvis shows a
   confirmation dialog with the SHA-256 fingerprint; only **Confirm
   install** puts the file in place. **Discard** deletes it.
6. A permissions reminder row shows Microphone / Speech Recognition /
   Accessibility / Full Disk Access / Screen Recording / Automation
   status (✓ / ✗ / ?) with a button into System Settings.
7. The header shows total installed size, so storage is never a
   surprise.

## Catalog

Sizes are **estimates** (labelled as such in the app); actual sizes
vary by version. All items are free. Download URLs are the official /
upstream source for each item, verified by web search on 2026-12-23.

| Item | Kind | Required? | Size (estimate) | Source | Licence |
|---|---|---|---|---|---|
| FFmpeg (Apple Silicon) | tool | **Yes** — edit render | ~32 MB | `https://www.osxexperts.net/ffmpeg80arm.zip` | LGPL-2.1+ (some builds include GPL parts — check the build's licence file) |
| Daniel — British system voice | guide | No (strongly recommended) | varies, shown in System Settings | Apple, via System Settings only | Included free with macOS |
| Whisper large-v3-turbo (WhisperKit CoreML, compressed `large-v3-v20240930_626MB`) | model | No | ~626 MB | `https://huggingface.co/argmaxinc/whisperkit-coreml` (folder `openai_whisper-large-v3-v20240930_626MB`) | MIT (OpenAI Whisper; CoreML conversion by Argmax) |
| Speaker verification (sherpa-onnx, 3D-Speaker ERes2Net) | model | No | ~38 MB | `https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx` | Apache-2.0 |
| Wake word “Hey Jarvis” (openWakeWord v0.5.1, + `melspectrogram.onnx`, `embedding_model.onnx`) | model | No | ~3 MB total | `https://github.com/dscripka/openWakeWord/releases/download/v0.5.1/hey_jarvis_v0.1.onnx` | **CC BY-NC-SA 4.0** for the pre-trained models — non-commercial, share-alike, attribution. Personal use on Jay's Mac is fine; never ship these files in a commercial product. (openWakeWord code is Apache-2.0.) |
| Piper voice en_GB-alan-medium (+ `.onnx.json`) | voice | No | ~63 MB | `https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_GB/alan/medium/en_GB-alan-medium.onnx` | Model card lists CC0-1.0 for the model; source dataset under Mycroft non-commercial terms — personal use fine, re-check the MODEL_CARD before commercial redistribution |
| blueutil (Bluetooth control) | guide | No | ~1 MB | Homebrew: `brew install blueutil` | MIT |

Notes on choices:

- **ffmpeg:** ffmpeg.org's download page links evermeet.cx for macOS,
  but evermeet builds are Intel (x86_64) and need Rosetta on Apple
  Silicon. OSXExperts publishes the native arm64 static build, so the
  catalog uses that. It is a community builder, not ffmpeg.org itself —
  which is exactly why the fingerprint confirmation step matters.
- **Whisper** is a *folder* of CoreML files on Hugging Face, not one
  zip. The downloader asks the Hugging Face API for the folder listing
  and downloads each file into the same layout, with one combined
  progress bar.
- **sherpa-onnx** release tag really is spelled
  `speaker-recongition-models` upstream; the URL keeps that spelling.
- **blueutil** is a guide, not a direct download: upstream distributes
  it via Homebrew/MacPorts/source, not as an official standalone
  binary, so Jarvis copies `brew install blueutil` to the clipboard
  instead of fetching an unofficial binary. The row turns Installed
  automatically once `/opt/homebrew/bin/blueutil` (or
  `/usr/local/bin/blueutil`) exists.
- **Daniel** is a guide because apps cannot download Apple system
  voices — only System Settings can (next section).

## Daniel voice guide (app cannot download system voices)

Apple does not let any app download macOS system voices. The Setup
Centre row has an **Open Spoken Content settings** button
(`x-apple.systempreferences:` deep link, with fallbacks), then:

System Settings → Accessibility → Spoken Content → System Voice →
Manage Voices → English (UK) → download **Daniel (Enhanced/Premium)**.

Jarvis picks Daniel automatically once installed. The download is
free, one-time, and the voice then works fully offline.

## Where files live, offline behaviour, removing

- Tools: `~/Library/Application Support/JarvisMac/tools/<installSubpath>`
  (e.g. `tools/ffmpeg/ffmpeg`)
- Models/voices: `~/Library/Application Support/JarvisMac/models/<installSubpath>`
  (e.g. `models/whisper/openai_whisper-large-v3-v20240930_626MB/…`,
  `models/wakeword/hey_jarvis_v0.1.onnx` + companions,
  `models/piper/en_GB-alan-medium.onnx` + `.onnx.json`,
  `models/speaker/…onnx`)
- In-progress downloads, resume data and the job manifest:
  `~/Library/Application Support/JarvisMac/downloads/<item-id>/` —
  this is what makes Pause/Resume survive an app restart.
- **Offline:** internet is needed only while downloading. After
  Confirm install, every item runs on-device with no network.
- **Remove** deletes the installed files, any staged/resume data, and
  frees the storage; the header total updates. Removing and
  re-downloading is also the way to accept a genuinely new version
  after a fingerprint-mismatch refusal (below).
- Connection problems get plain-language errors ("Internet connection
  gaya. Wi-Fi check karo, phir Resume/Retry dabao…") and the download
  resumes from where it stopped via `URLSession` resume data, instead
  of restarting a 626 MB model from zero.

## Security: checksum, trust-on-first-use, no auto-execute

- **No invented checksums.** None of the catalog sources publish a
  checksum that was verified from the official source, so every
  `checksumSHA256` is `nil` and the flow is
  **verify-on-first-download / trust-on-first-use**:
  1. Download goes to a staging folder, never straight into place.
  2. Archives (ffmpeg zip) are unpacked with Apple's own
     `/usr/bin/ditto` (or `/usr/bin/tar` for tarballs) — fixed system
     tools with fixed arguments, never downloaded code.
  3. Jarvis computes a SHA-256 fingerprint of everything that would be
     installed (streamed, so the 626 MB model never loads into RAM;
     single-file items hash as the plain file SHA-256, multi-file
     items also mix in relative paths).
  4. Jay sees the fingerprint and taps **Confirm install** or
     **Discard**. Confirming records the fingerprint; a later download
     of the same item whose fingerprint differs is refused, with a
     plain explanation.
  5. If an official checksum is ever verified and added to the
     catalog, it is compared automatically and a mismatch refuses the
     install before the dialog.
- **Downloaded code is never executed automatically.** A tool only
  gets its executable bit (`chmod 755`) after Jay confirms, and
  running it (e.g. ffmpeg for an edit render) is always a later,
  explicit Jarvis action. The downloader itself runs nothing it
  fetched.
- Downloads are HTTPS-only catalog URLs; there is no "paste any URL"
  field, by design.

## Making the DMG (on Jay's Mac)

A DMG can only be created on macOS — `hdiutil` is an Apple tool and
does not exist on Linux. On the MacBook:

```bash
cd ~/Developer/jarvis-mac     # wherever the project lives
chmod +x make-dmg.sh          # once, if needed
./make-dmg.sh                 # build + package
./make-dmg.sh --install       # also copy Jarvis.app to /Applications
```

What it does, step by step (each step echoes what it is doing):

1. Checks macOS / `swift` / `hdiutil` / `codesign`, with friendly
   errors (e.g. `xcode-select --install` for the free command line
   tools).
2. Builds via the existing `./build.sh`.
3. Ad-hoc signs `Jarvis.app` (`codesign --force --deep --sign -`) —
   free, no Apple Developer account.
4. Stages `Jarvis.app` + an `/Applications` symlink +
   `README-FIRST.txt` (install steps in Hinglish-friendly English),
   and generates a simple dark-cyan background PNG with `python3` if
   available (cosmetic only; skipped gracefully otherwise, and Finder
   window layout is not forced).
5. `hdiutil create -volname "Jarvis" -format UDZO` →
   `build/Jarvis.dmg`, plus `build/Jarvis.dmg.sha256` so the file can
   be verified after copying it anywhere.

## Installing from the DMG + Gatekeeper

1. Double-click `Jarvis.dmg`.
2. Drag **Jarvis.app** onto the **Applications** shortcut.
3. **Right-click** `/Applications/Jarvis.app` → **Open** → **Open**.

That right-click step is Gatekeeper: Jarvis is ad-hoc signed (free)
rather than signed with a paid Apple Developer ID and notarised, so
macOS asks once whether Jay really wants to open it. Right-click →
Open is Jay telling macOS "yes, I meant to install this". It is needed
once per copy of the app; after that Jarvis launches normally. If
macOS still refuses, check System Settings → Privacy & Security →
"Jarvis was blocked…" → **Open Anyway**.

Then grant Microphone, Speech Recognition, Accessibility (and Full
Disk Access for storage scans) when asked, and use the Setup Centre
for the free downloads above.
