# All-Rounder Phase 4 — Creative Studio + Workflow

© 2026 Jayesh Bablani. Proprietary — personal use only. See `LICENSE`.

Two new modules, both free and local-first:

- `Sources/JarvisMac/CreativeStudio.swift` — writer / director / editor room
- `Sources/JarvisMac/Workflow.swift` — day-runner: tasks, calendar, briefing,
  shoot checklist, posting schedule, file organisation, automations, drafts,
  morning briefing

## Honest framing (read this first)

Jay asked for "best in all categories, international/world-class standard."
The honest version: **no free local tool can guarantee "absolute best in the
world"** — that claim would be fake, and Jarvis doesn't fake. What is built
here is the **best free local stack plus escalation**:

1. Strong local template engines that work with zero model, zero network.
2. An injected Brain (local LLM) path that takes over when wired — every
   output is labelled with which engine produced it. Template output is
   never dressed up as AI.
3. World-class benchmark mechanics (reference profiles tagged by category +
   country) so drafts are measured against an international bar.
4. Options compared with pros/cons, a clear recommendation and a labelled
   heuristic confidence — never a views promise.
5. A **quality gate**: when local/template output is likely below Jay's
   standard, Jarvis offers the Muse route (copy-ready prompt, type-only
   handoff, Jay presses Enter) instead of pretending the draft is enough.
6. Live global trends / weather / news only through injected Brain-layer
   providers, with source labels. Without them, the UI says "not wired" —
   Jarvis never invents trends, weather or headlines.

## Creative Studio

### Expert modes
Writer (structure/dialogue/mirrors), Director (blocking, performance,
shootability in one flat / Ulhasnagar–Mumbai), Editor (cut points, pacing,
retention, Final Cut), or all three. The lens changes both the Brain prompt
and which notes the template script carries.

### Style intensity — Jay's dial, not censorship
Clean / Mild / **Full (Jay mode)**. Jay is an adult creator; his swear words
and double-meaning jokes are a style variable. The dial defaults to his
**last choice** and persists (`CreativeStudio.intensity.v1`). His premise
text is always carried through **verbatim**. Boundaries that stay at every
intensity: no explicit sexual content; dating/flirt material is tasteful and
consent-respecting (including a graceful exit line).

### Tools
- **Idea generator** — ingredient stacking (characters × situation × trend ×
  one unlike ingredient), hook line, twist, mirror/callback, benchmark note.
  Shoot/Edit learnings from `LearningCore` (feedback / edit-style /
  preference memories) are applied and shown.
- **Options comparison** — Safe / Signature Jay / Global swing, pros/cons,
  heuristic score + confidence, one clear recommendation.
- **Script writer** — hook 0–3s, Save the Cat beats scaled to the target,
  dialogue timed at **~2.5 words/sec** with an over/under verdict,
  mirrors/callbacks, director + editor notes per beat, strong ending.
- **Captions** — 5 variants, each with **exactly one `#JayeshBablani` + one
  keyword hashtag** (enforced even on Brain output), no date/plot reveal.
- **Rap helper** — AABB/ABAB/AAAA scaffold, rhyme bank, flow notes, slots
  for Jay's own punchlines.
- **Thumbnail text** — 2–5 word cover lines with expression/layout/colour.
- **Flirt lines** — tasteful Hinglish templates + consent exit line.
- **Save** — Markdown to `~/Documents/Jarvis Scripts/` (unique names, never
  overwrites).
- **Send to simulator** — coordinator hook; falls back to copying a
  simulator payload to the clipboard when not wired.
- **Feedback** — 1–5 star rating + note into `LearningCore.recordFeedback`,
  so the next draft is shaped by what Jay liked.
- **Global trends** — `trendingProvider` hook (Brain live layer); trends
  carry region/category/source and can be dropped into generation. Manual
  trend input always works.
- **Reference profiles + Jay-vs-benchmark view** — BB Ki Vines, Ashish
  Chanchlani, Harsh Beniwal (India); MrBeast, Ryan Trahan, CalebCity,
  Key & Peele, Zach King (USA); Khaby Lame (Italy); Taskmaster (UK).
  Each tagged category + country, with hook/pacing/packaging notes,
  **mechanics to borrow** (never lines/characters), a caution, and a 0–10
  benchmark bar across hook/retention/character/shareability/packaging/
  production. Jay's own scores are editable and persisted — a mirror, not
  a verdict.

### Integration API (coordinator)
```swift
CreativeStudioEngine.shared.brain = { prompt in /* local LLM */ }
CreativeStudioEngine.shared.trendingProvider = { /* live trends */ }
CreativeStudioEngine.shared.onSendToSimulator = { script in /* … */ }
CreativeStudioEngine.shared.onEscalateToClaude = { prompt in /* type-only handoff */ }
// HUD: CreativeStudioView(engine: .shared, theme: theme)
// Router: CreativeStudioEngine.shared.handleVoiceCommand(text) -> String?
```
Voice: "idea do …", "script banao …", "caption banao", "thumbnail text",
"rap lines", "flirt lines", "konsa best hai", "full mode / clean mode /
mild mode", "script save karo", "simulator ko bhejo".

Brain adapter against the landed `Brain.swift` (coordinator):
```swift
CreativeStudioEngine.shared.brain = { prompt in
    try await LocalLLMManager.shared.chat(turns: [
        BrainChatTurn(role: "system", content: prompt.system),
        BrainChatTurn(role: "user", content: prompt.user)
    ], maxTokens: 1600)
}
```
`trendingProvider` can map `LiveKnowledgeService.shared.fetchNews(...)`
items to `CreativeTrend` (title/category/region/source from the feed);
Workflow's `weatherProvider` / `newsProvider` / `trendsProvider` map
`weather(place:)` / `newsBriefing()` / `trendingTopics()` the same way.
Until wired, both modules run on labelled templates / "not wired" states.

## Workflow

### Permissions (coordinator must add Info.plist keys)
EventKit on macOS 14+ requires usage descriptions or access is denied /
the request fails:

```xml
<key>NSCalendarsFullAccessUsageDescription</key>
<string>Jarvis reads your calendar to build your morning briefing and protect your posting window.</string>
<key>NSRemindersFullAccessUsageDescription</key>
<string>Jarvis manages your tasks and shoot/posting reminders on this Mac.</string>
```

Add legacy `NSCalendarsUsageDescription` / `NSRemindersUsageDescription`
too if supporting older macOS. Notification permission is requested in-app.

### Tools
- **Tasks/reminders (EventKit)** — permission flow, list open reminders,
  add (title + due + alarm), complete. Voice-created tasks wait in the
  approval sheet.
- **Calendar read** — next 7 days for the briefing; event creation exists
  for approved flows (posting reminder uses Reminders).
- **Shoot-day checklist** — location (Ulhasnagar/Mumbai travel buffer),
  cast, format, outdoor extras; continuity, gear, shoot order (hook first,
  mirror ending), wrap/backup.
- **Posting schedule** — 6:00 / 7:30 / 8:45pm IST options inside Jay's
  proven 6–9pm window, pros/cons, recommendation + confidence; reminder
  creation only after approval. Simulator overrides when they disagree.
- **Daily briefing composer** — call-sheet format: calendar, tasks, creator
  window, checklist progress, plus injected weather/news/global-trends
  lines with source labels ("not wired" stated plainly otherwise).
- **File organisation** — scans Downloads + Desktop (top level, capped),
  proposes category moves to `~/Documents/Jarvis Organised/…`, executes
  only the selected batch **after approval**, unique names (never
  overwrite), never deletes, **undo** for the last batch.
- **Automations after approval** — app-set presets (Shoot Day, Edit Bay /
  Final Cut, Posting Window, Admin) + custom sets via `NSWorkspace`;
  Shortcuts listed and run by exact name via `/usr/bin/shortcuts`
  (fixed binary, no shell, name must be in the system list).
- **Email/message drafting** — brand collab, follow-up, reschedule,
  thank-you, custom. **Draft only: there is no send path in the code.**
  Jay copies and sends himself.
- **Morning briefing scheduler** — persisted time + enable toggle, daily
  `UNCalendarNotificationTrigger`, notification permission flow.
  Honest limit: the notification is the wake-up tap; the fresh briefing
  composes when Jay opens Jarvis (macOS gives a background app no
  guarantee of live composition at fire time). If the Mac is asleep, the
  notification arrives on wake.

### Integration API (coordinator)
```swift
WorkflowEngine.shared.weatherProvider = { /* [WorkflowBriefingLine] */ }
WorkflowEngine.shared.newsProvider = { /* … */ }
WorkflowEngine.shared.trendsProvider = { /* … */ }
WorkflowEngine.shared.restoreMorningBriefingSchedule() // on launch
// HUD: WorkflowView(engine: .shared, theme: theme)
// Router: WorkflowEngine.shared.handleVoiceCommand(text) -> String?
```
Voice: "briefing do / aaj ka plan", "tasks batao", "task add karo …"
(approval sheet), "shoot checklist", "kab post karun", "downloads
organise karo" (proposals only), "morning briefing chalu/band karo",
"draft banao …".

## Safety summary
- Approvals everywhere consequential: file moves, automations, Shortcut
  runs, voice-created tasks/reminders, posting reminders.
- No deletion, no overwrite, no auto-send, no arbitrary shell anywhere in
  these two files. Moves are undoable; drafts are copy-only.
- Audit entries via the existing `AuditLog` for saves, moves, approvals,
  app sets and Shortcut runs.
- Nothing leaves the Mac from these modules; live data enters only through
  coordinator-injected providers with provenance labels.

## Limits (plainly)
- Template scripts are strong skeletons with real structure/timing, not
  finished Jay dialogue — the quality gate + Muse route exist for exactly
  this gap, and the Brain path closes it further when wired.
- Confidence/score numbers are heuristics over input strength, labelled as
  such. The simulator remains the performance-testing authority.
- Benchmark bars are editorial judgements about format mechanics, not
  measured data about those creators.
- EventKit needs the Info.plist keys above and Jay's permission; denied
  access degrades to honest "access chahiye" states, never fake data.
- Shortcuts run whatever Jay built into them; Jarvis can only gate the
  run behind approval and exact-name matching.
