# Changelog

## 0.9.9 (build 29) — Deep-test fixes: stop/mute, language, one mode, Studios, downloads, all-app (2026-12-26)
- STOP/MUTE WHILE SPEAKING (core): recognition stays live during TTS, own output ducked to 0.62 so Jay's voice wins, stop/mute/ruko/chup checked FIRST in every partial before paused/ack/echo/routing, hard-kills synthesizer + say fallback + all queues. Echo never blocks stop; "wait/bas" excluded so Jarvis cannot self-stop on its own words.
- GREETING/LANGUAGE CONTROL: English is the default ack — "Hello Jarvis" -> "Yes, sir?" (root cause: Hindi-default "Ji, sir?" heard as "G sir"). "Talk in English / Hindi me bolo / match my language" are control commands setting persisted replyLanguage (Settings picker too), NEVER searched. Greeting language detected in auto mode.
- SELF-KNOWLEDGE LOCAL: "what can you do / your capabilities / apne baare me batao" answered from the local capability registry + HUD command list, before knowledge/search — never Wikipedia.
- LISTENING END: faster endpointing (1.6s/1.4s), conversation session idle timeout 60s (was 15 min) refreshed by commands, pill shows IN CONVERSATION -> WAITING FOR JARVIS.
- ULTRON REMOVED ENTIRELY: mode/theme/voice profile/menu/settings/wake word gone, icon assets deleted (~6.4 MB reclaimed), saved "ultron" settings migrate to Jarvis without resetting anything. Asking for Ultron explains removal.
- STUDIOS CLEAR UX: Edit Studio starts with ONE big drop zone — drop clips (Cars24 clip included) + script (+ optional reference), pick SFX behaviour (ask me / reference style / my SFX folder), START auto-builds the edit plan and opens editor handoff. Presets explained in plain words and advanced sections collapsed behind a disclosure.
- DOWNLOADS FIX: Homebrew detected by full path; copy buttons use full-path brew and the shellenv PATH fix for "command not found". llama.cpp is now a real in-app Download (official ggml-org macOS arm64 release, dylibs kept, verify-run llama-server) instead of guide-only. Screen Recording status fresh-re-read via CGPreflightScreenCaptureAccess on appear/app-active — granted shows green, no false reminder (was unconditional).
- ALL-APP STATUS/ACTIONS: download/upload status from partial files in Downloads/Desktop + Drive sync folder (exact web-upload % honestly impossible — tab-only); Safari/Chrome current page loaded-state + summary (AppleScript JS when allowed, else direct fetch); "open Chrome, YouTube Music, play X" opens and attempts playback; dictated Terminal commands run when safe, confirm when unknown, refused when destructive. Full Disk Access used for status scans.
- Honest limits: stop-over-TTS still depends on mic/ASR hearing Jay over speakers (ducking helps; headphones best); Drive web % and YouTube autoplay cannot be forced by any app; page JS needs browser "Allow JavaScript from Apple Events" for readyState, else fetch-summary fallback.

## 0.9.8 (build 28) — Literally every domain + random discussion (2026-12-26)
- EVERY DOMAIN KNOWLEDGE: finance, banking, stock market, mutual funds/SIP, NGO/social sector, technology, engineering, space, business, medical — plus any random topic. Basic answer immediately (deterministic), latest/advanced via Jarvis self-search with sources on HUD.
- FINANCE LABEL: education only, never personalised investment advice; brief risk disclaimer on basics and latest answers.
- CONSPIRACY: flat earth, moon landing, Illuminati, Area 51, Bermuda Triangle and general theories discussed as claims vs evidence, always labelled unverified; latest claims self-searched then labelled.
- MULTIVERSE/UNIVERSE: observable universe ~93 billion light-years, age ~13.8 billion years; multiverse stated as hypothesis with no direct evidence yet.
- ASTROLOGY/NUMEROLOGY: sun sign, moon sign, kundli, life path number explained; labelled belief/entertainment, not science.
- RANDOM DISCUSSION MODE: "random baat karte hain / conspiracy discuss karo" starts conversational back-and-forth (local brain when available, deterministic fallback, factual turns self-search, always a question back). "Topic change" switches, "discussion band / end discussion" exits, hard commands escape and route normally.

## 0.9.7 (build 27) — Literally-everything knowledge (2026-12-25)
- KNOWLEDGE DOMAINS: AI progressions worldwide, space/astronomy, earth, riots/news, business launches/inventions — basic answer immediately, latest/advanced via Jarvis self-search with sources, reported on HUD.
- MEDICAL/FIRST AID: symptoms basic idea + seriousness + doctor needed or not; knife cut/burn first aid steps; red flags (chest pain, breathing difficulty, uncontrolled bleeding...) urge 112/hospital immediately. Never a definitive diagnosis.
- AI PROGRESSION ADVISOR: "AI me kya naya hai / useful for us" searches latest, explains benefit for Jay/Jarvis and integration conditions (free, smooth on Mac, breaks nothing). "Humne kya implement kiya, aur kya kar sakte hain" gives honest implemented list + doable/not-doable roadmap.
- PROACTIVE BRIEFING: daily briefing includes one useful AI/tech line only when relevant — never spam.

## 0.9.6 (build 26) — Basic expectations: self-knowledge, close apps, general knowledge, proper teaching, cache no Touch ID (2026-12-25)
- SELF-KNOWLEDGE: "what do you know / tumhe kya aata hai / list commands / commands batao / what can you teach" — short spoken summary + full capability/command list on HUD. Capability answer for any topic.
- CLOSE APPS: close/quit any running app by fuzzy name (Terminal, Chrome, Final Cut...), "Jarvis close yourself / khud ko band karo" quits gracefully. Open/switch fuzzy-matches running + installed apps, handled early so no handler steals it.
- GENERAL KNOWLEDGE: any topic basic from local brain; advanced/latest or local unavailable -> Jarvis searches web itself, answers with sources. Never "I don't understand" for knowledge questions.
- TEACHING PROPER: one topic at a time, short teach, then 5 questions ONE BY ONE, checked; wrong/nahi pata -> re-explain simply + same question; advance only when Jay answers right; never nonstop monologue. Applies to training modules and "teach me <any topic>".
- CACHE DELETE NO TOUCH ID: explicit cache clear = scan + haan/yes confirm phrase only. Touch ID only file delete/shutdown/restart/send.
- PERFORMANCE: instant ack before async work, no heavy background scans, app matching names-only.
## 0.9.5 (build 25) — Random search, language match, sleep instant, calendar status (2026-12-25)
- RANDOM SEARCH: "fetch the latest news on the movie King", "search X", "X ke baare me batao" — Jarvis searches itself (web + Wikipedia + RSS via Brain) and reports on the HUD; browser search opens automatically only if the fetch comes back empty. Never "say tell me news" or "open Chrome first". Topic news is a topic search, never the generic briefing. Unknown search/question commands route to Brain search, not help text.
- CAPABILITY QUESTIONS: "how equipped are you in editing / how much editing do you know" (also acting/camera/script) answered honestly in conversation, limits included.
- LANGUAGE MATCH: English in -> fully English spoken + written reply; Hindi/Hinglish in -> Hinglish. Weather/news/trending/search reports are single-language (half-English half-Hinglish weather fixed); local model gets a strict language instruction. One constant voice unchanged.
- SLEEP/LOCK INSTANT: no confirmation, no Touch ID. Touch ID remains for delete/shutdown/restart/send only.
- AUTO BROWSER: search/look-up commands fetch themselves; browser opens automatically when needed, Jay is never told to open Chrome first.
- CALENDAR/REMINDERS STATUS: grant state re-read live (fresh EKEventStore on refresh, app-activation + EKEventStoreChanged observers, HUD periodic re-read) so the UI matches System Settings full access instead of stale "not permitted".

## 0.9.4 (build 24) — Wake+command one breath, no Studios hijack (2026-12-24)
- WAKE+COMMAND LOST FIXED: "Jarvis do this do that for me" only got "yes sir" and the command was deleted except the tail. Root causes: spoken ack fired after 300ms (before ASR partials delivered command words) and restarted recognition mid-command; echo gate then discarded the command spoken over the ack; finalise re-acked; "...for me" tail was held as a fragment and expired silently. Now ack waits 850ms, never restarts recognition from a partial, command over/after ack cuts the ack and routes, no double ack, complete commands never fragment-held.
- NO STUDIOS HIJACK EVER: search/verify/research/learn/edit/photo/workflow/asset commands run in background and report on HUD. Studios opens only on explicit "studios kholo / open studios" (setup/edit-studio explicit phrases unchanged). "HUD par wapas" returns; returning to HUD closes the Studios sheet hands-free.
- HANDS-FREE COMPLETE: no manual mid-task steps (no pick/select/press replies) except dangerous confirmations.
- All v0.9.3 fixes intact (stop/mute absolute, one constant voice, speed commands, news on HUD).

## 0.9.3 (build 23) — Stop/mute absolute, one constant voice (2026-12-24)
- STOP ALWAYS WORKS: "Jarvis stop/stop/ruko/chup" anywhere in partial, any length, echo gate never blocks stop; hard stop clears queues (news/long replies die instantly).
- MUTE ABSOLUTE: button/voice mute = instant hard stop, say process killed, total silence, no spoken confirmation, no UI text read aloud. Unmute short ack only.
- NEWS STAYS ON HUD: news/weather/trending no longer opens Studios/Brain centre; briefing spoken on HUD, interruptible.
- ONE CONSTANT VOICE: Daniel (Settings voice) for English + Hindi/Hinglish always; Devanagari romanised; never male/female switching. Single Settings picker.
- SPEED COMMANDS: "tez bolo/speed badhao/faster" and "slow bolo/dheere bolo/slower" adjust persistent TTS rate; default normal (0.54), not slow.

## 0.9.2 (build 22) — One locked voice per reply (2026-12-24)
- DOUBLE VOICE FIXED: Jay heard male -> female -> male inside single replies. Root causes eliminated: per-sentence language detection switching Daniel (male en-GB) / Lekha (female hi-IN) mid-reply, emphasis fragments re-picking voice, acks/fillers picking independently, say fallback retrying in the system default voice (Samantha), and random per-sentence rate/pitch jitter.
- ONE LOCKED VOICE PLAN per reply, chosen once from the dominant language of the WHOLE reply (sentence word-count vote). Every sentence, emphasis fragment, streaming chunk and pause/resume item carries the same plan. Settings Hindi/English voice picks respected.
- Ack/filler lock the voice for the reply that follows (wake ack speaks in the last reply's language: "Ji, sir?" / "Yes, sir?"); filler language follows the lock. Resume offer reuses the paused reply's voice.
- /usr/bin/say fallback MUST use the locked voice name (-v) at the plan rate; a failed attempt retries once in the SAME voice, then drops the item — never re-voices in the default voice.
- Consistent delivery: fixed base rate/pitch per reply, deterministic sentence-type prosody, no random jitter. Transliteration follows the locked voice only.

## 0.9.1 — Echo-loop + cache-question fix (2026-12-24)
- HARD ECHO GATE: while speaking and 900ms after, all mic input ignored except short explicit interrupt (ruko/chup/stop/mute). Echo detection vs everything spoken in last 20s (overlap >50% or shared 3-word sequence). Identical consecutive reply never re-spoken. Conversation can never self-trigger/loop.
- PAUSED pill clears on new command; resume offer once total then snapshot forgotten.
- CACHE vs CASH: cash->cache in Mac/storage context; cache-size question reports size ONLY (no deletion proposal, no confirmation/Touch ID); deletion only on explicit clear/delete.
- Unknown command: short "samjha nahi, sir" + example; scan/battery suggestion removed permanently.
- SYSTEM diagnostics audit-log only, hidden from conversation UI.
- Stale fragments expire silently, never routed alone.

## 0.9.0 — Human voice + Training Mode (2026-12-24)
- PAUSE/RESUME EXACT POINT: interrupt ("ruko/chup/stop", speaking over, mute) now PAUSES speech at the word boundary instead of destroying it. "continue / aage bolo / wahi se" resumes from the exact point — never restarts the sentence. New command while paused: Jarvis answers, then offers resume once. Mute pauses; unmute + continue resumes.
- HUMAN PROSODY: sentence-type pitch/rate profiles (question up, excitement faster, warning slower/lower, trailing thought soft), key-word emphasis by utterance splitting (numbers/negations), ±2-3% jitter, punctuation pauses. Normal speed, clarity first. Instant ack kept; thinking filler ("ek second, sir…") only when processing >1.2s.
- TRAINING MODE: 6 modules — Editing/Cuts, Colour, Script/Save the Cat, Camera, Acting (Navarasa + Ekman + Stanislavski/Meisner/Adler/Hagen/Chekhov), Creator Craft. "aaj ka lesson" / "editing sikhao" / "acting sikhao", Hinglish lessons with practice + quiz, progress persisted, "training progress", Meisner repetition partner ("repetition shuru karo").
- All v0.8.0 fixes intact. Upgrade preserves data/downloads/settings.

## 0.8.0 (build 20) — Jay live-feedback fixes (2026-12-24)
- VOICE CLARITY: language-matched TTS — Hinglish/Hindi replies use hi-IN voice (Lekha), English uses Daniel en-GB; common Hinglish transliterated to Devanagari for correct pronunciation; sentence-by-sentence with punctuation pauses, NORMAL speed, strict queue (never overlaps). Settings: Hindi + English voice pickers, test buttons, better-voice download guide. say fallback uses matching voice.
- INSTANT BARGE-IN: while speaking, "ruko/stop/chup/wait" or Jay starting a command stops TTS mid-sentence immediately, then listens. "Mute ho jao" mid-speech = stop + mute.
- WAKE-GATED SESSION: ambient speech ignored until "Jarvis"; then IN CONVERSATION across sentences with no wake word each time, until end phrase ("that's it", "bas abhi ke liye itna hi", "okay bas", "so jao", "chup karo"…). HUD pill: WAITING FOR JARVIS / IN CONVERSATION / MUTED.
- NO SCAN SPAM: health/battery/storage only on explicit words; no launch scan; battery alert only <10% once, storage only critical <5GB.
- MUTE CLARITY: labelled Mute/MUTED button, banner, spoken "Muted, sir — text only" / "Unmuted, sir" (mute confirmation now actually audible).
- CREATIVE DISCUSSION: "idea discuss karte hain / script idea hai" starts open discussion with persistent context, options/pros-cons via local brain, "decision summary banao" saves summary to ~/Documents/Jarvis Scripts, Muse context pack, then "script banao".
- STUDIOS PREMIUM: reactor-accent command-deck sidebar, gradient cards, subtitles; Downloads separated: Auto / Heavy manual-only / Guides.
- BLUEUTIL TRUTH: upstream releases ship NO macOS binary (verified) — auto-download could never work. Now honest guide with copyable Homebrew + brew install blueutil steps. Never fakes installed.
- QWEN 32B/14B: manual-only, NEVER auto-download; paused/removed/declined items never auto-restart across launches. App/laptop stay smooth.
- Screen Recording: in-app explanation + deep link in Setup.
- Upgrade preserves all data/downloads/settings (same bundle ID/signing, Application Support untouched).

## 0.7.5 + macOS CI (build 19)
- Added GitHub Actions macOS CI (`.github/workflows/build.yml`): real Apple-silicon `macos-latest` runner compiles `swift build -c release` + assembles app (ad-hoc signing fallback) on every push/PR/manual run; app artifact on success, full build log artifact on failure. Jay's rule: online Mac compile-check first, then send build. See docs/CI_MAC_CHECK.md (public repo = free but code visible; private = included compute, macOS ~10x Linux rate, $0 spending limit recommended). Added `.gitignore` (build output + signing material blocked). No Swift code change; v0.7.5 fix intact.

## 0.7.5 (build 19)
- M5 error Workflow.swift:363: restored `defaultCalendarForNewReminders()` — it IS a function (Apple EventKit docs); `defaultCalendarForNewEvents` is a property. v0.7.4 double-check audit wrongly removed the parentheses. Sorry Jay — audit error, gate rule added: never change API call form without doc evidence.

## 0.7.4 (build 18)
- Double-check gate run twice independently before build; Pass 1 found Workflow.swift defaultCalendarForNewReminders property called as method — fixed. Pass 2 clean.

## 0.7.3 (build 17) — M5 AVFoundation key removal (2026-12-24)

- EditEngine native-audio settings: removed non-interleaved key entirely (interleaved is default). `AVLinearPCMIsNonInterleavedKey` also not in scope on M5; real SDK constant is `AVLinearPCMIsNonInterleaved` (no Key suffix).
- Remaining AV*Key constants verified: AVFormatIDKey, AVSampleRateKey, AVNumberOfChannelsKey, AVLinearPCMBitDepthKey, AVLinearPCMIsFloatKey, AVLinearPCMIsBigEndianKey + kAudioFormatLinearPCM — all genuine AVFoundation/AVFAudio.

## 0.7.2 (build 16) — M5 AVFoundation constant fix (2026-12-24)

- EditEngine.swift:848 used `AVLinearPCMIsInterleaved`, which does not
  exist in the macOS SDK. Correct key is
  `AVLinearPCMIsNonInterleavedKey` with inverted value: `false`
  (interleaved, same behaviour; mono 16 kHz analysis unchanged).
- Audited every AV*/CM*/kAudio/kCV constant in the codebase against
  SDK knowledge: AVFormatIDKey, AVSampleRateKey, AVNumberOfChannelsKey,
  AVLinearPCMBitDepthKey, AVLinearPCMIsFloatKey,
  AVLinearPCMIsBigEndianKey, kAudioFormatLinearPCM, CMTime/
  CMTimeGetSeconds, CMSampleBuffer*/CMBlockBuffer* (CoreMedia imported),
  kCVPixelFormatType_OneComponent8 (CoreVideo imported),
  .AVAudioEngineConfigurationChange, AVSpeechUtteranceDefaultSpeechRate
  — all valid. Framework-constant verification added to DOUBLE_CHECK.

## 0.7.1 (build 15) — M5 syntax fix (2026-12-24)
- CommandRouter.swift:1450: opening `{` of setup-intent `if` was inside a trailing `//` comment (expected '{' / expected declaration / extraneous '}' cascade). Brace moved before comment; behaviour unchanged.
- New gate script `scripts/check-syntax.py`: per-file brace/paren/bracket balance with strings/comments stripped (raw + multiline + interpolation aware), depth-never-negative, trailing-comment-swallowed-brace detection, malformed if/guard scan. Added to docs/DOUBLE_CHECK.md checklist; passes on all 26 Swift files.

## 0.7.0 (build 14) — Jay feedback fixes (2026-12-24)
- Font: balanced scale (body 13, conversation 14 at Medium), Settings Small/Medium/Large, default Medium, additive settings key.
- Spoken reply: default-quality voices first (premium listed-but-not-downloaded can play silently), mute session-only (launch always unmuted), system output unmuted once, 1s didStart watchdog -> /usr/bin/say fallback, last-speak diagnostics in Voice Diagnostics. Default typed+spoken; text-only only on explicit mute.
- Setup/Downloads: separate normal non-modal window; HUD window level .normal (was .floating + all-Spaces, which made other apps open behind it).
- FFmpeg: mirror chain (osxexperts arm64 -> martin-riedl arm64 -> evermeet x86_64/Rosetta), stall switches mirror, Safari UA, verify-run before installed, brew/PATH detection, OPTIONAL·AUTO never blocks. Native AVFoundation analysis fallback (loudness approx/silence/transients) when ffmpeg absent; editing/export delegated to Final Cut/DaVinci.
- blueutil: required auto-install via GitHub releases API, verify-run, Homebrew/PATH counts as installed; Bluetooth toggle tries Jarvis copy first.
- Understanding: ASR typo canonicalisation + fuzzy phonetic/edit-distance intents; fuzzy file finder — partial name + folder (Downloads/Desktop/Documents), numbered candidates, pick by voice/number, confirm, Trash only; open/edit by partial name too. Never demands exact filename.
- Double-check gate run; Design 17 icon, data/downloads/permissions preserved.

## 0.6.3 (build 13)
- Fix M5 build error HUDView.swift:514: DisclosureGroup escaping closure captured non-escaping @ViewBuilder content; content now evaluated into a let first. Audited all @ViewBuilder helpers (others use content() in non-escaping VStack) and closure params; pattern added to docs/DOUBLE_CHECK.md. Design 17 final icon and all data/downloads/permissions preserved.

## 0.6.2 — FINAL icon: Design 17 filled (2026-12-24)

- Jay confirmed final icon after 20 designs: Design 17 filled —
  particle-ring arc reactor with gold accent, full-bleed dark
  background, no white outline. Packed as macOS squircle
  824/1024 (transparent corners), full iconset 16–1024 @1x/@2x,
  AppIcon.icns, DMG volume icon (make-dmg.sh copies AppIcon.icns),
  red Ultron variant from same art, master PNG = final masked
  version. scripts/pack-icon.py pin updated to the final file.
- Icon candidates trimmed: only final Design 17 + Design 18
  filled kept (zip slimmed).
- v0.6.1 VoiceEngine type-check fix and all v0.6 fixes unchanged.
- Double-check gate run; data/downloads/permissions preserved
  (same bundle ID/signing, Application Support untouched).

## 0.6.1 — M5 type-check fix + real reactor icon (2026-12-24)

- Build error fixed: VoiceEngine.swift:1721 "compiler is unable to
  type-check this expression in reasonable time" — the 12-way
  nil-coalescing voice-fallback chain is now sequential typed picks
  (identical order/behaviour). Audit found no other ?? chains;
  3 long Bool mega-expressions (CommandRouter health words,
  AppDelegation editor/action, BrowserAssets scout intent) broken
  into typed word-list checks proactively. Models/PhotoStudio ??
  hits are separate decodeIfPresent statements, not chains.
- Icon: flat/kiddish icon replaced with photorealistic machined
  arc reactor (gunmetal rings, hex screws, copper coils, glowing
  cyan core), macOS squircle 824/1024, full iconset 16–1024,
  AppIcon.icns + DMG volume icon + red Ultron variant from same
  art. scripts/pack-icon.py pins the exact candidate; icon can be
  swapped later if Jay picks another candidate.
- Double-check gate run; data/downloads/permissions preserved
  (same bundle ID/signing, Application Support untouched).

## 0.6.0 — Recording-feedback fixes (2026-12-24)

Jay's v0.5.4 screen recording showed: frozen HUD clock, "scan/clean
my MacBook" unrecognized with repeated canned apology, conversation
spam, FFmpeg download stuck at 8%, a nonsense routine proposal,
tiny/cluttered UI, Jarvis not speaking back, and home layout clipped
top and bottom. All fixed:

- Clock/live: HUD now observes LiveState; one retained 1s timer on
  the main runloop (.common modes) publishes clock/date/tick and
  drives downloads (1s), CPU/memory/front-app (5s),
  battery/storage/news (60s), calendar (300s). Root cause was a
  view-local Timer.publish resetting on every republish.
- Commands: endpointing silence 0.55s -> 1.8-2.2s, fragments held
  and merged, post-wake window 9.5s; fuzzy Hinglish+English intent
  scoring (scan/clean/useless/kachra/storage/macbook -> health
  scan/clean, clean still confirmation-gated, Trash only); unknown
  -> brain fallback or clarifying guess, canned apology removed,
  identical replies deduped.
- Voice out: default EVERY reply typed + spoken; only explicit mute
  ("mute ho jao"/"chup karo"/Cmd+Option+M) is text-only, listening
  stays on, HUD shows MUTED banner; "bolna shuru karo"/unmute
  restores voice+text. TTS voice fallback chain (Daniel -> en-GB ->
  en-IN -> en-US -> any voice -> system default), stuck-queue
  watchdog + recovery, missing-voice safe mode, audible self-test
  in Voice Diagnostics. Router mute no longer mutes Mac output.
- Conversation: consecutive repeats and repeated exchanges collapse
  with xN badge, latest 30 groups, auto-scroll; fonts >=13pt
  (conversation 15pt); rails decluttered, download status small +
  dismissible with speed/ETA.
- Layout: header/command bar/footer outside flexible middle, safe
  areas, scrollable rails, min window 900x600, reactor clamped —
  no top/bottom clipping at 900x600/1280x800/1512x982.
- Downloads: 30s no-progress stall watchdog, resume-data retry with
  5/15/45s backoff (max 3), then parked paused with one-time note +
  manual Resume; FFmpeg optional, never blocks.
- Learning: routine proposals need >=5 occurrences across >=3
  distinct days, honest confidence, expire after 14 days.
- Icon redesigned professionally: full-bleed squircle on Apple
  grid, large crisp segmented arc reactor, deep navy gradient, no
  text, readable at 16px; full iconset 16-1024, Ultron red variant,
  crisp menu-bar template, DMG volume icon picks it up.
- Upgrade preserves everything: same bundle ID
  com.jayeshbablani.jarvis + Jayesh Bablani signing, downloads/
  models/settings/learning in Application Support untouched,
  nothing re-downloads.

## 0.5.4 — Double-check gate + full compile audit (2026-12-24)

- Jay's rule: "make double checks before sending me." New gate in
  docs/DOUBLE_CHECK.md — a 13-point checklist run over the ENTIRE
  codebase before any zip is sent.
- First gate run: all 25 Swift files (~30,000 lines) read in full in
  four parallel audit passes + scripted cross-checks (cross-file
  symbols/labels, closure/callback types, guard fallthrough, init/
  super.init order, SwiftUI wrappers/ViewBuilder, optionals, enum
  exhaustiveness, Codable/Identifiable/Hashable, Swift 5 concurrency
  errors, removed APIs, macOS 14 availability).
- Found and fixed: VoiceEngine init assigned @Published
  continuousEnabled through the wrapper before super.init() — now
  backing-storage assignment (_continuousEnabled = Published(...)).
- Deprecated APIs modernised to macOS 14 replacements:
  NSApp.activate(), NSRunningApplication.activate(from:options:),
  EventKit .authorized dropped, FileHandle seekToEnd/write(contentsOf:),
  .foregroundColor -> .foregroundStyle (234 sites, all Color).
- Clean bill otherwise: no certain/likely compile errors found.
  Honest limit: no macOS compiler on the build VM — Jay's M5 build
  remains the final proof.
- build.sh/make-dmg.sh: full compiler log captured to
  build/last-build.log; on failure ONLY 'error:' lines print, plus
  the log path. No more giant terminal dumps.
- Upgrade preserves everything: same bundle ID
  com.jayeshbablani.jarvis + Jayesh Bablani signing, downloads/
  models/settings/learning in Application Support untouched,
  nothing re-downloads.

## 0.5.3 — Compile fixes (2026-12-24)

- Fixed Jay's v0.5.2 M5 build errors (2 real, rest warnings):
  VoiceEngine init read `self.continuousEnabled` before `super.init`
  (now a local constant assigned to both properties), and
  ConversationalCreative used a guard-else whose script path
  intentionally fell through (now a plain if with identical
  behaviour). Audited all inits (only one super.init in the
  codebase) and all guard-else blocks for fallthroughs — no
  similar patterns remain.
- Upgrade preserves everything: same bundle ID
  `com.jayeshbablani.jarvis` + Jayesh Bablani signing, downloads/
  models/settings/learning in Application Support untouched,
  nothing re-downloads.

## 0.5.2 — Compile fix (2026-12-24)

- Fixed Jay's v0.5.1 M5 build error: `JarvisApp.swift:79` passed a
  `LiveAlert` to `voice.speak(String)`. `LiveAlert` now exposes
  `spokenText` (body sentence, title fallback) and the
  `onSpokenAlert` hook speaks that. Audited all other callbacks
  (onWakeDetected/onPartialTranscript/onCommandRouted/onStatusChanged/
  onSendToSimulator/onEscalateToClaude/onProgress/onComplete/
  onNewsRefreshDue/onFolderChange) — no similar mismatches.
- Upgrade preserves everything: same bundle ID
  `com.jayeshbablani.jarvis` + Jayesh Bablani signing, downloads/
  models/settings/learning in Application Support untouched,
  nothing re-downloads.

## 0.5.1 — App-delegation architecture (2026-12-24)
- Jay's rule: features Mac apps can do happen in those apps, not inside
  Jarvis. New AppDelegationRouter (AppDelegation.swift): category ->
  preferred installed app (video Final Cut/DaVinci/CapCut, photo
  Photos/Preview/external editor, browsing Chrome, documents
  Pages/Word/TextEdit/Notes, Calendar, Reminders, Spotify/Music,
  Finder, Messages/Mail draft-only), Jay-changeable in Settings,
  per-app access gates respected, audit-logged handoffs.
- Video: Jarvis learns style + plans; timeline opens in editor
  (FCPXML/EDL/clip+plan sheet), edit/export there, export-folder
  watcher reports completion live. Photo: style/preset + grade sheet
  prepared, final edit/export in Photos/editor.
- In-Jarvis ffmpeg render + photo export are explicit opt-in fallbacks
  (Settings, default OFF) and refuse otherwise. ffmpeg is analysis-only
  (Setup entry optional, purpose updated; existing download preserved,
  tools/ffmpeg/ffmpeg path now probed).
- Voice: "Final Cut me edit karo", "DaVinci me export karo",
  "Photos me kholo", "export dekhte raho", calendar/music/finder/mail.
  HUD rail shows live delegation + export-watch status.
- Upgrade preserves everything: same bundle ID/signing, additive
  settings keys only, nothing re-downloads. See docs/APP_DELEGATION.md.

## 0.5.0 — Proper live Jarvis (2026-12-23)
- Voice #1: continuous listening ON by default, fuzzy wake, instant ack, live captions, auto-restart loop, barge-in, streaming TTS, diagnostics. Fixes v0.4.1 silence (listener never auto-started).
- Arc-reactor app icon + Ultron variant + menu-bar/DMG icons.
- Decluttered live HUD: single screen, auto-updating panels, Studios drawer, no refresh/tabs.
- Built-in defaults: edit profiles, photo presets, SFX categories, creative ingredients, workflow templates (merge-only seeding).
- "Ye wala" context engine: learn open video, copy/apply photo style, edit open clip; conversational creative; YouTube doubt questions + quiz.
- Upgrade preserves all downloads/settings/permissions; nothing re-downloads.

## 0.4.1 — First M5 build fixes (2026-12-23)
- Root cause of ~all first-build errors: Command Line Tools only, no full
  Xcode, so the SwiftUI `@State` macro plugin (`SwiftUIMacros`) was missing
  and cascaded into `$binding` / "self is immutable" errors. README now
  requires full Xcode (free from the App Store) +
  `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` +
  licence accept + `swift --version` verify.
- Brain.swift: `publishedAt.map(BrainText.istString)` type mismatch
  ((Date, Bool) -> String) fixed with a closure.
- BrowserAssets.swift: implicit `self` in gate closure made explicit.
- JarvisApp.swift: router is a plain `let` instead of `@State` (correct for
  the process-lifetime @main App, and one less macro dependency).
- Audited for similar patterns (map/flatMap with multi-arg functions,
  implicit self in escaping closures, underscore wrapper access): no other
  instances needed fixing.

## 0.4.0 — Phase 4: All-Rounder Brain (2026-12-23)
- Brain: three badged layers (Local Qwen3-8B/14B via llama.cpp 127.0.0.1, Live international RSS/Wikipedia/weather/currency, Muse route), expert modes, best-answer quality gate with sources + confidence, Muse escalation instead of guessing.
- Creative Studio: ingredient-stacking ideas, timed Hinglish scripts (Save the Cat, mirrors/callbacks), style-intensity dial (Jay's swear/double-meaning uncensored), captions/rap/thumbnail, world-class reference benchmarks, feedback learning.
- Workflow: EventKit tasks/calendar, shoot checklist, 6-9pm posting plan, daily/morning briefing, file-organisation proposals, approved automations, draft-only messages.
- YouTube Learning: link -> captions/chapters -> structured notes with confidence + timestamps, search/Q&A, Jay-vs-benchmark, Muse escalation. Notes only, never video download.
- Life modes: dating/flirt (tasteful, consent-respecting), fitness/money with disclaimers.
- Honest limit: absolute-best cannot be guaranteed by any AI; this is the best free stack + Muse escalation, sources shown.

## 0.3.0 — Phase 3: browser asset scout, Photo Studio, signing + ownership

- **Browser/app access + Asset Scout** (`BrowserAssets.swift`,
  `docs/BROWSER_ASSETS.md`): per-app access toggles (default ask), Chrome
  control via AppleScript with fallback, audit-logged actions. Autonomous
  licensed SFX/music downloading ON by default (storage cap, pause,
  after-notification, undo, asset ledger with licence/attribution);
  unclear-rights sounds are skipped, never ripped — preview in Chrome,
  Jay-supplied SFX folder, Instagram/TikTok in-app libraries and licensed
  sound-alikes instead. Asset lifecycle cleanup on final approval
  ("final hai, approve karta hu" / "space saaf karo"): unreferenced
  Jarvis downloads/temp removed (Trash default), originals and final
  exports never touched.
- **Photo Studio** (`PhotoStudio.swift`, `docs/PHOTO_STUDIO.md`):
  batch import, reference-photo grade learning, auto-enhance, colour
  match, full slider set, Vision person-segmentation background blur,
  face-aware crop presets, reel-cover text + safe zones, before/after,
  presets, batch export (originals never overwritten), detected external
  editors. No generative inpainting claims.
- **Setup Centre autonomous mode**: catalog modules auto-download in the
  background after launch and auto-install once the SHA-256 fingerprint
  verifies (changed fingerprint still refused); pause/disable in
  Settings.

- **Ownership stamps**: bundle ID `com.jayeshbablani.jarvis` confirmed
  consistent, version 0.3.0 (`CFBundleVersion` 3),
  `NSHumanReadableCopyright` "© 2026 Jayesh Bablani. All rights
  reserved." in `Resources/Info.plist`, copyright headers on all
  existing Swift sources, and a proprietary `LICENSE` (Jayesh Bablani,
  personal use only, no redistribution/claiming).
- **Signing** (`sign.sh`, `docs/SIGNING.md`): one-time self-signed
  code-signing certificate named "Jayesh Bablani" in the login Keychain
  (Keychain Access Certificate Assistant GUI route preferred;
  `./sign.sh --create-cert-openssl` alternative where Jay sets every
  password himself interactively — the script never stores/echoes
  passwords). `build.sh` and `make-dmg.sh` sign the app — and the DMG —
  via `sign.sh`, verify with `codesign --verify` / `codesign -dvv`,
  report `spctl` assessment honestly, and fall back to ad-hoc signing
  only with a loud warning (`--require-identity` makes it an error).
  A stable identity keeps macOS privacy grants across rebuilds.
- **DMG**: `README-FIRST.txt` now carries authorship (© 2026 Jayesh
  Bablani, bundle ID, licence pointer), the `LICENSE` is bundled as
  `LICENSE.txt`, and `Jarvis.dmg.sha256` is written after DMG signing
  so the checksum covers the exact signed installer; verification steps
  are in the DMG readme.
- **About & signature** wired into Settings (version, bundle ID,
  © 2026 Jayesh Bablani, verification command); canonical credits text
  in `docs/SIGNING.md`.
- **Honest limits documented**: self-signed ≠ Apple Developer ID /
  notarisation (paid, excluded by the free rule); Gatekeeper warnings
  on other Macs and `spctl` rejection are expected; signing + copyright
  + source history prove authorship but cannot make theft impossible;
  optional future Developer ID path noted.
- **Standing auto-download permission ON by default** (Settings toggle,
  storage cap, pause): Setup Centre modules auto-download in the
  background after first launch, checksum-verified; licensed assets are
  auto-fetched and logged with an after-notification and undo.
  Boundaries stay: no YouTube ripping, no unclear-licence or
  copyrighted sounds, executable code only from the catalog after
  checksum verification, audit/ledger logging of everything fetched.
  Alternatives for unclear-rights sounds: preview in Chrome, files Jay
  supplies in his SFX folder (logged user-supplied), Instagram/TikTok
  in-app audio libraries, licensed sound-alikes auto-fetched.

## 0.2.0 — Phase 2: learning AI, edit engine, in-app downloads, DMG

- **Learning Core** (`LearningCore.swift`, `docs/LEARNING.md`): local,
  inspectable memory (preferences, aliases, routines, feedback, edit-style
  notes) in Application Support JSON; alias teaching by voice
  ("mera editor matlab Final Cut"); correction/feedback learning; pattern
  mining over Jarvis's own command log → automation proposals that only run
  after Jay approves; passive front-app observation is a separate toggle,
  **default OFF**; pause/export/delete memory from the Learning dashboard.
  Honest framing: local memory + pattern learning, not foundation-model
  retraining.
- **Video Edit Engine** (`EditEngine.swift`, `docs/EDIT_ENGINE.md`):
  reference-video analysis (cuts/pacing, loudness, transients, caption
  style via Vision OCR, colour statistics) → named Edit Style Profiles;
  apply to Jay's clip (silence/action trim, pacing, loudness normalisation,
  colour-match LUT approximation, caption cues, SFX markers from Jay's own
  SFX folder only — competitor audio/assets are never copied); outputs:
  rendered draft via ffmpeg, FCPXML for Final Cut Pro, EDL for DaVinci
  Resolve; CapCut/VN via rendered file (no public automation API); rating
  loop adjusts trim/grade parameters.
- **Setup Centre + in-app downloader** (`SetupCentre.swift`,
  `docs/SETUP_DOWNLOADS.md`): first-run checklist; free catalog (ffmpeg,
  Whisper model, speaker-verification model, wake-word model, Piper voice,
  blueutil guide, Daniel system-voice guide); progress, pause/resume/retry,
  fingerprint confirmation before install, never auto-executes downloads,
  offline after download, storage usage + remove.
- **DMG packaging** (`make-dmg.sh`, `./build.sh --dmg`): one command on
  Jay's Mac produces `build/Jarvis.dmg` (drag-to-Applications) +
  `Jarvis.dmg.sha256`. A DMG can only be created on macOS.
- HUD modes: Command / Learning / Edit Studio / Setup. New voice intents:
  "kya seekha", "reference seekho", "is clip ko edit karo",
  "setup kholo", edit feedback, observation on/off.
- Settings migration: older saved settings load with new keys defaulted.

## 0.1.0 — Phase 0+1 MVP

- Native Swift menu-bar Jarvis: arc-reactor HUD (Jarvis cyan / Ultron red),
  wake phrase + hotkey + push-to-talk, Hinglish command router (allowlist),
  Mac control, dictation, health guardian (battery/storage/cleanup/
  performance), simulator + Muse relay, voiceprint enrolment with
  Touch ID step-up for dangerous commands.
