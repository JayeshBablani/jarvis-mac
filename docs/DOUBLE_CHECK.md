# Double-Check Gate — bhejne se pehle do baar check

Jay ka rule (2026-12-24): **"make double checks before sending me."**
Koi bhi zip Jay ko bhejne se pehle ye gate chalega. Ek pass kaafi nahi.

## Kyun

Jarvis yahan (Linux) banta hai, compile Jay ke MacBook Air M5 par hota
hai (Xcode, Swift 5 language mode, macOS 27.3 SDK, deployment target
macOS 14). Yahan macOS compiler nahi hai, isliye har delivery se pehle
static audit hi compile-errors ko pehle pakadne ka tareeka hai.
v0.5.1–0.5.3 me teen rounds lage (LiveAlert type mismatch, self
before super.init, guard fallthrough) — ye gate unhi galtiyon ko
dobara hone se rokne ke liye hai.

## Gate checklist (har delivery se pehle, poora codebase)

1. **Cross-file symbols** — har type/function/property jo reference
   hua hai, exist karta hai; argument labels, order, return type
   definition se match karte hain. Memberwise-init calls label-by-label.
2. **Type mismatches** — closures/callbacks (`onX` hooks), assignments,
   returns, ternary branches: struct vs String jaisi galtiyan.
3. **Guard-else fallthrough** — har guard ka else scope se bahar
   nikalta hai (return/throw/continue/break). Intentional fallthrough
   ho toh plain `if`, guard nahi.
4. **Init order** — superclass wale class me `super.init()` se pehle
   `self` access nahi; `@Published`/`@StateObject` jaisi wrapped
   properties backing-storage (`_x = Published(wrappedValue:)`) se
   assign hoti hain phase 1 me.
5. **SwiftUI** — `@State/@Binding/@ObservedObject/@StateObject`
   sahi jagah, ViewBuilder me conditionals/switch/let valid,
   ForEach ke elements Identifiable ya `id:` diya hai.
6. **Optionals** — force-unwrap/`try!`/`as!` sirf documented wajah se.
7. **Enum exhaustiveness** — har switch poora, framework enums par
   `@unknown default`.
8. **Codable / Identifiable / Hashable** — synthesis valid, computed
   `id` synthesis se bahar, custom `init(from:)` ke saath encode bhi.
9. **Concurrency** — Swift 5 mode me jo error hai wo fix; jo warning
   hai wo note (Swift 6 mode kabhi on ho toh pehle ye saaf honge).
10. **Availability** — target macOS 14 se naya API bina `@available`
    nahi; deprecated APIs jahan safe ho modern replacement se badle
    (removed-API risk kam karne ke liye).
11. **Duplicate types** — ek naam, ek definition (fileprivate
    duplicates jaan-bujh kar hon toh note).
12. **Version + preservation** — version har jagah ek (Info.plist,
    build.sh, make-dmg.sh, SettingsView fallback, README, CHANGELOG);
    bundle ID `com.jayeshbablani.jarvis` aur signing same; data/
    downloads Application Support me, upgrade me kuch re-download nahi.
13. **Zip verify** — zip banta hai, contents list hoti hai, fixed
    lines zip ke andar grep se confirm hoti hain, shell scripts
    `bash -n` pass karte hain, plist parse hota hai.

## Build failure = saaf summary

`./build.sh` (aur `./make-dmg.sh` usi ke through) poora compiler
output `build/last-build.log` me rakhta hai. Fail hone par terminal
par **sirf `error:` wali lines** print hoti hain + log ka path.
Jay ko poora terminal copy nahi karna — bas error lines bhejni hain.
Warnings build nahi rokti; unki ginti success par dikhti hai.

## Sach ye hai (honest limit)

Ye gate compile-error ka risk bahut kam karta hai, zero nahi karta —
asli proof Jay ke M5 ka build hi hai, kyunki yahan macOS SDK/compiler
nahi hai. Runtime behaviour (mic latency, TTS, permissions) bhi sirf
M5 par confirm hota hai. Agar phir bhi error aaye, `error:` lines se
usi round me fix hoga.

## v0.5.4 me gate pehli baar chala

- Saare 25 Swift files (~30,000 lines) chaar parallel audit passes me
  poore padhe gaye + scripted cross-checks (duplicate types, wrappers,
  availability suspects, Identifiable).
- Mila aur fix hua: VoiceEngine init me `@Published continuousEnabled`
  ka wrapped assignment `super.init()` se pehle (backing-storage
  assignment kar diya).
- Modernised (deprecated → macOS 14 replacement): `NSApp.activate()`,
  `activate(from:options:)`, EventKit `.authorized` hataya,
  FileHandle throwing APIs, `.foregroundColor` → `.foregroundStyle`
  (234 jagah, sab Color arguments).
- Baaki sab clean: symbols, labels, guards, switches, Codable,
  ViewBuilder, availability — koi certain/likely error nahi mila.

## v0.6.0 me gate dobara chala

Recording-feedback fixes (clock, fuzzy routing, TTS/mute, HUD layout,
download stall, learning threshold) ke baad gate phir chala: changed
files symbol/type/guard/ViewBuilder audit, simulations (intent 55/55,
stall/routine, conversation collapse), version consistency, zip
verify. Runtime (mic/TTS/layout on M5) Jay ke test se confirm hoga.

## v0.6.1 me gate dobara chala

M5 error VoiceEngine:1721 type-check timeout fix ke baad gate:
mega-expression audit (?? / && / || chains poore codebase me),
changed files brace/paren + symbol check, icon pack verify
(master/iconset/icns sizes), version 0.6.1/build 11 consistency,
bash -n, plist parse, zip contents + fixed-line grep.

- Escaping-closure capture: custom helpers taking @ViewBuilder/content/closure params must not pass them into escaping contexts (DisclosureGroup, GeometryReader, Task, DispatchQueue, preference/animation closures). Evaluate content() into a let first or mark @escaping. (v0.6.2 HUDView:514 lesson.)

## v0.7.0 me gate dobara chala

Jay-feedback fixes (font scale/setting, TTS say-fallback, Setup non-modal window, ffmpeg mirrors + AVFoundation fallback, blueutil auto-install, typo tolerance + fuzzy file finder) ke baad gate: changed-file symbol/cross-reference check, brace/paren balance, duplicate types, version 0.7.0/build 14 consistency, bash -n, plist parse, zip contents + fixed-line grep, simulations (intent typo variants + fuzzy file matching). Runtime (TTS/setup window/downloads on M5) Jay ke test se confirm hoga.

## Syntax-balance check (v0.7.1, CommandRouter comment-brace bug)
Har delivery se pehle `python3 scripts/check-syntax.py` chalao — pass
hona chahiye. Ye har Swift file me strings/comments strip karke
brace/paren/bracket balance, depth-never-negative, trailing `//`
comment me fasa hua `{`, aur malformed if/guard check karta hai.
v0.7.0 bug: `if ... // canonical: ... {` — brace comment ke andar
tha, compiler ko kabhi mila hi nahi. Rule: **brace hamesha comment
se pehle, kabhi comment ke baad nahi.**

## Framework constants (v0.7.2, AVLinearPCMIsInterleaved bug)

Har AV*/CM*/kAudio/kCV/kCM constant SDK me sach me exist karta hai —
naam guess nahi hoga. Audio-settings keys `...Key` suffix wale hain
(AVFormatIDKey, AVLinearPCMIsNonInterleavedKey — dhyaan: NON-interleaved,
value ulta). Naya framework constant use ho toh exact naam + import
(CoreMedia/CoreVideo/CoreAudioTypes) dono verify karo.

- v0.7.3: AVLinearPCMIsNonInterleavedKey also invalid; real name AVLinearPCMIsNonInterleaved (no Key). Prefer removing optional keys whose default matches need.
