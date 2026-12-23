# "Ye wala" context commands (v0.5.0)

Jarvis understands what is currently open/on screen. No going into the app to pick files.

## Say it like this
- Video open/playing anywhere, or YouTube tab open: **"Jarvis, ye wali video seekho"** → YouTube link learned from captions + doubt questions asked back; local file → edit style profile learned.
- Photo open (Photos/Preview/Finder): **"is photo ka style copy karo"** → style copied. Open second photo: **"ab is photo pe wahi style lagao"** → edited export in ~/Pictures/Jarvis Exports, original untouched.
- Clip open/selected: **"is clip ko edit karo"** → edited with last/default style profile.
- **"ye kya hai / screen par kya dikh raha hai"** → describes front app/window + OCR text.
- Creative, conversationally: **"script banate hain"** → Jarvis asks premise → ingredients → intensity one at a time, smart defaults ("tum decide karo" always works), then generates; iterate by voice: "aur funny karo", "gaali badhao", "hook change karo", "caption banao", "save karo".
- YouTube: paste/say link or "ye video seekho" on the tab → auto-learns, then asks Jay 2–3 doubt questions; answers saved into notes. Quiz back anytime: "quiz poochho".

## How context resolves
Frontmost app + window title/document (Accessibility), Chrome/Safari current tab, Finder selection, clipboard link/file, Photos/Preview/QuickTime best-effort, screenshot + Vision OCR/colour when needed. Last non-Jarvis app is remembered so it works while HUD is front. If ambiguous, Jarvis asks a clarifying question naming the options — never guesses.

## Honest limits
- Screen-only video: sampled frames + OCR + colour; **no system-audio capture**, so spoken content of a playing non-YouTube video is not heard. YouTube captions are the full-learning path.
- Needs Accessibility (window titles), Automation (Chrome/Safari/Finder), Screen Recording (screenshot/OCR) — Jarvis names the missing grant in its reply.
- Photo style from screenshot includes UI colours and is labelled as such; file-based copy is exact.
