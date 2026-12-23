# Video Edit Engine — Edit Studio

Jay shows Jarvis a competitor/reference video. Jarvis studies the **edit** —
cut rhythm, loudness, likely SFX points, caption style, colour — stores those
measurements as a style profile, then applies the parameters to Jay's own
clip: trim silence, suggest SFX markers, build caption cues, approximate the
grade, render a draft, and export timelines for Final Cut Pro and DaVinci
Resolve.

**Cost: ₹0. Everything local.** AVFoundation + Vision + CoreImage on-device,
plus an optional local `ffmpeg` binary. No paid APIs, no network calls, no
fake "AI" claims — this is deterministic signal analysis plus learned
parameters that Jay tunes by rating drafts.

Code: `Sources/JarvisMac/EditEngine.swift` (`EditEngine` + `EditStudioView`).
Profiles persist as JSON in
`~/Library/Application Support/JarvisMac/edit-profiles/profiles.json`.
Drafts, LUTs and timeline exports land in
`~/Library/Application Support/JarvisMac/renders/`.
Jay's own SFX files live in `~/Library/Application Support/JarvisMac/sfx/`
(or any folder picked in the UI).

## Copyright rule (built in, not a setting)

Only **numbers** are learned from a reference: shot lengths, cuts per minute,
loudness, transient times, caption position/size/colour/words-per-caption,
colour statistics. Competitor audio, music, SFX, frames and captions text are
**never** extracted, copied or reused. SFX suggestions always point at files
in Jay's own SFX folder, matched by filename keywords
(whoosh/swoosh, pop/click, ding/bell, hit/boom). If Jay's folder has no match,
the marker says so instead of inventing a file.

## Pipeline

### 1. Analyse reference — `analyzeReference(url:name:)`

- **Metadata** (AVFoundation): duration, natural size + preferred transform
  (aspect ratio), nominal frame rate.
- **Frame sampling**: `AVAssetImageGenerator` at ~4 fps for reels (coarser
  for long references, capped at 600 frames), downscaled to 32×32 for
  analysis. Each frame gets a 3×16-bin colour histogram, mean RGB and
  luminance spread. A `CIAreaAverage` helper is included as a mean-colour
  cross-check.
- **Cut detection**: histogram + mean-colour difference between consecutive
  frames, adaptive threshold (median + MAD based, clamped), local-peak and
  minimum-shot-length (0.4 s) guards. Produces shot lengths, average/median
  shot, cuts per minute. Flashes and very fast zooms can read as cuts — the
  profile notes say so.
- **Colour stats**: saturation-weighted circular mean hue, mean saturation,
  brightness, contrast (luminance spread) and warmth (red−blue), normalised.
- **Captions** (Vision `VNRecognizeTextRequest`, on-device, fast mode) on
  ~1 frame/sec: presence (text in ≥20% of checked frames), position
  (bottom/middle/top from bounding box), size class (box height), words per
  caption (median), text colour and background-box guess sampled from the
  thumbnail pixels inside the OCR box. OCR is set to English; Hinglish in
  Latin script reads as English words, Devanagari captions may be missed.
- **With ffmpeg**: integrated loudness + true peak (`loudnorm` analysis JSON,
  `volumedetect` fallback), likely SFX/punch points from sharp rises in
  momentary loudness (`ebur128`), and a scene-cut cross-check
  (`select='gt(scene,0.4)',showinfo`). On large disagreement with frame
  sampling, the ffmpeg cut list wins and the profile notes record why.
- **Without ffmpeg**: analysis still completes; loudness fields are `nil`,
  transient times are estimated from cut points, and the profile notes +
  status line explain that the Setup Centre ffmpeg download unlocks the rest.

### 2. Make plan — `makePlan(profile:clipURL:transcript:)`

- **Trim**: ffmpeg `silencedetect` (noise −35 dB, min 0.35 s) on Jay's clip;
  kept segments are the complement of silence, padded by the profile's
  learned `trimTightness` (0.30 s pad when loose → 0.04 s when tight), short
  gaps (<0.25 s) bridged so dialogue breathes. Without ffmpeg, only static
  head/tail is trimmed by frame motion, and the plan summary says internal
  pauses were not touched.
- **SFX markers**: at every segment join (cuts Jay creates; whoosh/pop/ding
  rotation) plus loudness transients inside Jay's own clip (`hit`). Files
  suggested from Jay's SFX folder by keyword; missing matches are flagged.
- **Zoom markers**: punch-in suggestions wherever a kept segment runs much
  longer than the reference's average shot, spaced at that rhythm.
- **Caption cues**: transcript split into `wordsPerCaption` chunks, durations
  weighted by character count, spread across kept time and mapped back to
  source-clip time. **Approximation** — see limits below.
- **Loudness target**: the reference's integrated loudness clamped to
  −16…−12 LUFS, defaulting to −14 LUFS when unmeasured.
- `summary` states segment count, kept/total duration, marker/caption counts,
  target, and every caveat that applied. Nothing is silently faked.

### 3. Render draft — `renderDraft(plan:clipURL:sfxFolder:)` (ffmpeg)

One ffmpeg invocation, argument array only (no shell):

- `trim`/`atrim` per segment → `concat`.
- Grade: a generated 17³ `.cube` LUT (saturation, contrast S-curve, lift,
  warmth from the profile's colour stats × learned `gradeStrength`) applied
  via `lut3d`, plus a mild `eq` push; if the LUT cannot be written,
  `eq` + `colorbalance` do the whole approximation. The `.cube` file is kept
  next to the draft so Jay can reuse it in Final Cut / Resolve / CapCut
  desktop.
- Audio: Jay's SFX files (up to 12 markers) trimmed, delayed to marker times
  on the output timeline, mixed at −6 dB-ish (`volume=0.5`, `amix`), then
  single-pass `loudnorm` to the plan target (TP −1.5).
- Captions burned in with `drawtext` when cues exist, styled from the learned
  caption style (size class, colour, background box, position). If drawtext
  is unavailable (ffmpeg built without libfreetype) or a cue fails escaping,
  the render **retries without burned captions** and the status line says so —
  captions still exist in the FCPXML export.
- Output: H.264 CRF 20 + AAC 192 k, faststart MP4 in `renders/`.
- Without ffmpeg: returns `nil` with an honest status line pointing at the
  Setup Centre download; FCPXML/EDL export still works.

### 4. Timeline export

- **`writeFCPXML(plan:clipURL:)`** — FCPXML 1.10: primary storyline of kept
  segments referencing Jay's original clip (no media copied), SFX/zoom
  markers on the clips, caption cues as Basic Title connected clips **plus**
  markers carrying the caption text. Titles use the learned size class and
  colour; they may need dragging to the lower third in Final Cut (position
  parameters are deliberately not guessed). Import: Final Cut Pro →
  File → Import → XML. `openInFinalCut(url:)` sends the file to
  `/Applications/Final Cut Pro.app` when present and falls back honestly.
- **`writeResolveEDL(plan:clipURL:)`** — CMX3600 EDL for DaVinci Resolve
  (free): one event per segment with source/record timecode at the clip's
  frame rate; SFX/zoom/caption/loudness notes as EDL comments. Import:
  Resolve → File → Import Timeline → EDL, then relink media. EDL carries
  cuts only — grade, captions and SFX are notes, and the file itself says so.

### 5. Learning loop — `recordRating(profileName:liked:note:)`

Each rating nudges the profile's `trimTightness` and `gradeStrength` a small
step (liked: +0.02 each; disliked: −0.05 each), keyword-aware overrides
("too tight"/"jaldi" → loosen trim; "slow"/"lamba" → tighten;
"grade too much"/"zyada rang" → weaker grade; "flat"/"grade kam" → stronger),
clamped to sane bounds (trim 0.05…0.95, grade 0.05…1.0), appended to the
profile notes with a timestamp, and persisted. Small steps on purpose: taste
is learned over several drafts, not swung by one rating. Re-analysing a
reference under the same profile name replaces its measurements (and resets
the learned values — rate a few drafts again after a re-analyse).

## Implemented now vs needs a download

| Capability | Now (no download) | With Setup Centre ffmpeg | With Whisper model |
|---|---|---|---|
| Cut rhythm, shot lengths | ✅ AVFoundation sampling | ✅ + scene cross-check | — |
| Colour stats + grade LUT file | ✅ | ✅ applied in render | — |
| Caption style detection (OCR) | ✅ Vision on-device | ✅ | — |
| Loudness / true peak | ❌ reported as unknown | ✅ loudnorm/ebur128 | — |
| SFX transient points | estimated from cuts | ✅ momentary-loudness rises | — |
| Silence trim of Jay's clip | head/tail motion only | ✅ silencedetect | — |
| Draft render (concat/grade/loudnorm/SFX mix/caption burn-in) | ❌ honest status | ✅ (burn-in needs drawtext/libfreetype in the ffmpeg build) | — |
| FCPXML / Resolve EDL export | ✅ | ✅ | — |
| Caption cues from pasted transcript | ✅ approximate timing | ✅ approximate timing | — |
| Automatic transcript + word-level caption timing | ❌ | ❌ | ✅ planned: local Whisper (e.g. whisper.cpp) transcribes Jay's clip, cues timed per word |

ffmpeg discovery order: `Application Support/JarvisMac/tools/ffmpeg`
(Setup Centre), `/opt/homebrew/bin/ffmpeg`, `/usr/local/bin/ffmpeg`, then
`PATH`. All tool runs use argument arrays with timeouts — file names can
never inject shell commands.

## Editor handoff honesty

- **Final Cut Pro**: real handoff via FCPXML import (segments, markers,
  basic caption titles). Jay confirms the import dialog; nothing is changed
  in his library silently.
- **DaVinci Resolve (free)**: real handoff via EDL import + media relink.
  Cuts only; everything else is timeline notes. (Resolve's free version does
  not offer the scripting API the Studio version has, so no deeper
  automation is promised.)
- **CapCut / VN Editor / Instagram Edits**: **no public automation API**
  exists for these apps — Jarvis cannot create or edit projects inside them.
  The honest route is the rendered draft MP4 (import and polish there) or
  applying the learned parameters manually. Anyone claiming deeper CapCut/VN
  automation is guessing at undocumented project formats that break on
  update; this engine does not do that.

## Voice commands (integration will wire these)

The engine exposes plain async functions so `CommandRouter` can map Hinglish
intents onto them without the engine knowing about speech:

- "Jarvis, is reference jaisa edit seekho" → pick/analyse reference
  (`analyzeReference`) and read back the profile summary.
- "Meri clip ko usi style me kaato" → `makePlan` + `renderDraft`, then
  announce the draft path.
- "Final Cut me kholo" → `writeFCPXML` + `openInFinalCut`.
- "Resolve ke liye export karo" → `writeResolveEDL`.
- "Draft pasand aaya" / "bahut tight hai" / "grade zyada hai" →
  `recordRating` with the spoken note, so the next plan adjusts.

Until that wiring lands, everything above is available in `EditStudioView`
(pick reference → analyse → pick clip → plan → render/export → rate).

## Known limits

- Cut detection is sampled (~4 fps), so cut times are accurate to roughly
  ±0.25 s; the FCPXML/EDL segments inherit that. Final Cut's own scene
  detection can refine if Jay needs frame accuracy.
- Caption style is sampled, not exact: OCR misses stylised/Devanagari text,
  and colour/box estimates come from 32×32 thumbnails.
- Grade is an approximation from global colour stats, not a shot-matched
  colour grade. It gets Jay close; skin tones still deserve his eye.
- Loudnorm render is single-pass (fast draft), not the two-pass measured
  mode; final export from Final Cut/Resolve should re-check loudness.
- This file was written and statically checked on a Linux VM; it has **not**
  been compiled. First `./build.sh` on Jay's MacBook Air M5 is the real test
  (macOS 14 APIs only: `AVAssetImageGenerator.image(at:)`,
  `loadTracks(withMediaType:)`, Vision text recognition, SwiftUI
  `scrollContentBackground`).
