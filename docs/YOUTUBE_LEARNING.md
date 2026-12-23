# YouTube Learning — "ye video seekho"

Jay pastes a YouTube link, Jarvis studies the video's spoken logic and
keeps structured notes he can search by voice: *"us video me kya tha"*.
Built for learning from best-in-world references at an international
level — every reference is tagged by **category + country/region +
creator**, lessons carry **quality/confidence labels**, and Jay can
**benchmark his own style** against a reference (gaps + next actions).

Code: `Sources/JarvisMac/YouTubeLearning.swift`
(`YouTubeLearningStore`, `YouTubeCaptionFetcher`, `YouTubeNoteBuilder`,
`YouTubeLearningView`).

> **Copyright rule, built in:** Jarvis fetches the caption track
> YouTube itself serves to its player, for Jay's personal learning
> notes only. The video/audio is **never downloaded, ripped or
> redistributed**. The full transcript exists only transiently in
> memory while notes are built; what is stored is summaries, lessons,
> keywords, chapters and **short timestamped excerpts** (capped at 280
> characters) so Jay can jump back to the exact moment. No paid API,
> no API key, ₹0.

---

## How Jay uses it

1. Paste a link (watch, Shorts, `youtu.be`, live, embed, music/mobile
   URLs all parse; a link inside a spoken sentence is found too).
2. Pick a **category** (Editing, Storytelling, Comedy, Hooks &
   Retention, Cinematography, Sound Design, Thumbnail & Title, Channel
   Growth, Acting/Performance, Writing, Other) — or leave *Other* and
   Jarvis guesses from title keywords. The guess is labelled a guess;
   Jay's choice wins.
3. Tag the **country/region** (USA, Japan, India…). Jarvis never
   guesses this: YouTube does not reliably expose a creator's country,
   so an untagged reference honestly says "Not set".
4. **Seekho.** Progress shows each stage; the finished note shows
   title, creator, duration, caption quality, summary, chapters,
   lessons with confidence badges, and per-section notes with
   timestamp buttons that open the video at that moment.
5. Later: search notes by topic/creator/category/country, or ask a
   question. Voice: *"ye video seekho"* (+ link), *"us video me kya
   tha"*, topic questions. Deep/best-answer questions (why, compare,
   strategy, "mere liye", benchmark…) **escalate to Muse** with a
   compact notes pack — summaries, lessons and short cited excerpts
   only, capped at 9,000 characters, never a transcript.
6. **Apply** any lesson to an edit profile (default `reel-edit`) or a
   creative profile (`creative-<name>`). Applying is always Jay's tap;
   nothing auto-applies. The lesson lands in LearningCore as an
   edit-style note, so future edit feedback loops carry it.
7. **Benchmark** a reference against Jay's current style (below).

Re-learning the same video replaces its note and carries over
applied-profile marks and the country tag.

## How it works

- **Fetch:** GET the watch page, extract the embedded
  `ytInitialPlayerResponse` JSON (brace-balanced scan that respects
  strings/escapes), read metadata (title, creator/channel, duration,
  description) and the advertised caption tracks. Playability status
  is honoured: login/age-gated and private/deleted/region-locked
  videos produce a clear error, not an empty note.
- **Caption choice (multi-language):** a **manual** (human) track
  beats an **auto-generated** one; among equals, **English then Hindi**
  are preferred (`preferredLanguages`, configurable per call). So a
  Hindi creator's manual Hindi track wins over auto-English, while
  manual English wins over manual Hindi. All offered languages are
  recorded on the note. The track is fetched as timed text — JSON3
  first, srv3/classic XML fallback — with rolling-ASR de-duplication
  and `[Music]`-style cue stripping.
- **Chapters:** mined from description timestamps using YouTube's own
  chapter rules (≥3, ascending, first near 0:00), so random timestamps
  in prose don't become fake chapters.
- **Chunking:** segments grouped into ~90-second / ~1,200-character
  chunks tagged with their chapter. Chunks live only in memory.
- **Notes:** if the coordinator injects an LLM closure
  (`store.llm`), chunks are summarised in ~6,000-character batches into
  SUMMARY / KEY POINTS / LESSONS with `[mm:ss]` citations, plus one
  consolidating summary pass. Any LLM failure falls back to
  **extractive** notes — keyword extraction (English + Roman-Hindi
  stopwords) and key-sentence selection with lesson-cue detection
  ("should", "never", "galti", "dhyaan"…). Extractive output is always
  labelled extractive; it is faithful wording with shallow selection,
  not understanding.
- **Confidence labels:** every lesson carries HIGH / MEDIUM / LOW plus
  the reason, from caption quality × method: manual captions + LLM =
  HIGH; manual + extractive or auto-generated + LLM = MEDIUM;
  auto-generated + extractive = LOW ("verify before applying"). No
  fake percentages.
- **Search:** full-text over titles, creators, tags, keywords,
  summaries, sections and lessons, ranked with phrase/title weighting;
  every hit deep-links to `watch?v=…&t=…s`.
- **Q&A:** retrieve-then-answer over note excerpts only. With an LLM it
  answers from those excerpts with `[title @ mm:ss]` citations;
  without, it returns the matched lines themselves, labelled
  extractive. Nothing in the notes = Jarvis says so and offers Muse
  escalation instead of inventing an answer.
- **LearningCore hook:** each learned video writes one LearningCore
  memory (title, creator, category, country, top lessons) so
  *"kya seekha"* surfaces it; applied lessons write edit-style notes.

## Benchmark: Jay vs the reference

`benchmark(noteID:)` compares the reference's lessons against Jay's
current style notes — LearningCore edit-style + feedback memories, or
an explicit list the coordinator passes. It reports:

- **Already aligned** — lessons Jay's notes already echo;
- **Gaps** — lessons with no echo in Jay's notes;
- **Next actions** — concrete "agli reel me try kijiye…" steps that
  close the loop through Jay's like/dislike feedback;
- **Method label** — "keyword overlap" by default, or "LLM narrative +
  keyword overlap" when an LLM is injected.

Honest framing: keyword overlap is not understanding. If Jay's style
notes are empty, the benchmark says the comparison is one-sided rather
than declaring everything a gap. `libraryBreakdown()` shows coverage
by category × country, so Jay can see which international references
he has actually studied (e.g. Hooks · USA: 3, Comedy · Japan: 1).

## Storage

```
~/Library/Application Support/JarvisMac/youtube-learning/
  notes.json    structured notes only (atomic writes, pretty JSON)
```

No transcript file, no media. A corrupt `notes.json` is left untouched
for inspection and Jarvis starts empty, same policy as LearningCore.
Notes are deletable per video in the panel.

## Honest limits

- **No captions = no learning.** Jarvis says so plainly and offers
  manual transcript paste (YouTube's "…more → Open transcript" copy
  works, timestamps included). It never fakes notes from a title.
- **Auto-generated captions have recognition errors**, especially with
  accents, Hinglish code-switching and names. Those lessons are
  labelled MEDIUM/LOW for exactly this reason.
- **Visual-only content is missed.** A silent demo, on-screen text
  never spoken, facial timing in a comedy bit — Jarvis learns the
  spoken logic, not the pictures. Edit *style* (cuts, grade, rhythm)
  is the Edit Engine's job, not this module's.
- **YouTube can change its page structure** and break the parser. The
  error says that plainly ("mera parser purana pad gaya hai") and
  routes to manual paste; it does not silently produce empty notes.
  Age-gated/login-required videos likewise need the paste fallback.
- **Extractive ≠ understood.** Without an injected LLM, summaries are
  selected sentences. They are searchable and honest, but the deep
  synthesis is Muse's job via escalation.
- **Country is Jay-tagged, category may be guessed.** Creator is the
  channel name YouTube reports. Benchmark overlap is keyword-based
  unless an LLM narrative is injected.
- **Manual paste without timestamps** gets synthetic section times,
  labelled approximate in the note. A pasted note with no link gets a
  synthetic ID, so re-pasting creates a second note instead of
  replacing the first — paste with the link to keep one note per video.
- **Not compiled yet**, like the rest of the project: written and
  statically checked on a Linux VM. First `./build.sh` on Jay's
  MacBook Air M5 is the real compile test, and the first real
  "ye video seekho" is the real caption-fetch test.

## Integration API (for the coordinator)

```swift
// Panel (new HUD mode or a tab inside Learning):
YouTubeLearningView(store: YouTubeLearningStore.shared)

// Optional LLM route (nil = labelled extractive fallback):
YouTubeLearningStore.shared.llm = { prompt in /* … */ }

// Muse escalation: wire to CommandRouter's send-to-Muse path.
YouTubeLearningStore.shared.onEscalateToClaude = { pack in /* send */ }

// Voice routing: returns the line to speak ("" = not ours).
let reply = await YouTubeLearningStore.shared
    .handleVoiceCommand(transcript, clipboardURL: clipboardLink)

// Or classify only:
YouTubeLearningStore.voiceIntent(from: transcript)
//   .learn(url:) / .recall(query:) / .question(String) / .none

// Programmatic:
try await store.learn(urlString:category:countryRegion:)
try await store.learnFromManualTranscript(urlString:transcript:…)
store.search(query)                       // [YouTubeSearchHit], deep links
await store.answer(question:noteID:)      // YouTubeAnswer + citations
store.claudeNotesPack(question:noteID:)   // escalation pack (capped)
await store.benchmark(noteID:)            // gaps + next actions
store.applyLesson(noteID:lessonID:profileName:creative:)
store.libraryBreakdown()                  // category × country coverage
```

Notes for integration: `learn` throws `YouTubeLearningError` with a
ready-to-speak Hinglish `errorDescription`; on `noCaptions` /
`pageStructureChanged` / `loginOrAgeGate`, offer the manual-paste
panel. Record the command in LearningCore with intent `youtube-learn`
/ `youtube-recall` if pattern mining should see it. Nothing here needs
new entitlements beyond outgoing network (already used by Setup
Centre); no API keys anywhere.
