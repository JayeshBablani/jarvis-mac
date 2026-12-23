# Jarvis Learning Core — what it learns, what it never touches

Jay's Jarvis gets better the way a good assistant does: by remembering
what you taught it and noticing your routines. This document is the
honest version of how that works.

> **Honest framing:** this is **local memory + pattern counting**, not
> retraining a foundation model. No cloud, no paid API, no Muse tokens,
> nothing leaves the Mac. Confidence percentages are simple counts
> (more repetitions = higher), not AI certainty.

Code: `Sources/JarvisMac/LearningCore.swift`
(`LearningStore`, `MemoryItem`, `AutomationProposal`,
`LearningDashboardView`).

---

## What it learns

| Kind | How Jay teaches it | Example |
|---|---|---|
| **Alias** | Say it once, in Hinglish or English | “Mera editor matlab Final Cut Pro” → “mera editor kholo” opens Final Cut Pro |
| **Feedback** | Corrections and likes/dislikes | “Ye pasand nahi aaya” on a topic; “X nahi, Y” corrections |
| **Edit style note** | Feedback per edit profile | Profile `reel-edit`: “tight cuts, subtitles off, hook text on” — liked |
| **Preference** | Stored preferences via the same memory system | Favourite volume, usual screenshot folder (as integration adds them) |
| **Routine** | Mined from Jarvis's own command log (see below) | “Final Cut kholo” around 6–8 PM, again and again |

Alias teaching sentences understood today:

- `mera editor matlab Final Cut Pro`
- `mera editor ka matlab hai Final Cut`
- `my editor means Final Cut Pro`
- `yaad rakho, Final Cut ko mera editor kaha karo`

Aliases are applied with `resolveAlias(in:)` before routing, longest
phrase first, case-insensitive: “mera editor kholo” becomes
“Final Cut Pro kholo”.

Every memory carries a **count**, **first/last seen** dates and a
**confidence** (0–100%). Repeating the same thing strengthens the same
memory instead of piling up duplicates. The dashboard shows all of it
with confidence bars — nothing is hidden.

## Pattern mining (routines → proposals)

Jarvis looks at **its own command log only** and mines two real
patterns:

1. **Intent + time bucket** — the same intent in the same 2-hour
   bucket (e.g. `open-app` between 6–8 PM).
2. **Intent sequence** — the same pair of intents back-to-back within
   30 minutes (e.g. `open-simulator` right after `open-app`).

Rules:

- A pattern needs **at least 3 occurrences** before it is even
  suggested. Failed/cancelled/unknown commands don't count.
- Confidence starts at 55% for 3 occurrences and rises slowly with
  repetition, capped at 95% — Jarvis never claims certainty.
- Proposals are written in Hinglish, e.g. *“Sir, aapne 5 baar 6 PM–8 PM
  ke aas-paas ‘open app’ use kiya hai. Chaahein to main us time par
  pehle poochh kar ye ready kar dun?”*
- The same pattern never produces duplicate proposals; repeats just
  refresh the existing proposal's count and confidence.
- **Dismissed proposals never come back.** Their signature is
  remembered precisely so Jarvis doesn't nag.

## The automation approval rule

**Nothing auto-runs. Ever.**

- Mining only creates a *proposal* in the dashboard.
- Jay taps **Approve** or **Dismiss**. Approval records his consent to
  the idea; the learning core itself contains no code that executes
  actions.
- Even an approved automation must still go through the normal command
  router safety rules when it eventually runs (allowlist intents,
  confirmation + Touch ID for dangerous actions, Trash-only deletion).
  Learning never bypasses those.

## What it never captures

- **No keylogging.** Keys typed into other apps are never recorded.
- **No passwords**, PINs or credentials of any kind.
- **No content**: no screen reading, no document text, no window
  titles, no clipboard, no browsing history.
- **No passive watching by default.** Front-app observation is OFF
  until Jay turns it on, and even then only the app's *name* is noted
  (never what's inside it), with repeats inside 5 minutes ignored.

## Toggles (in the Learning dashboard)

| Toggle | Default | What it controls |
|---|---|---|
| **Jarvis command logging** | **ON** | Records only commands Jay gives Jarvis: command text, routed intent, outcome, time. This feeds pattern mining. Turn it off and recording stops immediately. |
| **Passive front-app observation** | **OFF** | When on, notes the frontmost app's name only. Off = `noteFrontApp` records nothing at all. |

Both toggles persist across launches. Turning observation on is always
Jay's explicit choice; "Delete all learning" switches it back off.

## Storage

All structured JSON, atomic writes, in:

```
~/Library/Application Support/JarvisMac/learning/
  memory.json        memories + aliases + toggle states
  command-log.json   Jarvis's own commands
  proposals.json     automation proposals + dismissed signatures
  jarvis-learning-export-YYYYMMDD-HHMMSS.json   (on export)
```

- The command log is **capped at 1,000 entries** and entries older
  than **90 days** are pruned, so it can never grow into an archive.
- If a JSON file is ever corrupted, Jarvis starts empty, says so in
  the dashboard status line, and **leaves the file untouched** for
  inspection instead of deleting it.
- The files are plain JSON — Jay can open and read exactly what Jarvis
  remembers, any time.

## Export and delete

- **Export memory (JSON)** writes a dated export file (memories,
  aliases, proposals, command log, toggle states) into the learning
  folder and reveals it in Finder.
- **Forget** (trash icon on any memory) deletes that one memory.
  Forgetting an alias also removes it from alias resolution.
- **Delete all learning** (with confirmation) wipes memories, aliases,
  proposals and the command log, writes back empty JSON so nothing
  resurrects on next launch, and turns observation off.
- Deletion elsewhere in Jarvis remains **Trash-only**; the learning
  core deletes only its own JSON records, which is the point of
  forgetting.

## Honest limits

- This is counting and remembering, not understanding. Jarvis will not
  infer taste it wasn't told about, and a pattern is just repetition —
  three coincidences at 7 PM look the same as a real routine until Jay
  dismisses the proposal.
- Aliases match whole phrases, case-insensitively. They don't handle
  misspellings or speech-recognition near-misses (“mera editer”).
- Confidence is a repetition score, not a probability. 95% means
  “seen a lot”, not “almost certainly right”.
- Approved proposals still need integration-layer execution; approval
  alone changes nothing on the Mac.
- Front-app observation, when enabled, knows app names and times only.
  It cannot tell whether Jay was editing, watching or idle.
- The learning core has not been compiled yet (written and statically
  checked on a Linux VM, like the rest of the project). First build on
  Jay's MacBook Air M5 is the real compile test.

## Integration notes

- `LearningStore.shared` is the singleton; `LearningDashboardView(store:)`
  renders the HUD panel.
- Router flow: `parseAliasCommand(transcript)` first (teaching
  sentences), else `resolveAlias(in:)` → route → `recordCommand(_:intent:outcome:)`.
- `minePatterns()` runs automatically after each recorded command and
  can also be called from the dashboard's “Patterns dhoondho” button;
  it returns only newly created proposals.
- `noteFrontApp(_:)` is safe to call from a front-app watcher at any
  rate: it no-ops while observation is off and debounces repeats.
