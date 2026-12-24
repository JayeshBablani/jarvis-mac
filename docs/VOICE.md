# Jarvis voice guide

How Jarvis sounds, how to make it sound better for free, and where the
hard line is: **no actor voice cloning, ever.**

## How the Jarvis voice approximation works

Jarvis speaks with macOS's built-in text-to-speech (`AVSpeechSynthesizer`),
using the best British English voice installed on the Mac — normally
**Daniel (en-GB)**. The "Jarvis" character comes from three lawful
ingredients, none of which copy any actor:

1. **Voice choice** — a calm, precise British male system voice.
2. **Delivery tuning** — the Jarvis profile speaks slightly slower than
   default (rate 0.46, where 0.5 is normal) at near-natural pitch
   (multiplier 0.92). Unhurried and level reads as "butler"; fast or
   high reads as "notification".
3. **Butler phrasing** — original, generic butler lines written for this
   app: "At your service, sir.", "Very good, sir.", "Right away.",
   "Shall I proceed?" Short confirmations, no rambling. This is a
   writing style, not anyone's performance, and the app uses no film
   dialogue, recordings, or Marvel assets.

If a specific voice is picked in Settings (`voiceIdentifier`), that voice
is used; otherwise Jarvis auto-picks the best available en-GB voice.

## Get a much better British voice — free, from Apple

The voice that ships pre-installed is the compact version. Apple gives
away far better Enhanced/Premium versions of the same voices, free,
built into macOS:

1. Open **System Settings → Accessibility → Spoken Content**.
2. Click **System Voice → Manage Voices…** (on some macOS versions the
   list opens directly from the System Voice pop-up).
3. Expand **English (UK)** and download the **Enhanced** or **Premium**
   variant of Daniel (and, if you like, other en-GB voices such as Kate,
   Jamie, or Serena — availability varies by macOS version).
4. Back in Jarvis Settings, pick the downloaded voice, or leave the
   voice on auto — Jarvis prefers the highest-quality en-GB voice it
   finds.

Downloads are a few hundred MB each, happen once, and then work fully
offline. This single step is the biggest free quality jump available:
smoother prosody, less robotic consonants, proper British intonation.

Tip: use the **Play** preview in Manage Voices to compare. Premium
voices are noticeably more natural than Enhanced, which are noticeably
better than the compact default.

## Ultron profile

The Ultron theme pairs the red HUD with a different delivery profile,
still a system voice — no actor involved:

- **Voice:** the same best en-GB male system voice (Daniel when
  installed) — depth comes from delivery, not a different person.
- **Rate:** slow, 0.42. Menace lives in the pauses.
- **Pitch:** lowered, multiplier 0.55.
- **Phrasing:** colder and more declarative than the butler profile,
  written originally for this app.

If 0.55 pitch sounds cartoonish or muffled on Jay's speakers, that is a
one-line tuning change in the voice engine — raise pitch toward 0.7
before raising the rate; slow-and-clear beats deep-and-muffled.

## No actor voice cloning — the rule and why

Jarvis will not clone, imitate, or synthesise the voice of Paul Bettany,
James Spader, or any other actor or real person. This is a hard limit,
not a missing feature:

- A person's voice is their identity and livelihood. Cloning it without
  their consent is impersonation, and using a cloned performance —
  even privately, and certainly in any video Jay publishes — invites
  right-of-publicity, copyright, and platform-policy trouble.
- "It's just for me at home" does not fix consent, and a personal
  assistant that can speak in a real person's voice is exactly the tool
  that gets misused for fake calls and fake clips.
- The closest lawful options are already good: Apple's free Premium
  British voices (above), butler-style original phrasing, and — as a
  future upgrade — open local TTS voices (below) that are trained and
  released for exactly this kind of use.

So: Jarvis sounds like *a* British butler AI, in the spirit of the
genre. He does not sound like, and must not be made to sound like, any
specific actor.

## Future upgrade path: free local TTS (Piper)

If system voices ever feel limiting, the planned upgrade is
[Piper](https://github.com/rhasspy/piper) — a free, fast, fully offline
neural text-to-speech engine that runs on the Mac:

- Voices are small ONNX models; British English options include
  `en_GB-alan`, `en_GB-jenny_dioco`, and `en_GB-northern_english_male`
  (check each voice's licence before bundling — most are permissive).
- Integration shape: bundle the Piper binary + one voice model, pipe
  reply text in, play the WAV out. No cloud, no per-use cost, works
  with Wi-Fi off — consistent with the free/on-device rule.
- Piper voices are original synthetic voices released for use, not
  clones of actors, so this stays inside the no-cloning rule.

This is an upgrade path, not a current dependency. System voices first;
Piper only if Jay wants more after hearing the Premium downloads.

## Voice recognition (who may give orders)

Separate from how Jarvis *sounds* is who Jarvis *obeys*:

- **Owner (Jay):** all commands, with confirmation + Touch ID on
  dangerous ones.
- **Trusted voices** Jay enrols: safe and moderate commands only.
- **Unknown voices:** refused.

Enrolment records three short phrases per person (4 seconds each,
guided on screen) to
`~/Library/Application Support/JarvisMac/voiceprints/<name>/` with a
`profile.json`. The first person enrolled is the owner; later
enrolments are trusted.

**Current honest status:** the speaker-verification model (sherpa-onnx,
Apache-2.0) is a Phase-0 spike and is **not wired yet**. The app says
so plainly:

> Voiceprint model not yet wired — enrolment samples saved; dangerous commands protected by confirmation + Touch ID.

Until the model lands and is tuned on Jay's own samples, enrolment is
preparation, not proof of identity — which is why dangerous commands
always need a spoken confirmation plus Touch ID / the system password
prompt. See `docs/SECURITY.md` for the full model, limits (replay,
similar voices, a cold), and the anti-replay plan.


## v0.8.0 voice/session rules
- Wake-gated: nothing acts until "Jarvis". Then conversation session stays open across sentences until an end phrase: "that's it", "bas abhi ke liye itna hi", "okay bas", "bas itna hi", "so jao", "chup karo", "baat khatam". 15-min idle safety only.
- Barge-in instant: "ruko", "stop", "chup", "wait", or starting a command while Jarvis speaks stops TTS mid-sentence. "Mute ho jao" stops + mutes.
- Language-matched voices at normal speed: Hinglish/Hindi -> hi-IN (Lekha), English -> Daniel en-GB. Sentence chunks with punctuation pauses, strict queue.
- Better voices: System Settings -> Accessibility -> Spoken Content -> System Voice -> Manage Voices -> Hindi: Lekha (Enhanced); English (UK): Daniel (Enhanced). Pick/test in Jarvis Settings.
- Mute: labelled button + banner + spoken confirmation; text-only only while muted; session-only.

## v0.9.2 one locked voice per reply
- A reply gets ONE voice, locked before speaking from the dominant
  language of the whole reply: Hindi-dominant -> Settings Hindi voice
  (auto Lekha), English-dominant -> Settings English voice (auto
  Daniel). Sentences, emphasis fragments, streaming chunks,
  pause/resume and the /usr/bin/say fallback all use that same voice.
- Acks and fillers lock the voice for the reply that follows; the
  wake ack speaks in the last reply's language ("Ji, sir?" /
  "Yes, sir?"). No male/female flip inside a reply, ever.
- The say fallback uses the locked voice name and plan rate; it never
  retries in the system default voice. Base rate/pitch are fixed per
  reply (no random jitter), so speech sounds consistent.
