# Brain — Phase 4

Copyright © 2026 Jayesh Bablani. All rights reserved.

Jay's all-rounder brain in `Sources/JarvisMac/Brain.swift`. Completely
free, local-first, no paid APIs, no API keys. Scope defaults
**international** (world/US/UK news, Hollywood + Bollywood, cricket +
football, tech/AI, business, science) with Jay's local context
(Ulhasnagar/Mumbai, IST, INR, Hinglish) added on top.

## Honest framing

"Absolute best AI in every category" is not achievable free and
offline — no 8B/14B local model beats frontier cloud models at
everything. This is the strongest free stack that fits a 24 GB
MacBook Air M5: best local model that fits comfortably + live cited
sources + multi-source cross-checking + expert modes + a quality
gate that escalates to Muse instead of guessing.

## The three layers (always badged)

| Badge | Layer | What it is |
|---|---|---|
| `LOCAL LLM` | Qwen3 on this Mac via llama.cpp `llama-server`, `127.0.0.1:18080` only | Offline, private. If model/server absent, Jarvis says so and offers Muse — never a fake reply. |
| `LIVE` | RSS + Wikipedia + Open-Meteo + DuckDuckGo HTML + Frankfurter/ECB | Fetched at ask time, citations + dates shown. Cached data is labelled stale, never dressed as live. |
| `MUSE ROUTE` | Context-pack handoff through the existing typing route | For complex/high-stakes/low-confidence questions. Jarvis never passes Muse's answer off as its own. |
| `UTILITY` | Deterministic on-device calculation | World clock, timezone/unit conversion, offline currency fallback (labelled approximate). |

Every answer is a `BrainAnswer`: text, layer, citations,
timestamp, optional stale warning, optional computed confidence
(from source count/freshness — never a number the model invents
about itself), Muse-offer flag + reason, disclaimer, expert mode.

## Local models

| Model | File | RAM @ 8K ctx | Verdict on 24 GB |
|---|---|---|---|
| Qwen3-8B Q4_K_M (default) | 5.03 GB (4.7 GiB), Apache-2.0, `Qwen/Qwen3-8B-GGUF` | ~7 GB | Fast, best battery, strong Hinglish |
| Qwen3-14B Q4_K_M (optional) | ~9.0 GB, Apache-2.0, `Qwen/Qwen3-14B-GGUF` | ~11.5 GB | Strongest comfortable fit; ~half the speed |
| Qwen3-32B Q4_K_M (listed, not recommended) | ~19.8 GB, Apache-2.0 | ~21.5 GB | Will swap on 24 GB; needs 32 GB+ |

`BrainCatalog.strongestThatFits(physicalMemoryGB:)` encodes the
recommendation (keeps ~10 GB for macOS + apps). Engine:
llama.cpp (MIT), `brew install llama.cpp`, or a manually placed
`~/Library/Application Support/JarvisMac/tools/llama/llama-server`.
Models live under `…/JarvisMac/models/<installSubpath>`, matching
the Setup Centre layout. Status states are honest:
`notDownloaded / downloading(progress) / serverMissing / ready /
starting / running / error`. A model file under 90% of catalogued
size never reads as ready. Streaming via `URLSession.bytes` + SSE,
`<think>` blocks filtered, `/no_think` in the persona prompt.

## Live sources

- **RSS** (XMLParser, RSS 2.0 + Atom, configurable, custom feeds
  persisted): The Hindu, NDTV, Indian Express (India); BBC World,
  Guardian, Al Jazeera (world); BBC US & Canada, NPR (US); BBC UK,
  Guardian UK (UK); BBC Entertainment, Variety, Hollywood Reporter
  (Hollywood); Hindu/Indian Express Entertainment (Bollywood);
  ESPNcricinfo, Hindu Cricket; BBC/Guardian Football; BBC Tech,
  The Verge, MIT Tech Review, arXiv cs.AI; BBC/Hindu Business;
  BBC Science, Nature.
- **News briefing** — "aaj ki khabrein": grouped by category, every
  item dated in IST with source; >12 h old or cache-sourced items
  get an explicit stale warning. Disk cache at
  `…/JarvisMac/brain/news-cache.json` for offline honesty.
- **Global trending** — headline-frequency across today's feeds,
  labelled as such (not social-media trending).
- **Wikipedia** — search + REST summary, multi-language
  (preferred → en → hi), language labelled.
- **Weather** — Open-Meteo, Ulhasnagar (19.2215, 73.1645) /
  Mumbai (19.0760, 72.8777), current + today high/low + rain chance.
- **Web search** — DuckDuckGo HTML, low-volume personal use,
  honest User-Agent, no circumvention; on failure, Chrome-open
  fallback (`openSearchInChrome`).
- **Currency** — Frankfurter (ECB rates, no key); offline fallback
  table always labelled approximate.
- **Utilities** — world clock (12 cities), timezone lookup,
  unit conversion (length/mass/volume/speed/area/temperature).

## Answer quality system

- **Cross-check**: important/current questions gather Wikipedia +
  web search + matching RSS headlines, count independent domains,
  compute confidence, then the local model synthesises *with
  citations* (badge stays LIVE — facts are live, model only wrote
  it up) or an extractive digest if no model. No sources → says
  so, offers Muse, never guesses.
- **Comparison format**: `compareOptions` → per-option
  pros/cons/cost-risk + one clear recommendation + falsification
  condition. Without a model it returns the honest skeleton +
  Muse offer rather than invented pros/cons.
- **Expert modes**: general, director, editor, writer, dating
  coach, news analyst, business, fitness, money — specialist
  system prompts, auto-routed from Hinglish/English keywords,
  pinnable in the UI.
- **Quality gate**: confidence < 45%, high-stakes markers
  (medical/legal/money), or complexity score ≥ 4 → Muse offered
  with a visible reason.
- **Comedy intensity dial**: clean / mild / raw / full raw. Jay is
  an adult comedy creator; his swear words and double-meaning
  jokes are a style variable, not censored. Hard limits stay:
  no explicit sexual content, no harassment/deception tactics,
  dating help tasteful and consent-respecting. Fitness/money
  answers carry disclaimers.

## Persona + learning

Jarvis-butler Hinglish persona; style profile injected from
`LearningCore` (preferences, edit-style notes, feedback, aliases,
capped at 1600 chars) or via `BrainEngine.styleProfileProvider`.

## Coordinator integration

1. **Setup Centre catalog**: append `BrainCatalog.downloadItems`
   (3 models + llama.cpp guide entry) to `DownloadManager`'s
   catalog. Downloads then get the existing resume +
   fingerprint-confirmation flow; `LocalLLMManager.refreshStatus()`
   reads `DownloadManager.shared.states` for progress.
2. **HUD mode**: add a `brain` case to `HUDMode` and show
   `BrainChatView(engine: .shared, accent: theme.primary)`
   (cyan Jarvis / red Ultron).
3. **Muse handoff**: either set
   `BrainEngine.shared.museHandoff = { text in … }` routing into
   CommandRouter's existing Muse typing path (currently private
   `sendToClaude`), or observe
   `Notification.Name.brainMuseHandoffRequested`
   (`userInfo["text"]` = rendered context pack). Respect the
   existing `autoSendToClaude` setting — default type-only.
4. **Voice**: route brain-ish transcripts to
   `await BrainEngine.shared.handleVoiceCommand(transcript)`
   (returns spoken summary or nil if not a brain command), or
   call `await BrainEngine.shared.ask(question)` directly.
5. **App quit**: call `LocalLLMManager.shared.stop()` so the
   child `llama-server` does not outlive Jarvis.

## Limits (stated plainly)

- Local 8B/14B quality ≠ frontier cloud quality; that is exactly
  what the Muse escalation is for.
- DuckDuckGo HTML parsing can break if DDG changes markup or
  rate-limits; Chrome fallback covers it.
- RSS feeds can move/die; failed feeds are named in the briefing,
  and the feed list is configurable.
- Currency offline table is rough by design and labelled so.
- Not compiled/tested on macOS in this environment (Linux VM, no
  Swift toolchain) — static-checked only. First Mac build may
  surface small SwiftUI/concurrency warnings to clean up.
