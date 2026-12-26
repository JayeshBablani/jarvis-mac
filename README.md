# Jarvis for Mac — Jay's own voice assistant

A free, native macOS Jarvis built for Jay's MacBook Air M5: hands-free voice
control, an Iron-Man-inspired HUD (original artwork, no Marvel assets),
a calm British-butler voice, Mac health
guardian, Reel + Shorts Simulator integration, and a route to Muse.

**0.9.9** deep-test fixes: stop/mute while speaking (recognition live during ducked TTS, checked first), greeting/language control ("Hello Jarvis"->"Yes, sir", "talk in English" never searches), self-knowledge local never Wikipedia, 60s session idle timeout, Ultron mode + assets removed, Studios simple drop clips+script auto edit, downloads fixed (Homebrew PATH, llama.cpp in-app download, fresh Screen Recording status), all-app download/upload status + Safari/Chrome page summary + YouTube Music play + gated Terminal commands. **0.9.8** literally every domain: finance/banking/stock market/mutual funds (education, not personalised advice), NGO/social sector, technology, engineering, conspiracy theories (claims vs evidence, unverified label), multiverse/universe, astrology sun/moon signs + numerology (belief/entertainment label), any random topic — basics instantly, latest/advanced self-searched with sources; random discussion mode ("random baat karte hain / conspiracy discuss") conversational back-and-forth with topic change/exit, hard commands escape. **0.9.7** basic expectations (self-knowledge/command list, close any app incl. Jarvis itself, general knowledge with self-search, proper one-topic teaching with 5 checked questions, cache clear confirm-only no Touch ID). **0.9.5** random topic search (Jarvis searches itself, browser auto-opens only if fetch empty), capability questions answered, strict language match (English->English, Hinglish->Hinglish, weather single-language), sleep/lock instant no Touch ID, calendar/reminders grant status live. **0.9.4** wake+command one-breath fix (ack never eats the command), no Studios hijack ever (background work reports on HUD, hands-free), return-to-HUD closes Studios. **0.9.3** one locked voice per reply (no male/female flip; ack/filler/sentences/emphasis/say-fallback same voice, consistent rate/pitch). **0.9.1** echo-loop/cache fix. **0.9.0** human voice (pause/resume exact point, prosody emphasis, fillers) + Training Mode (6 modules, Hinglish lessons/quiz, Meisner partner). **0.8.0** Jay live-feedback: language-matched clear voice (Hindi voice for Hinglish, Daniel for English, normal speed, sentence pauses), instant barge-in, wake-gated conversation session until end phrase, no scan/battery/storage spam, mute clarity, creative discussion mode, premium Studios/Downloads, blueutil honest Homebrew guide (upstream has no binary), Qwen 14B/32B manual-only never auto, declined downloads never restart. **0.7.5** M5 build fix: restored `defaultCalendarForNewReminders()` call — Apple docs confirm it is a func, while `defaultCalendarForNewEvents` is a property (asymmetric API; v0.7.4 audit wrongly removed the parentheses, sorry Jay). **0.7.4** M5 build fix: removed non-interleaved settings key entirely (interleaved is default; neither `AVLinearPCMIsInterleaved` nor `AVLinearPCMIsNonInterleavedKey` exists — real constant is `AVLinearPCMIsNonInterleaved`). Remaining AV*Key constants verified against AVFoundation docs. **0.7.2** attempted constant rename (still wrong name). All AV*/CM*/kAudio/kCV constants audited; framework-constant check added to DOUBLE_CHECK. **0.7.1** M5 syntax fix: CommandRouter setup-intent `if` brace was swallowed by a trailing comment; moved before comment. New `scripts/check-syntax.py` gate (brace/paren/bracket balance, strings/comments stripped, comment-swallowed-brace + malformed if/guard scan) added to DOUBLE_CHECK. **0.7.0** Jay-feedback fixes: balanced font scale + Small/Medium/Large setting (default Medium, body 13/conversation 14); spoken replies hardened (default-quality voice first, session-only mute, 1s watchdog -> /usr/bin/say fallback, diagnostics); Setup/Downloads is a normal non-modal window and HUD no longer floats above other apps; ffmpeg mirror chain + verify-run + brew/PATH detection + native AVFoundation analysis fallback (export still delegated to Final Cut/DaVinci); blueutil required auto-install; typo/ASR-tolerant understanding + fuzzy file finder (partial name + folder, numbered candidates, Trash only). **0.6.3** M5 build fix: HUDView DisclosureGroup escaping-closure capture (content evaluated first); escaping-pattern audit + DOUBLE_CHECK checklist updated. **0.6.2** FINAL icon (Jay-confirmed Design 17 filled: particle-ring arc reactor + gold accent, full-bleed dark, no white outline; squircle 824/1024, full iconset, AppIcon.icns, DMG volume icon, red Ultron variant). **0.6.1** M5 build fix: VoiceEngine 12-way ?? voice-pick chain (type-check timeout) broken into sequential typed picks + 3 similar mega-expressions simplified; photorealistic machined arc-reactor icon (squircle, full iconset/DMG icon). **0.6.0** recording-feedback fixes: live 1s clock (HUD observes LiveState), fuzzy Hinglish/English intent routing + fragment merging ("scan/clean my MacBook" works), no repeated canned apology, TTS never silent (voice fallback chain, queue watchdog, mute = text-only only on explicit mute, default typed+spoken), conversation dedupe/collapse, download stall watchdog with auto-resume, routine proposals need >=5x across >=3 days, larger readable HUD, top/bottom clipping fixed. **0.5.4** double-check gate (docs/DOUBLE_CHECK.md): full second-pass compile audit of all 25 Swift files before delivery, VoiceEngine @Published-before-super.init risk fixed, deprecated APIs modernised, build failures now print only `error:` lines with full log at build/last-build.log. **0.5.3** fixes the v0.5.2 M5 compile errors (VoiceEngine init self-access, ConversationalCreative guard fallthrough). **0.5.2** fixed the v0.5.1 LiveAlert spoken-text type mismatch. **0.5.1** app-delegation architecture: Jarvis is the brain (learns, analyses, plans, prepares), Jay's Mac apps are the hands — editing/exporting in Final Cut/DaVinci/CapCut, photos in Photos/editor, browsing in Chrome, documents/calendar/music/files in their apps, mail/messages draft-only. In-Jarvis render/export is an explicit opt-in fallback (default OFF). Export watcher reports finished files live. See docs/APP_DELEGATION.md. **0.5.0** proper live Jarvis: seamless instant voice (continuous listening ON by default, fuzzy wake "hello Jarvis", instant "Yes, sir?", live captions, never-dies auto-restart, barge-in, diagnostics), arc-reactor app icon, decluttered voice-first live HUD (no tabs/refresh, Studios drawer), built-in defaults (edit profiles/photo presets/SFX/creative ingredients/workflow templates), "ye wala" context commands (learn the open video, copy open photo's style), conversational creative, autonomous YouTube learning with doubt questions. **UPGRADE_PRESERVES_DATA:** same bundle ID/signing, all downloads/settings/learning stay in Application Support, Setup Centre detects existing modules — nothing re-downloads. See docs/LIVE_UX.md, docs/CONTEXT_COMMANDS.md, docs/TEST_REPORT_0.5.0.md. **0.4.1** fixes the first M5 build (full Xcode required; 3 code fixes). **0.4.0** adds the all-rounder brain: local Qwen3 LLM (8B default, 14B stronger option, Apache-2.0) via llama.cpp on 127.0.0.1, international live knowledge (27 RSS feeds: India/world/US/UK/Hollywood/Bollywood/cricket/football/tech/business/science, Wikipedia, Open-Meteo weather, currency/world clock), best-answer quality gate with sources/confidence and Muse escalation, Creative Studio (ideas/scripts in Jay's Hinglish, style-intensity dial, world-class benchmarks), Workflow manager (tasks/calendar/shoot checklist/posting/morning briefing), Life advice modes, and YouTube Learning (link -> structured notes, searchable, benchmark vs Jay). See docs/BRAIN.md, docs/ALL_ROUNDER.md, docs/YOUTUBE_LEARNING.md. **0.3.0** added signing + ownership: Jarvis is stamped as Jayesh
Bablani's everywhere macOS looks (bundle ID `com.jayeshbablani.jarvis`,
copyright in `Info.plist`, proprietary `LICENSE`, source headers), and
`./sign.sh` signs the app and DMG with Jay's free self-signed
"Jayesh Bablani" certificate (one-time setup in `docs/SIGNING.md`;
clearly reported ad-hoc fallback until it exists). It also turns on
Jay's standing auto-download permission (below). Phase 2 (0.2.0) added
a learning core (local memory, aliases, automation
proposals Jay approves), a video edit engine (learn a reference video's
style, edit Jay's clips, FCPXML for Final Cut), an in-app Setup Centre
that downloads free modules (ffmpeg, models, voices) with progress and
resume, and DMG installer packaging. See `CHANGELOG.md`,
`docs/LEARNING.md`, `docs/EDIT_ENGINE.md`, `docs/SETUP_DOWNLOADS.md`.

**Cost: ₹0.** No subscriptions, no API keys, no Google AI key, no Apple
Developer account. Speech recognition and commands run on-device where
macOS supports it (see "Honest limits" below).

> **Verification status:** this project was written and statically checked
> on a Linux VM (brace/symbol checks, plist validation, build-script syntax).
> It has **not** been compiled yet — only a Mac can compile a Mac app.
> The first `./build.sh` on Jay's MacBook is the real compile test. If Swift
> reports errors, send them back to Muse and they will be fixed.

---

## Install on Jay's Mac (step by step)

1. Unzip `jarvis-mac.zip` somewhere permanent, e.g. `~/Developer/jarvis-mac`.
2. Open Terminal in that folder:
   ```bash
   cd ~/Developer/jarvis-mac
   ```
3. **Install full Xcode (free, required — Command Line Tools alone are
   NOT enough).** Jarvis uses SwiftUI's `@State` macro, whose compiler
   plugin (`SwiftUIMacros`) ships only with full Xcode. With only the
   Command Line Tools the build fails with
   `external macro implementation type 'SwiftUIMacros.StateMacro' could
   not be found` plus a cascade of `$binding` / "self is immutable"
   errors — that is an environment problem, not a code problem
   (diagnosed on Jay's first M5 build, 2026-12-23).
   - App Store → search **Xcode** → Get/Install (free, ~12GB download;
     use Wi-Fi). No Apple Developer account or fee needed.
   - Point the tools at Xcode and accept the licence:
     ```bash
     sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
     sudo xcodebuild -license accept
     ```
   - Verify:
     ```bash
     xcode-select -p    # expect /Applications/Xcode.app/Contents/Developer
     swift --version
     ```
   - If Xcode asks to install additional components on first launch,
     let it finish, then build.
4. One-time, before the first build (2 minutes, free): create Jay's
   signing certificate so every build is signed as Jayesh Bablani and
   macOS privacy grants survive rebuilds — Keychain Access →
   Certificate Assistant → Create a Certificate… → Name
   `Jayesh Bablani`, Identity Type `Self Signed Root`, Certificate Type
   `Code Signing`. Then `./sign.sh --check`. Full steps, the openssl
   alternative, and backup advice: `docs/SIGNING.md`. (Skipping this
   still works: builds fall back to ad-hoc signing, loudly reported.)
5. Build and install — or make the DMG installer (Mac's equivalent of
   an .exe installer) and drag Jarvis into Applications:
   ```bash
   ./make-dmg.sh          # creates build/Jarvis.dmg + checksum
   open build/Jarvis.dmg  # drag Jarvis.app onto Applications
   ```
   Plain install without DMG also works: `./build.sh --install`.
   Note: the DMG can only be created on macOS (Apple's `hdiutil`), so
   this one command runs on your MacBook; everything else is ready.
6. First launch (self-signed by Jayesh Bablani, no developer fee / no notarisation): **right-click**
   `/Applications/Jarvis.app` → **Open** → **Open**.
7. Grant permissions when asked / in Jarvis Settings → Permissions:
   - **Microphone** — wake phrase + commands
   - **Speech Recognition** — turning voice into text
   - **Accessibility** — typing/dictation into other apps, simulator and
     Muse command injection
   - **Full Disk Access** — complete storage scans (largest/stale files)
   - **Screen Recording** — only if screenshot capture needs it on your macOS
   - **Automation** — per-app, macOS asks when Jarvis controls an app
8. Download the best free Jarvis voice (one time):
   System Settings → Accessibility → Spoken Content → System Voice →
   Manage Voices → English (UK) → download **Daniel (Enhanced/Premium)**.
   Jarvis picks it automatically. See `docs/VOICE.md`.
9. Optional, for Bluetooth voice control (free):
   ```bash
   brew install blueutil
   ```
   Without it, Jarvis honestly tells you to toggle Bluetooth in Control
   Centre instead of pretending.
10. Enrol your voice: Jarvis Settings → Voiceprint → your name → Enrol,
   read the three phrases. Read the voiceprint status note below.
11. Set your Simulator URL in Settings (open the simulator, copy its link).
    Muse URL defaults to `https://muse.ai`.

Jarvis lives in the menu bar, auto-starts after login (Settings toggle),
and the HUD opens from the menu bar icon. Global hotkey: **Cmd+Option+J**
toggles listening. Typed commands work in the HUD command bar too.

**First launch** opens the Setup Centre, and Jay's **standing
auto-download permission is ON by default**: Setup Centre modules
(ffmpeg for editing, speech/speaker/wake-word models, optional Piper
voice) and other licensed assets auto-download in the background after
first launch — no asking each time — checksum-verified before install,
then everything works offline. Every auto-download is logged, Jay gets
an after-notification with **undo**, and Settings holds the controls:
permission toggle, storage cap, and pause. The Daniel system voice is
the one exception: macOS only lets you download it in System Settings,
and Setup Centre guides you there.

Auto-download boundaries (built in): licensed assets only — no YouTube
ripping, nothing with unclear rights, no copyrighted sounds. Executable
code only from the Setup Centre catalog, only after its checksum
verifies. Everything fetched is written to the audit/ledger log. For a
trending sound whose rights are unclear, the working alternatives are:
preview it in Chrome; use a file Jay drops in his own SFX folder (logged
as user-supplied); use Instagram/TikTok's in-app audio libraries, where
trending sounds are already cleared for use there; or let Jarvis
auto-fetch a licensed sound-alike.

---

## What you can say (Hinglish + English)

- **Apps:** "Jarvis, Final Cut kholo" · "Chrome band karo" · "Spotify chalu karo"
- **Dictation:** "Jarvis, likho: kal shoot hai subah das baje" (types into the front app)
- **System:** "Wi-Fi band karo" · "Bluetooth on karo" · "Screenshot lo" ·
  "Volume badhao" · "Brightness kam karo" · "Lock kar do"
- **Power (always confirmed + Touch ID):** "Mac ko sula do" · "Shutdown karo" · "Restart karo"
- **Health:** "Battery kaisi hai?" · "Storage kitna full hai?" ·
  "Sabse bade files batao" · "Purani files dikhao" · "Duplicate files?" ·
  "Cache clear karo" (list first, your confirmation, Trash only) ·
  "Mac slow kyun hai?" · "Health report banao"
- **Simulator:** "Simulator kholo" · "Simulator me verdict batao"
- **Muse:** "Muse ko bolo Part 3 ka script check karo" — Jarvis opens Muse
  and types the task; **you press Enter** (auto-send is off by default,
  toggle in Settings if you ever want it)
- **One mode only:** Jarvis (Ultron removed in 0.9.9). Reply language: "talk in English" / "Hindi me bolo" / "match my language".
- **Learning:** "Mera editor matlab Final Cut" (teaches an alias) ·
  "Kya seekha?" · "Automation proposals batao" · "Seekhna band/chalu karo"
- **Editing:** "Reference seekho" · "Is clip ko edit karo" ·
  "Final Cut me kholo" · "Ye edit pasand aaya / pasand nahi"
- **Setup:** "Setup kholo" · "Kya download karna hai?"
- **Help:** "Jarvis, kya kar sakte ho?"

Continuous listening (Settings) keeps the mic open for the wake phrase
"Jarvis". Push-to-talk/hotkey is the privacy-friendlier default.

## Voiceprint — exact status

Enrolment is real: your three phrases are recorded and stored locally in
`~/Library/Application Support/JarvisMac/voiceprints/`. The speaker
verification model (sherpa-onnx, free/Apache-2.0) is **not yet wired** —
the integration point, threshold plan and anti-replay design are in
`Sources/JarvisMac/Voiceprint.swift` and `docs/SECURITY.md`. Until it lands:

> Voiceprint model not yet wired — enrolment samples saved; dangerous
> commands protected by confirmation + Touch ID.

So today, anyone in the room can trigger basic commands on an unlocked
Mac, but shutdown/restart/sleep/cache-deletion need your spoken/tapped
confirmation **and** Touch ID. Trusted-voice tiers (owner/trusted/unknown)
are modelled in code and Settings, and become enforcing once the model is
wired. Jarvis never stores or types your Mac password, and cannot unlock
your Mac before login — Apple blocks that for every app.

## Safety rules (built in, not optional)

- Allowlist command router — voice can never run arbitrary shell commands
- Deletions go to **Trash only**, with a confirmation list; system paths refused
- Dangerous commands: confirmation + Touch ID step-up
- Audit log: `~/Library/Application Support/JarvisMac/audit.log`
- No password storage, no pre-login unlock, no actor voice cloning
- Data stays on your Mac; the only things that leave are what you dictate
  into Muse or the simulator
- Standing auto-download permission ON by default (Settings toggle,
  storage cap, pause): licensed assets auto-fetched in the background,
  checksum-verified, logged, with after-notification + undo. No YouTube
  ripping, no unclear-licence or copyrighted sounds; executable code
  only from the catalog after checksum verification

## Honest limits

- **Not compiled yet** (see top). Expect possible small Swift fixes on first build.
- Speech: on-device recognition is required when the locale supports it;
  for locales that don't, Apple may use its speech service — Jarvis logs
  this once. en-IN / en-GB are recommended.
- Wake phrase is transcript-based in this MVP (continuous recognition +
  phrase match), not a dedicated always-on wake-word engine yet.
  Upgrade path: openWakeWord / sherpa-onnx keyword spotting (free).
- Bluetooth needs free `blueutil`; brightness keys are best-effort.
- Simulator/Muse typing needs Accessibility permission and the target
  text field focused; Muse typing waits ~2.5s for page load.
- Signing is self-signed, not Apple Developer ID / notarisation (paid,
  excluded by the free rule): Gatekeeper warns on other Macs and `spctl`
  rejects — expected, not a broken build. Signing + copyright + source
  history prove authorship; they cannot make copying impossible.
  See `docs/SIGNING.md`.
- Voice is a lawful approximation: macOS British system voice, tuned
  rate/pitch and butler phrasing — not Paul Bettany's voice, by design.

## Project layout

```
Package.swift                  SwiftPM, macOS 14+, no dependencies
build.sh                       build / --install / --zip, signs via sign.sh
sign.sh                        sign app/DMG as Jayesh Bablani (self-signed,
                               ad-hoc fallback reported), --check, cert setup
LICENSE                        proprietary — Jayesh Bablani, personal use only
Resources/Info.plist           bundle + usage descriptions
Sources/JarvisMac/
  Models.swift                 shared contract: state, settings, health types
  JarvisApp.swift              menu-bar app, scenes, launch-at-login
  HUDView.swift                arc-reactor HUD, panels, log, confirmations
  SettingsView.swift           settings, permissions, voiceprint enrolment
  VoiceEngine.swift            speech recognition, wake phrase, TTS profiles
  CommandRouter.swift          Hinglish/English allowlist intents
  SystemControl.swift          apps, typing, Wi-Fi/Bluetooth, power, screenshot
  HealthModule.swift           battery, storage, cleanup, performance, reports
  Voiceprint.swift             enrolment, tiers, sherpa-onnx integration point
  Permissions.swift            permission checks + Settings deep links
  LearningCore.swift           local memory, aliases, pattern mining, proposals
  EditEngine.swift             reference analysis, edit plans, render, FCPXML/EDL
  SetupCentre.swift            first-run setup + in-app downloader catalog
make-dmg.sh                    DMG installer packaging (run on the Mac)
docs/VOICE.md                  voice matching + free voice downloads
docs/SECURITY.md               threat model and safety design
docs/SIGNING.md                signing, ownership, About credits, honest limits
docs/LEARNING.md               what Jarvis learns / never captures
docs/EDIT_ENGINE.md            edit pipeline, handoffs, copyright rule
docs/SETUP_DOWNLOADS.md        download catalog, licences, DMG steps
```

## Ownership

Jarvis for Mac © 2026 Jayesh Bablani. All rights reserved.
Bundle ID `com.jayeshbablani.jarvis`, version 0.9.9. Proprietary
software for Jay's personal use — no redistribution, no claiming
authorship (see `LICENSE`). Builds are signed with Jay's self-signed
"Jayesh Bablani" certificate; verify with `codesign -dvv
/Applications/Jarvis.app` (look for `Authority=Jayesh Bablani`) and
`shasum -a 256 -c Jarvis.dmg.sha256`. How signing works, its honest
limits, and the prepared About credits text: `docs/SIGNING.md`.

## Next phases

1. First compile on Jay's M5 + fix cycle; test wake phrase, dictation, HUD,
   learning dashboard, edit studio, setup downloads, DMG install.
2. Wire sherpa-onnx speaker verification (model now downloadable in-app);
   tune threshold with Jay's samples vs Ankit/Sia impostor samples;
   enforce trusted/unknown tiers.
3. Dedicated wake-word engine using the downloaded wake-word model.
4. Whisper word-timed captions in the edit engine (model downloadable
   in-app); tighter simulator bridge.
5. Piper local TTS playback for a richer Jarvis/Ultron voice, still free.
6. iPhone companion via Shortcuts (Apple blocks true always-listening there).


## Phase 3 (v0.3.0)

- **Asset Scout** — Jarvis opens Chrome during edits and autonomously
  fetches licensed SFX/music (ON by default, storage cap, pause, undo,
  licence ledger). No ripping copyrighted/unclear-rights audio; see
  [docs/BROWSER_ASSETS.md](docs/BROWSER_ASSETS.md). Final approval cleans
  unreferenced downloads ("final hai, approve karta hu").
- **Photo Studio** — reference-grade learning, face-aware crops, reel
  covers, batch export; see [docs/PHOTO_STUDIO.md](docs/PHOTO_STUDIO.md).
- **Signed by Jayesh Bablani** — bundle `com.jayeshbablani.jarvis`,
  © 2026 Jayesh Bablani, self-signed certificate signing for app + DMG;
  see [docs/SIGNING.md](docs/SIGNING.md) and [LICENSE](LICENSE).
