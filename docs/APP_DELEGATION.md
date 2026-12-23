# App Delegation — Jarvis brain, Mac apps hands (v0.5.1)

Jay's rule: **"all the features that can be done via macbook apps should
be done here only not on the jarvis like editing, exporting videos and
all etc."**

Jarvis listens, learns, analyses, plans and prepares. Execution —
editing, exporting, browsing, writing, calendar, music, files — happens
in Jay's own Mac apps. Jarvis opens the right app at the right place,
guides, watches for the finished export, and cleans up on approval.

## Category → app (default order, Jay-changeable in Settings)

| Category | Default order |
|---|---|
| Video editing & export | Final Cut Pro → DaVinci Resolve → CapCut → iMovie |
| Photo editing & export | Photos → Preview → Pixelmator Pro → Affinity Photo → Photoshop → Lightroom |
| Browsing & search | Google Chrome → Safari → Arc |
| Documents & scripts | Pages → Microsoft Word → TextEdit → Notes |
| Calendar | Calendar → Fantastical |
| Reminders | Reminders |
| Music | Spotify → Music |
| Files | Finder |
| Messages / Mail | Messages / Mail — **draft only, Jay sends** |

Settings → **App delegation** lets Jay pin a preferred app per category
(Auto = first installed in the order above). Only apps actually
installed on the Mac are used; detection is by bundle ID with an
/Applications name fallback (CapCut's bundle ID varies by build).
Per-app access gates (Ask/Allow/Never) still apply to managed apps
(Chrome, Final Cut, DaVinci, CapCut, Photos, Finder, Preview).

## Video flow

1. Jarvis learns the reference style (cuts, pacing, loudness, SFX
   points, captions, colour) and builds the edit plan.
2. **Prepare & open in editor** (or voice: "Final Cut me edit karo",
   "DaVinci me export karo", "ye clip edit karo"):
   - Final Cut Pro gets an **FCPXML timeline** (segments, markers,
     caption titles) opened for import confirmation.
   - DaVinci Resolve gets an **EDL + the clip** (import timeline, relink).
   - CapCut/iMovie get the **clip + a written plan sheet** (no public
     timeline API exists — stated plainly, not faked).
3. Editing and **export happen in the editor app**. Jarvis watches the
   export folder (Settings, default `~/Movies`) and reports live in the
   HUD when the finished file lands.
4. "Final hai, approve karta hu" → unreferenced downloaded assets/temp
   are cleaned; ledger, originals and final exports are kept.

## Photo flow

Jarvis copies/learns the style or preset and writes a **grade sheet**
(exact adjustment values). **Prepare & open in Photos/editor** (or
"Photos me kholo", "wahi style lagao") opens the photo there; final
edit/export happens in that app. Export folder is watched the same way.

## Fallbacks (explicit opt-in, default OFF)

Settings → App delegation:
- *Fallback: render video inside Jarvis (ffmpeg)* — only for when no
  editor app is available.
- *Fallback: export photos inside Jarvis* — same idea for photos.

With fallbacks OFF (default), `renderDraft` and photo export refuse
with a spoken explanation and route to the editor app instead. ffmpeg
remains only an *analysis* tool (loudness/silence/cut measurement);
its Setup Centre entry is optional and says so. An already-downloaded
ffmpeg is kept and detected (including `tools/ffmpeg/ffmpeg`).

## Voice examples

- "Jarvis, Final Cut me edit karo" / "DaVinci me export karo"
- "Jarvis, ye clip edit karo" → plan → timeline opens in editor
- "Jarvis, Photos me kholo" / "wahi style is photo pe lagao"
- "Jarvis, calendar kholo" / "Spotify kholo" / "Finder kholo"
- "Jarvis, export dekhte raho" → export watcher on

## Upgrade preservation

Same bundle ID `com.jayeshbablani.jarvis`, same Jayesh Bablani signing,
all data/models/downloads/settings in Application Support / UserDefaults
outside the .app. New settings keys are additive with
`decodeIfPresent` defaults; no existing key, file path or raw value was
renamed. Setup Centre still detects existing modules as Installed.
**Nothing re-downloads on upgrade.**

## Honest limits

- CapCut/VN have no public timeline automation API: clip + plan sheet
  is the truthful handoff.
- Export triggering inside Final Cut/DaVinci is guided, not silently
  automated — Jarvis opens the timeline and watches the export folder;
  Jay confirms import/export dialogs in the app.
- Photos may show an import sheet for loose files (macOS behaviour).
- Mail/Messages are draft-only: text goes to the clipboard, Jay pastes,
  reviews and sends. Jarvis never sends.
