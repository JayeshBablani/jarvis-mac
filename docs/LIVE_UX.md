# Live UX (v0.5.0)

Jarvis is now a full-time live, voice-first app. No refresh button, no top swipe tabs.

## Voice first (#1)
- Launch → continuous listening ON by default (after mic/speech permission), status pill shows LISTENING. No manual toggle needed.
- Say **"hello Jarvis"** → reactor flips instantly, live caption streams as you speak, "Yes, sir?" within ~half a second (Apple partial transcripts lag speech ~200–500ms; ack fires on first partial containing the wake word).
- Wake + command in one breath ("hello Jarvis, Chrome kholo") skips the ack and executes.
- Fuzzy wake: hello/hey/ok/oye/arre/suno + Jarvis, bare "Jarvis", common mis-hearings, Ultron, custom phrase.
- Never dies: recogniser sessions auto-restart on silence/error/timeout with backoff, watchdog revives dead sessions, permission re-grant auto-restarts listening. Status always visible: LISTENING / HEARING / THINKING / SPEAKING / MUTED / plain-language error with Fix-it.
- Barge-in: say "Jarvis, stop" (or ruko/chup/bas) to interrupt speech.
- Mute: Cmd+Option+M or menu bar. Privacy toggle in Settings → Voice Diagnostics.
- Diagnostics (Settings): mic/speech permission, live input level, last heard, recogniser state, Test Mic / Test Speaker / Simulate Wake.

Root cause of v0.4.1 silence: continuous listening defaulted OFF and nothing auto-started it; wake checked only after 1.2s silence with exact matching; errors killed listening with no retry. All fixed.

## Live HUD
One screen: arc reactor centre, live status, conversation stream, contextual cards only when needed, one command bar, one **Studios** drawer for Edit/Photo/Asset/Brain/Creative/Learning/Workflow/YT/Setup. Clock/battery/storage/downloads/next event/front app auto-update (LiveState engine: 1s clock, 5s CPU/memory, 60s battery/storage, folder watchers, calendar changes). Subtle "Live · updated" timestamp; spoken/push alerts toggleable.

## Defaults built in
First launch is ready, zero feeding: 4 edit style profiles (Dost-Family Fast Cut, Marvel Rant, Wholesome, Trending Retention), 4 photo presets (Reel Cover Punch, Warm Cinematic, Clean Bright, Moody Night), SFX starter categories, creative ingredient library (Jay/Ankit/Sia/dost-family/Marvel), workflow templates (Shoot Day/Post Day/Solo Tripod), remembered style intensity. Seeding merges by name — never overwrites Jay's own, deleted defaults stay deleted.

## App icon
Original arc-reactor icon (cyan; red Ultron variant), menu-bar template icon, DMG volume icon. Regenerate on Mac: `./scripts/make-icon.sh`.

## UPGRADE_PRESERVES_DATA
Upgrading to v0.5.0 does **not** re-download anything. Same bundle ID `com.jayeshbablani.jarvis` + same "Jayesh Bablani" signing identity → macOS permissions persist. All models/downloads/settings/learning/voiceprints/assets live in `~/Library/Application Support/JarvisMac/` (outside the .app); install is drag-replace of the app only, scripts never delete user data. Setup Centre detects existing modules by file presence/size and marks them installed; partial downloads resume. Settings migration fills only missing keys. Setup sheet does not reappear if setup was completed.
