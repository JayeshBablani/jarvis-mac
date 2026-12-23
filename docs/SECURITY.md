# Jarvis security model

Jarvis can open apps, move files, and type into other apps on Jay's
MacBook. That power is only acceptable with hard limits. This document
is the contract every module is built against.

## Hard limits (agreed, non-negotiable)

- **Free / on-device only.** No paid APIs and no cloud service of
  Jarvis's own. Speech synthesis is Apple's on-device framework and the
  future voiceprint model (sherpa-onnx) runs locally. Speech
  *recognition* prefers on-device processing; if the chosen locale
  doesn't support it, Apple's framework may fall back to Apple's speech
  service — Jarvis logs a warning when that happens, and en-IN / en-GB
  are the recommended fully on-device locales.
- **No pre-login unlock.** Jarvis runs inside Jay's logged-in session.
  It cannot — and must not try to — unlock the Mac at the login window.
  That screen belongs to macOS (and FileVault); an app that could bypass
  it would be a security hole, not a feature. Jay unlocks with Touch ID
  or password as usual, then Jarvis is available.
- **No password storing or typing.** Jarvis never asks for, stores, or
  types Jay's macOS password or any other credential. When a dangerous
  command needs step-up authentication, macOS shows its own Touch ID /
  password prompt (`LocalAuthentication`) and tells Jarvis only
  yes-or-no.
- **No actor voice cloning.** See `docs/VOICE.md`.
- **No arbitrary shell.** Voice commands go through an allowlist router
  of named actions (open app, screenshot, dictate, health check, …).
  There is no "run this shell command" path, so a misheard sentence —
  or a malicious one — cannot turn into arbitrary code execution.

## Threat model

Who or what Jarvis must not obey, and what could go wrong:

| Threat | Example | Defence |
|---|---|---|
| Another person in the room | Family member, guest, or colleague tells Jarvis to delete files or send a message | Voice tiers (owner/trusted/unknown) once verification is wired; until then, confirmation + Touch ID on anything dangerous, and unknown-voice refusal is the design target — see honest status below |
| TV / video / podcast audio | A video says something that sounds like a command | Wake phrase + command grammar (allowlist router); dangerous actions still need confirmation + Touch ID, which a TV cannot provide |
| Replay attack | Someone plays a recording of Jay's voice | Planned anti-replay: random spoken phrase per dangerous attempt (transcript must match) + voice match + Touch ID. A recording cannot answer a fresh random phrase |
| Similar voice / impersonation | A relative who sounds like Jay | Threshold tuned on Jay's samples biased toward false-reject for dangerous commands; Touch ID remains the final gate |
| Jay with a cold / tired / noisy room | Genuine voice scores low | False-reject is safe: Jarvis asks again or falls back to Touch ID. Convenience degrades, security doesn't |
| Misheard command | Speech recognition garbles a name or number | Confirmation gate shows/speaks exactly what will happen before moderate/dangerous actions; dictation into Muse is typed, not auto-sent, by default |
| Malicious dictated content | Text Jay dictates (or pastes via voice) contains instructions aimed at Muse | Jarvis only types what Jay dictates; Jay reviews and presses Enter himself (`autoSendToClaude` defaults off). Treat dictated text as untrusted input to any AI |
| Stolen / unattended unlocked Mac | Someone sits down at Jay's logged-in MacBook | Dangerous commands still need Touch ID; macOS screen-lock settings remain Jay's responsibility — Jarvis is not a substitute for locking the Mac |
| Jarvis itself making a mess | Bug deletes or overwrites the wrong file | Trash-only deletion, protected paths, confirmation gates, audit log (below) |

## Voiceprint tiers and their limits

- **Owner (Jay):** safe, moderate, and dangerous commands. Dangerous
  still requires confirmation + Touch ID.
- **Trusted** (people Jay enrols): safe and moderate only. Never
  dangerous, even if they ask nicely.
- **Unknown:** refused everything.

Enrolment records three 4-second phrases per person into
`~/Library/Application Support/JarvisMac/voiceprints/<name>/`
(`phrase1.wav` … `phrase3.wav` + `profile.json`). Removing a voice
deletes those samples outright — biometric recordings are not left in
the Trash.

**Honest status:** the speaker-verification model (sherpa-onnx speaker
embeddings, Apache-2.0) is a Phase-0 spike and is **not wired yet**.
Enrolment samples are saved and ready to backfill embeddings from, but
today Jarvis cannot actually tell voices apart, and the app says so:

> Voiceprint model not yet wired — enrolment samples saved; dangerous commands protected by confirmation + Touch ID.

Until the model is integrated and tuned (cosine threshold ~0.5–0.6
starting point, calibrated on Jay's genuine vs impostor samples),
tier checks are bookkeeping by name, **not identity proof**. The real
interim safeguards are the confirmation phrase and Touch ID. When the
model lands, its known limits still apply — replay, similar voices,
illness, mic/room changes — which is why voice match will remain a
convenience gate in front of Touch ID for dangerous commands, never a
replacement for it.

## Confirmation gates and command risk

Every command is classified before it runs:

- **Safe** (open an app, tell the time, health check): runs directly.
- **Moderate** (quit an app, move files, type into another app):
  Jarvis states what it is about to do and needs Jay's confirmation.
- **Dangerous** (delete, empty Trash, system changes, sending
  anything): spoken confirmation **plus** Touch ID / system password
  step-up. Trusted voices cannot perform these at all; unknown voices
  cannot perform anything.

`confirmDangerous` defaults on. Turning confirmations off is Jay's
choice to make explicitly in Settings, never a default.

## File safety

- **Trash-only deletion.** Anything Jarvis deletes goes to the Trash
  (`FileManager.trashItem`), recoverable until Jay empties it. The one
  exception is voiceprint removal above, where leaving biometric
  samples in the Trash would be the unsafe option.
- **Protected paths are refused**, even for the owner by voice: system
  directories (`/System`, `/usr`, `/bin`, `/etc`), credential stores
  (`~/.ssh`, keychains, `~/.aws`, `~/.gnupg`), Jarvis's own app/support
  folders, and anything outside Jay's home that a voice command has no
  business touching. If Jay truly needs those changed, he does it
  himself in Finder/Terminal — by hand, eyes open.
- **Cleanup suggestions are suggestions.** Health/storage scans list
  large, stale, and cache files; nothing is deleted without Jay
  picking items and confirming.

## Audit log

Every command, reply, enrolment change, and refusal is appended to:

```
~/Library/Application Support/JarvisMac/audit.log
```

One timestamped line per event. If Jarvis ever does something
unexpected, this is the first place to look — what was heard, what was
decided, what ran. The log stays on the Mac; it is never uploaded.
Voiceprint samples live alongside it under `voiceprints/` (above).

## Permissions, explained

macOS privacy grants Jarvis may request. Each is Jay's switch to flip
in **System Settings → Privacy & Security**; Jarvis can only report
status and open the right pane (`Permissions.swift`).

| Permission | Why Jarvis needs it | If denied |
|---|---|---|
| Microphone | Hear the wake phrase, commands, and enrolment phrases | Jarvis cannot listen at all; enrolment refuses with an explanation |
| Speech Recognition | Turn speech into text on-device | No voice commands; typing still works |
| Accessibility | Type dictated text into other apps, control windows/UI | Dictation-into-apps and UI control unavailable |
| Full Disk Access | Storage/health scans that read protected folders (e.g. Mail, Safari data) | Scans cover only unprotected folders; sizes may under-report. Status is probed best-effort and shown as unknown when it can't be determined |
| Screen Recording | Screenshots Jay asks for | Screenshot commands fail with an explanation |
| Automation | Send Apple Events to specific apps (quit Music, control Finder, …). Granted **per app** by macOS at first use; there is no way to list these grants in advance, so Jarvis reports this as "per-app" | That one app refuses that one command; everything else still works |

Grant the minimum Jay actually uses. Jarvis should degrade gracefully
and say what is unavailable and why, never silently fail or nag-loop.

## What stays on the Mac, what leaves it

**Stays on the Mac:** wake-phrase listening, speech synthesis,
voiceprint samples and future embeddings, settings, the audit log,
health scans, and every command Jarvis executes locally. Speech
recognition stays on-device for locales that support it (en-IN / en-GB
recommended).

**May leave the Mac, disclosed:** if Jay picks a recognition locale
without on-device support, Apple's speech framework may send audio to
Apple's speech service for transcription; Jarvis logs a warning in that
case. And text Jay dictates into Muse (muse.ai) or the performance
simulator goes to that service under its terms, exactly as if Jay had
typed and sent it himself — by default Jarvis types and stops, and Jay
presses Enter. Beyond those two, Jarvis uploads nothing: no telemetry,
no audio, no logs.

## Summary

Voice is a convenience interface, not a lock. The locks are: macOS
login (Jay's, before Jarvis exists), the allowlist router (no arbitrary
commands), confirmation gates (nothing destructive by surprise),
Trash-only deletion and protected paths (mistakes are recoverable),
Touch ID step-up (dangerous actions need Jay's finger), and — once
wired and tuned — voiceprint tiers that refuse everyone who isn't Jay
or explicitly trusted.


## Phase 2 additions

- **Learning memory** stays in
  `~/Library/Application Support/JarvisMac/learning/` as inspectable JSON.
  Passive observation (front-app patterns) is off by default and never
  captures keystrokes, passwords, or content. Automation proposals never
  run without Jay's explicit approval, and approved automations still go
  through the normal command-router safety rules.
- **Edit engine** learns style parameters only from reference videos.
  Competitor audio, music, SFX and assets are never extracted or reused;
  SFX come from Jay's own folder. Rendering runs local ffmpeg with
  argument arrays (no shell), and exports are files Jay reviews in
  Final Cut/Resolve before publishing anything.
- **Downloads** are free, official-source items listed in
  `docs/SETUP_DOWNLOADS.md`. (Superseded in part by the standing
  auto-download permission below: Jay no longer confirms each install,
  but checksum verification, catalog-only executables, and logging all
  stay.) A changed fingerprint on a later download is refused.
- **DMG** is signed with Jay's self-signed "Jayesh Bablani" certificate
  once it exists (ad-hoc fallback, loudly reported, until then; no
  notarisation, no developer fee), so Gatekeeper needs
  right-click → Open on first launch. The DMG checksum file, written
  after signing, lets Jay verify the exact installer he built.

## Phase 3 additions (0.3.0)

### Standing auto-download permission

Jay has given standing permission for Jarvis to download without asking
each time. It is **ON by default**, with the controls in Settings:
permission toggle, storage cap, and pause.

- **Setup Centre modules auto-download in the background after first
  launch** (ffmpeg, speech/speaker/wake-word models, optional Piper
  voice, …), checksum-verified before install, then everything works
  offline. The Daniel system voice remains the exception macOS reserves
  for System Settings.
- **Licensed assets are auto-fetched and logged**, with an
  **after-notification** to Jay and **undo** (remove the asset and its
  ledger entry is marked undone). Jay reviews after the fact instead of
  approving before it; turning the toggle off, pausing, or hitting the
  storage cap stops further auto-downloads.
- **Audit/ledger logging:** every auto-download is written to the audit
  log / download ledger — what, from where, licence, size, SHA-256
  fingerprint, when, and whether it was later undone. Nothing is fetched
  silently.

Boundaries that do **not** move with this permission:

- **Licensed-only.** No downloading, ripping, or using sounds/assets
  with unclear rights, and no copyrighted sounds. No YouTube ripping.
- **Executable code only from the Setup Centre catalog**, and only after
  its checksum verifies against the catalog fingerprint. A mismatch is
  refused, never installed. Auto-download never becomes "run arbitrary
  code from the internet".
- The storage cap is a hard stop, pause is immediate, and undo removes
  what was fetched.

Plain alternatives when a sound's rights are unclear:

- **Preview it in Chrome** — listen/reference without downloading it
  into a project.
- **Jay-supplied SFX folder** — files Jay drops in himself are usable
  and are logged as user-supplied (Jarvis did not fetch them and does
  not vouch for their rights; that call is Jay's).
- **Instagram/TikTok in-app audio libraries** — trending sounds there
  are already cleared for use inside those apps; pick the sound in-app
  at posting time.
- **Licensed sound-alikes** — Jarvis auto-fetches a licensed asset with
  the same vibe under the standing permission, logged with undo.

### Signing + ownership

Jarvis is Jayesh Bablani's proprietary software (© 2026 Jayesh Bablani,
`LICENSE`, bundle ID `com.jayeshbablani.jarvis`). Builds are signed with
Jay's free self-signed "Jayesh Bablani" certificate in the login
Keychain via `sign.sh` (see `docs/SIGNING.md` for the one-time setup,
verification commands, and honest limits):

- The **private key is the identity**. It never leaves the login
  Keychain except as a password-protected `.p12` backup Jay makes
  himself and stores privately — never in this repo, never shared.
  Whoever holds that key can sign as Jayesh Bablani.
- `sign.sh` never stores, echoes, logs, or passes passwords as
  arguments; Jay types them into macOS/openssl prompts himself.
- Ad-hoc fallback (certificate missing or signing failed) is always
  reported loudly, never silent; `--require-identity` makes it an
  error. Ad-hoc builds also risk macOS privacy grants resetting
  between rebuilds — a stable signing identity prevents that.
- Self-signed is **not** Apple Developer ID and **not** notarisation
  (paid, excluded by the free rule): Gatekeeper warns on other Macs and
  `spctl` assessment rejects. Expected, documented, not a defect.
- Signing + copyright + source history prove authorship and that a
  build is unaltered since Jay signed it. They cannot make copying or
  theft impossible — a stripped/re-signed copy is provably not Jay's
  signed build, which is the strongest position the free route offers.
- The DMG is signed too, and `Jarvis.dmg.sha256` is written after
  signing so `shasum -a 256 -c Jarvis.dmg.sha256` verifies the exact
  signed installer.
