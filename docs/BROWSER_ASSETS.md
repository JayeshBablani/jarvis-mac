# Browser Access & Asset Scout

© 2026 Jayesh Bablani. All rights reserved.

Jarvis can use Jay's own apps — Chrome first — during edits. Say
*"Chrome kholo"*, *"YouTube pe whoosh SFX dhundho"*, or
*"is edit ke liye music dhundho"*.

## App access

Settings → App access: per-app toggles (Chrome, Final Cut Pro, DaVinci
Resolve, CapCut, Photos, Finder, Preview), default **ask**. This gate sits
on top of macOS Automation/Accessibility permission, which Jay approves
once in the macOS prompt. Every app/browser action is written to the audit
log (`~/Library/Application Support/JarvisMac/audit.log`).

Chrome control uses AppleScript (new tab, search, current tab title/URL)
with an NSWorkspace fallback. Voice text is only ever an escaped search
query or URL — never script code.

## Autonomous licensed downloads (ON by default)

Per Jay's instruction, Jarvis downloads by itself without asking each time:

- Standing permission toggle in Settings / Asset Scout, with pause and a
  storage cap (default 2 GB). Turn it off for manual approval mode.
- From the edit's style profile/plan Jarvis derives what is needed
  (whoosh/pop/riser, background-music mood and BPM), searches, picks the
  best **licensed** match, downloads it to `~/Movies/Jarvis Assets`,
  places it in the edit, then notifies Jay what it fetched and from where,
  with one-tap remove/undo.
- Autonomous direct fetch uses the Openverse CC-audio API (no key):
  CC0 / public-domain / CC-BY / CC-BY-SA only. Anything unclear, NC or ND
  is skipped silently to the next licensed candidate — Jay is not asked.
- YouTube Audio Library, Pixabay, Mixkit and Freesound have no free
  no-key download API, so for those Jarvis opens the licensed search page
  in Chrome and watches the Downloads folder to ingest what Jay saves.
  YouTube Audio Library needs Jay signed in; he picks, Jarvis files it.
- Every asset is logged in the asset ledger
  (`asset-ledger.json`): source URL, licence, attribution text, date, and
  which projects used it. Favourite styles are learned via the learning
  core.

## The sound-rights boundary

Jarvis does not download, rip or use copyrighted or unclear-rights music
or SFX from YouTube or anywhere else — no yt-dlp, no exceptions in code.
What it does instead:

1. **Preview:** search and open any trending/meme sound in Chrome so Jay
   can hear it.
2. **Jay's own files:** anything Jay himself puts in his SFX folder is
   usable in edits, logged in the ledger as user-supplied.
3. **Platform libraries:** Instagram/TikTok in-app audio libraries carry
   trending sounds licensed for use on those platforms — Jarvis points
   Jay there for exact trending audio.
4. **Sound-alikes:** licensed alternatives in the same style are
   auto-fetched and placed automatically.

## Cleanup after final approval

Every auto-downloaded asset and temp render is tagged to its project with
reference counting (used in the final render/FCPXML/timeline =
referenced). When Jay approves the final — voice *"final hai, approve
karta hu"* or the UI button — Jarvis removes that project's unreferenced
downloaded SFX/music/temp renders/cache and reports the space freed.
Ledger entries and referenced assets stay. Jay's originals, user-supplied
files and final exports are never touched.

Deletion goes to Trash by default; Settings can switch Jarvis-managed
temp files (only those) to permanent delete. A periodic sweep proposes
cleanup of orphaned downloads older than a configurable age (default 30
days); *"Jarvis, space saaf karo"* runs the sweep on demand. All
deletions are audit-logged.

## Limits

- Chrome AppleScript needs the one-time macOS Automation approval;
  until then tab reading returns nothing and Jarvis falls back to simply
  opening pages.
- Openverse anonymous rate limits can occasionally force the
  open-page + Downloads-watcher fallback; Jarvis says so plainly.
- Mixkit/Freesound search URLs are best-effort.
- Compile/runtime unverified until the first build on Jay's Mac.
