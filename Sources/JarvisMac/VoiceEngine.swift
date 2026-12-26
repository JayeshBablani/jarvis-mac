// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import Combine
import AppKit
import AVFoundation
import Speech
import Carbon

// MARK: - VoiceEngine (v0.5.0 voice fix)
//
// Why v0.4.1 felt broken, and what changed:
//  1. `continuousListening` defaulted OFF and nothing started listening at
//     launch, so "hello Jarvis" had no listener. Now: continuous listening
//     defaults ON (UserDefaults key below; legacy saved `false` from the old
//     default is migrated), and the engine bootstraps itself ~0.6s after
//     init when mic + speech permissions are already granted. First time
//     Jay grants permission via Start Listening / hotkey, continuous is
//     persisted ON. Privacy off-switch: setContinuousListening(false)
//     or "stop listening". (Mute is text-only replies, mic stays on —
//     see v0.6.0 notes below.)
//  2. Wake was checked only on the finalised utterance after 1.2s of
//     silence, exact substring. Now wake is detected on PARTIAL transcripts:
//     visual ack (status .hearing + onWakeDetected + hudShouldStayOpen) is
//     instant; if no command words follow within ~300ms, spoken "Yes, sir?"
//     fires from a pre-warmed, voice-cached synthesiser. Wake+command in one
//     breath ("hello Jarvis, Chrome kholo") skips the ack and routes after
//     ~550ms of silence. Fuzzy wake: hello/hey/hi/ok/oye/arre/suno + Jarvis
//     (also jarves/jarwis/jervis/jaarvis/जार्विस, Ultron, custom wakePhrase),
//     bare "Jarvis", and command-before-wake ("Chrome kholo Jarvis").
//  3. Recognition errors / unavailable recogniser / engine failure used to
//     set isListening=false and die silently. Now every failure publishes
//     status .error with a plain-language message + recoveryHint, retries
//     with backoff (0.25s→5s) while listening is desired, a 2s watchdog
//     revives a dead session, refreshes the session before Apple's ~60s
//     task limit, and auto-starts if a denied permission is later granted
//     in System Settings. Session swaps keep AVAudioEngine + tap running
//     (only the recognition request/task is replaced), so restarts have no
//     mic on/off flicker and don't clip the next wake word.
//  4. Speech during TTS used to be discarded. Now barge-in: wake word or
//     "stop/ruko/chup" interrupts a reply; any non-echo speech interrupts
//     the short "Yes, sir?" ack, so Jay can talk straight over it. Echo of
//     Jarvis's own voice is filtered by comparing against the spoken text.
//  5. TTS: voice is cached (Daniel Premium → Enhanced → Daniel → en-GB
//     male → en-GB → en-IN → en-US → system default), synthesiser is
//     pre-warmed with a silent utterance, contextualStrings boost wake /
//     Hinglish command words, and streaming APIs speak sentence-by-sentence
//     while a brain reply is still generating.
//
// INTEGRATION HOOKS (integrator: HUDView / JarvisApp / SettingsView /
// CommandRouter — none of these are required for the basic fix, the engine
// self-bootstraps; wire them for the full Iron Man feel):
//  - HUD reactor/label: observe voice.status (VoiceStatus: idle /
//    requestingPermission / listening / hearing / thinking / speaking /
//    confirming / muted / error(String)); status.label + status.plainText.
//    Live captions: voice.partialTranscript; level meter: voice.inputLevel
//    (0...1); speaking caption: voice.speakingText.
//  - HUD must NOT auto-close while voice.hudShouldStayOpen is true; assign
//    voice.onRequestShowHUD = { openWindow(id: "hud"); NSApp.activate(...) }
//    so a wake word from another app raises the HUD. Also available:
//    onWakeDetected, onPartialTranscript(String), onCommandRouted(String),
//    onStatusChanged(VoiceStatus).
//  - Settings "Continuous listening" toggle should call
//    voice.setContinuousListening(_:) (persists UserDefaults
//    "JarvisVoice.continuousListening.v2" + settings.continuousListening),
//    not just flip the settings bool. Mute toggle binds to
//    voice.isMuted / voice.setMuted(_:) / voice.toggleMute() — mute is
//    TEXT-ONLY replies with listening still on (session-only,
//    default off every launch); show a text-only indicator whenever voice.isMuted is true.
//    Hotkey Cmd+Option+M toggles mute; Cmd+Option+J toggles listening.
//    Voice Diagnostics: voice.runAudibleSelfTest() (Test Speaker
//    already calls it); optional launch greeting toggle binds to
//    voice.speakGreetingOnLaunch (default off).
//  - Settings voice section: embed VoiceDiagnosticsView(state:voice:) —
//    permission status + fix buttons, live level, last heard, recogniser
//    state, test mic/speaker/wake. Needs the VoiceEngine instance passed
//    into SettingsView (currently only state + voiceprint are passed).
//  - CommandRouter: no change required (handle(transcript:) is called with
//    wake already stripped; speak(_:) unchanged). For brain/long replies,
//    call voice.acknowledge() first, then stream with
//    voice.beginStreamingReply() + voice.enqueueSpeechChunk(_:) +
//    voice.endStreamingReply(), or voice.speakStreaming(asyncSequence).
//    Slow-sounding commands already get an instant spoken ack from the
//    engine before routing. Router "stop listening" stops the mic for
//    this session only; next launch still auto-listens if continuous
//    is ON. Mute is separate: text-only replies, mic stays on.
//  - Models.swift (optional cleanup): JarvisSettings.continuousListening
//    default/decode-fallback can flip to true; the engine's UserDefaults
//    key wins either way, so this is cosmetic.
//
// v0.6.0 voice/command fix (Jay's recording: wake ack worked, then
// "Scan my MacBook for useless data / clean my MacBook" fragmented into
// "Can my MacBook…" + "Useless data" and got repeated canned apologies;
// TTS also went silent):
//  - Endpointing is generous now: 2.2s silence in the post-wake command
//    window (9.5s), 1.8s for wake+command in one breath. Fragments
//    (<3 words without a verb, or trailing off mid-phrase) are HELD and
//    merged with the next utterance instead of routed alone; single-word
//    stop/help/mute/yes/no still route instantly.
//  - MUTE MEANS TEXT-ONLY (Jay: "mute sirf tab typing me replies
//    chaiye, warna typing plus voice dono"). Default: every reply is
//    typed in the conversation AND spoken. Explicit mute / Cmd+Option+M
//    turns TTS off only — listening stays ON so "unmute" is heard, the
//    unmute confirmation is spoken, and mute is session-only
//    (default OFF every launch; see TTS deep fix below). Mic privacy is separate:
//    "stop listening" / continuous-off.
//  - TTS can no longer die silently: guaranteed voice fallback (any en
//    voice, then any voice, then system default — never a missing
//    Daniel), a mirror queue with didStart/didFinish tracking, a
//    watchdog that clears a stuck queue and re-speaks with the system
//    voice, instant-finish (missing-voice) detection switching to safe
//    voice selection, and runAudibleSelfTest() for diagnostics.
//
// TTS deep fix (Jay v0.6.3: NO spoken reply at all). Audit findings
// and fixes, end to end:
//  - Voice pick preferred Premium/Enhanced Daniel. A premium voice
//    that is listed but not downloaded can play SILENTLY with normal
//    didStart/didFinish callbacks, so no watchdog ever fired. Pick
//    now prefers always-installed default-quality voices first
//    (Daniel default -> en-GB male default -> … -> any default ->
//    enhanced/premium only as last resort -> nil system default).
//  - Mute persisted across relaunch, so one accidental/mis-heard
//    mute silenced every later session. Mute is now SESSION-ONLY:
//    every launch starts unmuted (typed + spoken), explicit mute
//    still works until quit, and a previously persisted mute is
//    cleared + logged at bootstrap.
//  - Older builds muted the Mac's output; bootstrap now unmutes
//    system output once and lifts volume 0 -> 40% (logged), so a
//    stuck-at-zero output cannot silence replies.
//  - Robust fallback: if AVSpeechSynthesizer gives no didStart
//    within 1s for the head utterance (or instant-finishes /
//    overruns / self-test never starts), the queued text is spoken
//    via /usr/bin/say (retained Process, Daniel if available else
//    default voice, rate 175, terminated on stop/barge-in/mute).
//    While a say process/queue is active, new utterances join the
//    say queue instead of talking over it.
//  - Diagnostics: lastSpeakAttemptAt/Text/Engine/Result +
//    systemVolumeAtLastSpeak + sayFallbackCount are published;
//    Voice Diagnostics shows them and Test Speaker uses this same
//    speak path (runAudibleSelfTest -> enqueueUtterance).
//  - Barge-in/status checks use isSpeechActive (synthesizer OR say
//    process OR queued say), so "stop" also kills the fallback.
//
// Honest limits: Apple Speech partials arrive when they arrive (~200-500ms
// after speech starts on-device) — the ~300ms ack target is measured from
// the first partial containing the wake word, not from Jay's first sound.
// Barge-in on open speakers can occasionally false-trigger from loud TV /
// echo despite the echo filter; headphones eliminate it. On-device
// recognition depends on locale support (published as onDeviceRecognition).

// MARK: - Published voice state

enum VoiceStatus: Equatable {
    case idle
    case requestingPermission
    case listening          // mic open, waiting for wake word
    case hearing            // wake heard / command being spoken right now
    case thinking
    case speaking
    case confirming
    case muted              // voice muted = text-only replies; mic still listening
    case error(String)      // plain-language message, see recoveryHint

    var label: String {
        switch self {
        case .idle: return "STANDBY"
        case .requestingPermission: return "PERMISSION NEEDED"
        case .listening: return "LISTENING"
        case .hearing: return "HEARING YOU"
        case .thinking: return "PROCESSING"
        case .speaking: return "SPEAKING"
        case .confirming: return "CONFIRMATION REQUIRED"
        case .muted: return "TEXT ONLY"
        case .error: return "VOICE PROBLEM"
        }
    }

    var plainText: String {
        switch self {
        case .idle: return "Voice is off. Press Listen or Cmd+Option+J."
        case .requestingPermission: return "Waiting for microphone / speech permission."
        case .listening: return "Sun raha hoon, sir — bolo “Jarvis”."
        case .hearing: return "Yes, sir? Boliye."
        case .thinking: return "Working on it, sir."
        case .speaking: return "Speaking — bolo “Jarvis” ya “stop” to interrupt."
        case .confirming: return "Bas haan ya nahi boliye, sir."
        case .muted: return "Voice muted — replies typed only, listening still on. Bolo \"unmute\" ya Cmd+Option+M."
        case .error(let message): return message
        }
    }

    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}

enum VoicePermissionState: String {
    case granted
    case denied
    case notDetermined
    case restricted
    case unknown

    var displayName: String {
        switch self {
        case .granted: return "Granted ✓"
        case .denied: return "Denied ✗"
        case .notDetermined: return "Not asked yet"
        case .restricted: return "Restricted ✗"
        case .unknown: return "Unknown"
        }
    }
}

/// Result of fuzzy wake detection on a transcript.
struct WakeMatch {
    /// Command text with wake/greeting stripped; nil = bare wake, no command yet.
    let command: String?
}

// MARK: - Audio tap box (audio-thread safe)

/// The tap closure runs on the audio render thread. It only touches this
/// box: appends the buffer to the current recognition request and reports
/// a throttled input level. Session restarts swap `request` under the lock
/// without stopping the engine or reinstalling the tap.
private final class AudioTapBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var lastLevelDispatch: TimeInterval = 0
    var onLevel: (@Sendable (Double) -> Void)?

    func setRequest(_ newRequest: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        let old = request
        request = newRequest
        lock.unlock()
        old?.endAudio()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let current = request
        lock.unlock()
        current?.append(buffer)
    }

    func reportLevel(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var sum: Float = 0
        let count = Int(buffer.frameLength)
        for i in 0..<count {
            let sample = channel[i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(count))
        let now = Date().timeIntervalSince1970
        lock.lock()
        let shouldDispatch = now - lastLevelDispatch >= 0.066   // ~15 Hz max
        if shouldDispatch { lastLevelDispatch = now }
        lock.unlock()
        guard shouldDispatch, let onLevel else { return }
        // -60 dBFS (silence) … 0 dBFS (clipping) → 0…1.
        let level: Double
        if rms <= 0.000_01 {
            level = 0
        } else {
            let db = 20.0 * log10(Double(rms))
            level = min(1.0, max(0.0, (db + 60.0) / 60.0))
        }
        onLevel(level)
    }
}

/// v0.9.2 ONE locked voice for a whole reply. Jay heard male ->
/// female -> male inside single replies because every sentence
/// re-ran language detection (Daniel en-GB vs Lekha hi-IN), the
/// emphasis splitter re-picked per fragment, acks/fillers picked
/// independently, and the say fallback could retry in the system
/// default voice (Samantha). A plan is chosen ONCE from the
/// dominant language of the whole reply (acks/fillers lock it for
/// the reply that follows) and is carried by every queued
/// sentence/fragment, the pause snapshot, streaming chunks and
/// the /usr/bin/say fallback. Nothing re-picks mid-reply.
struct SpeechVoicePlan {
    var id: Int
    var voice: AVSpeechSynthesisVoice?
    /// Dominant language of the reply this plan was locked for.
    var isHindi: Bool
    /// Fixed base delivery for the whole reply (no per-sentence
    /// random jitter — that read as inconsistent speech).
    var baseRate: Float
    var basePitch: Float
    /// /usr/bin/say words-per-minute matching baseRate.
    var sayRate: Int
    var voiceName: String { voice?.name ?? "system default" }
    var label: String {
        voice.map { "\($0.name) (\($0.language))" } ?? "system default"
    }
    /// Transliterate Hinglish to Devanagari only when the locked
    /// voice actually speaks Hindi; an English locked voice must
    /// never be handed Devanagari mid-reply.
    var transliterateHinglish: Bool {
        voice?.language.lowercased().hasPrefix("hi") == true
    }
}

/// One utterance in the TTS mirror queue (stuck-queue watchdog).
private struct QueuedSpeech {
    var text: String
    var enqueuedAt: Date
    var startedAt: Date?
    var isAck: Bool
    var isPrewarm: Bool
    var retried: Bool
    var bypassMute: Bool
    /// Locked voice plan for the reply this utterance belongs to.
    var plan: SpeechVoicePlan
}

// MARK: - VoiceEngine

@MainActor
final class VoiceEngine: NSObject, ObservableObject,
                         AVSpeechSynthesizerDelegate, SFSpeechRecognizerDelegate {

    /// UserDefaults key for the continuous-listening preference (v2: the
    /// old settings-bool default of OFF is migrated to ON-after-grant).
    static let continuousListeningDefaultsKey = "JarvisVoice.continuousListening.v2"
    /// Persisted voice-mute (text-only replies). Default OFF: typed +
    /// spoken for every reply unless Jay explicitly mutes.
    static let voiceMutedDefaultsKey = "JarvisVoice.voiceMuted.v1"
    static let safeVoiceDefaultsKey = "JarvisVoice.safeVoiceMode.v1"
    static let greetingDefaultsKey = "JarvisVoice.speakGreetingOnLaunch.v1"

    // Endpointing (v0.6.0): generous silence before finalising so a
    // natural mid-command pause no longer fragments the transcript.
    private static let endpointSilenceAwaiting = 1.6
    private static let endpointSilenceWakeCommand = 1.4
    private static let endpointSilenceConfirmation = 1.0
    private static let endpointSilencePushToTalk = 2.0
    private static let endpointSilenceAmbient = 1.8
    /// Post-wake / follow-up listening window for the full command.
    private static let commandWindowSeconds = 9.5
    /// How long a held fragment waits for its continuation before it is
    /// routed alone (router fuzzy/clarify then handles it).
    private static let fragmentHoldSeconds = 4.5
    private static let fragmentMergeWindowSeconds = 10.0

    // Published state for HUD / menu bar / diagnostics.
    @Published private(set) var status: VoiceStatus = .idle
    @Published private(set) var isListening: Bool = false
    @Published private(set) var isSpeaking: Bool = false
    @Published private(set) var isMuted: Bool = false
    @Published private(set) var continuousEnabled: Bool = true
    @Published private(set) var awaitingCommand: Bool = false
    /// v0.8.0 conversation session: after "Jarvis", Jay keeps
    /// talking across sentences with NO wake word each time, until
    /// an end phrase ("that's it", "bas abhi ke liye itna hi",
    /// "okay bas", "so jao"…). Outside a session, ambient speech
    /// is ignored completely.
    @Published private(set) var inConversation: Bool = false
    /// v0.9.0: speech paused by interrupt — "continue/aage bolo"
    /// resumes from the exact point, never restarts the sentence.
    @Published private(set) var isSpeechPaused: Bool = false
    /// Live partial transcript (diagnostics always; HUD caption when addressed).
    @Published private(set) var partialTranscript: String = ""
    @Published private(set) var lastHeardTranscript: String = ""
    @Published private(set) var speakingText: String = ""
    /// Mic input level 0…1, ~15 Hz while listening.
    @Published private(set) var inputLevel: Double = 0
    @Published private(set) var peakInputLevel: Double = 0
    /// HUD must stay open while true; integrator also wires onRequestShowHUD.
    @Published private(set) var hudShouldStayOpen: Bool = false
    @Published private(set) var micPermission: VoicePermissionState = .unknown
    @Published private(set) var speechPermission: VoicePermissionState = .unknown
    @Published private(set) var recognizerAvailable: Bool = false
    @Published private(set) var onDeviceRecognition: Bool = false
    @Published private(set) var recognizerLocale: String = ""
    @Published private(set) var selectedVoiceName: String = ""
    @Published private(set) var lastError: String = ""
    @Published private(set) var recoveryHint: String = ""
    @Published private(set) var sessionRestartCount: Int = 0
    @Published private(set) var lastRestartReason: String = ""
    @Published private(set) var lastWakeAt: Date?
    @Published private(set) var lastCommandAt: Date?
    // TTS diagnostics (Voice Diagnostics shows these; Test Speaker
    // exercises the same path). Engine is "AVSpeechSynthesizer
    // (Daniel…)", "/usr/bin/say (Daniel)", "muted (text-only)" or
    // "deduped"; result tracks didStart/finish/fallback/failure.
    @Published private(set) var lastSpeakAttemptAt: Date?
    @Published private(set) var lastSpeakText: String = ""
    @Published private(set) var lastSpeakEngine: String = "—"
    @Published private(set) var lastSpeakResult: String =
        "No speak attempt yet this launch"
    @Published private(set) var systemVolumeAtLastSpeak: Int?
    @Published private(set) var sayFallbackCount: Int = 0

    // Integration callbacks (assign from JarvisApp/HUD; all optional).
    var onWakeDetected: (() -> Void)?
    var onRequestShowHUD: (() -> Void)?
    var onPartialTranscript: ((String) -> Void)?
    var onCommandRouted: ((String) -> Void)?
    var onStatusChanged: ((VoiceStatus) -> Void)?

    private let state: AppState
    private let router: CommandRouter

    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private let tapBox = AudioTapBox()
    private var tapInstalled = false
    private let synthesizer = AVSpeechSynthesizer()

    /// True while ANY speech engine is talking or queued: the
    /// AVSpeechSynthesizer, the /usr/bin/say fallback process, or
    /// utterances waiting behind it. Barge-in, status and echo
    /// logic must use this, not synthesizer.isSpeaking alone, or
    /// "stop" would not kill a say-fallback reply.
    private var isSpeechActive: Bool {
        synthesizer.isSpeaking || sayProcess != nil || !sayQueue.isEmpty
    }

    private var desiredListening = false
    private var bootstrapped = false
    private var latestPartial = ""
    private var wakeAnnouncedThisUtterance = false
    /// v0.9.4: when the spoken wake ack last fired (re-ack guard).
    private var lastWakeAckAt: Date?
    private var awaitingSince: Date?
    private var sessionStartedAt: Date?
    private var lastCallbackAt: Date?
    private var consecutiveFailures = 0
    private var spokeCurrentError = false
    private var sessionPollutedByEcho = false
    private var isSpeakingAck = false
    /// Wake ack can be cut by the reply; slow-task ack must play out first.
    private var ackInterruptible = true
    private var hudStayOpenUntil: Date?
    private var recognitionGeneration = 0
    private var loggedOnDeviceFallback = false
    private var prewarmedTTS = false
    private var cachedVoice: AVSpeechSynthesisVoice?
    private var cachedVoiceKey = ""

    private var silenceTask: Task<Void, Never>?
    private var ackTask: Task<Void, Never>?
    private var fragmentHoldTask: Task<Void, Never>?
    private var awaitingExpiryTask: Task<Void, Never>?
    /// Fragment held for merging with the next utterance (v0.6.0).
    private var heldFragment: String?
    private var heldFragmentAt: Date?
    /// Mirror of the synthesizer queue for stuck-queue detection.
    private var speechQueue: [QueuedSpeech] = []
    /// Sentences held while paused (fallback if synthesizer flushed),
    /// each carrying its locked voice plan so resume cannot flip voice.
    private var pausedSentences: [QueuedSpeech] = []
    /// v0.9.2 locked-voice state: the plan an ack/filler locked for
    /// the reply that follows it, and when that inheritance expires.
    private var ackVoicePlan: SpeechVoicePlan?
    private var ackVoicePlanExpiresAt: Date?
    private var nextVoicePlanID = 1
    /// Dominant language of the most recent reply; the wake ack
    /// speaks in it so ack -> reply never flips male/female.
    private var lastReplyWasHindi = false  // v0.9.9 English default: "Hello Jarvis" -> "Yes, sir?" never "Ji/G sir"
    /// Ack language: explicit setting wins, else language Jay just used.
    private var ackHindi: Bool {
        switch state.settings.replyLanguage {
        case "english": return false
        case "hindi": return true
        default: return lastReplyWasHindi
        }
    }
    /// Plan of the reply currently paused (resume offer reuses it).
    private var pausedVoicePlan: SpeechVoicePlan?
    /// Locked plan for the streamed reply in progress.
    private var streamingVoicePlan: SpeechVoicePlan?
    private var pausedSayProcess = false
    /// After answering a new command, offer resume once.
    private var offerResumeAfterReply = false
    private var resumeOfferMade = false
    /// v0.9.1 hard echo gate: mic input ignored while speaking
    /// and for 900ms after speech ends (except interrupt words).
    private var echoGateUntil: Date?
    /// Recently spoken texts for echo-overlap detection.
    private var recentSpoken: [(text: String, at: Date)] = []
    private var lastSpokenReply = ""
    private var lastSpokenReplyAt: Date?
    private var commandRoutedSinceReply = true
    private var lastTTSStartedAt: Date?
    private var greetingSpokenThisLaunch = false
    /// Set when a chosen voice proved inaudible (instant finish / no
    /// start): future picks prefer always-installed default-quality
    /// voices over premium/enhanced ones that may not be downloaded.
    private var safeVoiceMode =
        UserDefaults.standard.bool(forKey: "JarvisVoice.safeVoiceMode.v1")
    /// /usr/bin/say fallback process (retained; terminated on
    /// stop/barge-in/mute) and its queue. While either is active,
    /// new utterances join the say queue.
    private var sayProcess: Process?
    private var sayQueue: [QueuedSpeech] = []
    /// Item the say process is currently speaking (its plan is the
    /// locked voice; the fallback never switches to another voice).
    private var currentSaySpeech: QueuedSpeech?
    private var sayRetriedSameVoice = false
    /// 1s didStart watchdog for the head utterance.
    private var didStartWatchdogTask: Task<Void, Never>?
    /// A persisted mute from an older build was found at launch and
    /// cleared (mute is session-only now); logged in bootstrap.
    private var clearedPersistedMute = false
    private var restartTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var notificationTokens: [NSObjectProtocol] = []
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var hotKeyHandlerRef: EventHandlerRef?

    // Streaming TTS state.
    private var streamingActive = false
    private var streamingBuffer = ""
    private var streamingTail = ""
    private var streamingLogged = false

    init(state: AppState, router: CommandRouter) {
        self.state = state
        self.router = router
        // Continuous ON unless Jay explicitly turned it off (v2 key).
        // Local first: reading self.continuousEnabled before super.init
        // is a compile error in a class with a superclass.
        let continuous = (UserDefaults.standard
            .object(forKey: Self.continuousListeningDefaultsKey) as? Bool) ?? true
        // Backing-storage assignment: a @Published wrapped assignment
        // before super.init() touches self via the enclosing-instance
        // subscript and can error in an NSObject subclass (v0.5.4 audit).
        _continuousEnabled = Published(wrappedValue: continuous)
        // Mute is SESSION-ONLY (v0.6.3 deep fix): every launch
        // starts unmuted — typed + spoken — so an accidental or
        // mis-heard mute can never silence later sessions. A mute
        // persisted by an older build is cleared here and logged
        // in bootstrap; explicit mute still works until quit.
        _isMuted = Published(wrappedValue: false)
        if UserDefaults.standard.bool(forKey: Self.voiceMutedDefaultsKey) {
            UserDefaults.standard.removeObject(
                forKey: Self.voiceMutedDefaultsKey)
            self.clearedPersistedMute = true
        }
        self.desiredListening = continuous
        super.init()
        synthesizer.delegate = self
        router.voice = self
        tapBox.onLevel = { [weak self] level in
            Task { @MainActor [weak self] in self?.publishLevel(level) }
        }
        registerHotKeys()
        observeSystemNotifications()
        refreshPermissions()
        startWatchdog()
        // Self-bootstrap so no JarvisApp change is required for the fix:
        // if permissions are already granted, start listening hands-free.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, !Task.isCancelled else { return }
            self.bootstrap()
        }
    }

    // No deinit cleanup: VoiceEngine lives for the app's lifetime, and
    // macOS releases hotkey registrations when the process exits.

    // MARK: - Bootstrap & preferences

    /// Starts hands-free listening if continuous is ON and permissions are
    /// already granted. Never prompts unprompted at launch; if permission
    /// was denied, publishes an error status with the fix. Safe to call
    /// again from JarvisApp (idempotent while listening).
    func bootstrap() {
        refreshPermissions()
        prewarmTTS()
        if state.settings.continuousListening != continuousEnabled {
            state.settings.continuousListening = continuousEnabled
            state.saveSettings()
        }
        if clearedPersistedMute, !bootstrapped {
            clearedPersistedMute = false
            state.addLog(speaker: "SYSTEM",
                         text: "Voice: a mute saved by an older build was cleared — voice is ON (typed + spoken). Mute is session-only now; bolo \"mute\" ya Cmd+Option+M text-only ke liye, sir.")
        }
        if !bootstrapped {
            // Older builds muted the Mac's output volume, which
            // silenced every reply. Recover once at launch: clear
            // output-muted, and lift a stuck 0% volume to 40%.
            _ = SystemControl.unmute()
            if let volume = SystemControl.currentVolume() {
                systemVolumeAtLastSpeak = volume
                if volume == 0 {
                    _ = SystemControl.setVolume(percent: 40)
                    systemVolumeAtLastSpeak = 40
                    state.addLog(speaker: "SYSTEM",
                                 text: "Voice: system volume was 0 at launch; set to 40% so replies are audible. Adjust freely, sir.")
                }
            }
        }
        maybeSpeakLaunchGreeting()
        guard continuousEnabled else {
            if !bootstrapped { setStatus(.idle) }
            bootstrapped = true
            return
        }
        desiredListening = true
        if micPermission == .granted && speechPermission == .granted {
            if !isListening { beginRecognition(reason: "launch — continuous listening") }
            if !bootstrapped {
                state.addLog(speaker: "SYSTEM",
                             text: "Voice: continuous listening ON. Bolo “hello Jarvis”, sir. (Mute: Cmd+Option+M)")
            }
        } else if micPermission == .denied || micPermission == .restricted
                    || speechPermission == .denied || speechPermission == .restricted {
            publishPermissionError()
        } else {
            setStatus(.idle)
            if !bootstrapped {
                state.addLog(speaker: "SYSTEM",
                             text: "Voice: press Listen or Cmd+Option+J once to grant mic/speech permission; after that Jarvis listens hands-free.")
            }
        }
        bootstrapped = true
    }

    /// Privacy toggle. ON persists and starts listening (requesting
    /// permission if needed); OFF persists and stops the mic fully.
    func setContinuousListening(_ enabled: Bool) {
        continuousEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.continuousListeningDefaultsKey)
        state.settings.continuousListening = enabled
        state.saveSettings()
        if enabled {
            startListening()
        } else {
            desiredListening = false
            teardownRecognition(full: true)
            awaitingCommand = false
            inConversation = false
            awaitingExpiryTask?.cancel()
            awaitingExpiryTask = nil
            setStatus(.idle)
            state.addLog(speaker: "SYSTEM",
                         text: "Voice: continuous listening OFF. Mic opens only on Listen / Cmd+Option+J.")
        }
    }

    /// Voice mute (Jay's rule): explicit mute = TEXT-ONLY replies;
    /// otherwise every reply is typed AND spoken. Listening stays ON
    /// while muted so "unmute / bolna shuru karo" is always heard.
    /// SESSION-ONLY: never persisted, every launch starts unmuted
    /// (default OFF). Cmd+Option+M toggles this; it no longer turns
    /// the mic off. Mic privacy is setContinuousListening(false) /
    /// "stop listening".
    func setMuted(_ muted: Bool, announce: Bool = false) {
        guard muted != isMuted else { return }
        isMuted = muted
        UserDefaults.standard.removeObject(
            forKey: Self.voiceMutedDefaultsKey)
        if muted {
            // v0.9.3 MUTE ABSOLUTE: instant hard stop of every
            // queue + say process killed, then TOTAL silence.
            // No spoken confirmation (Jay: mute means chup).
            stopSpeaking()
            setStatus(.muted)
            state.addLog(speaker: "SYSTEM",
                         text: "Voice: muted — hard stop, total silence, text-only. Listening stays ON for \"unmute\".")
            _ = announce
        } else {
            // Recover system output too: older builds muted the Mac's
            // output volume, which silenced every later reply.
            _ = SystemControl.unmute()
            setStatus(desiredListening ? .listening : .idle)
            state.addLog(speaker: "SYSTEM",
                         text: "Voice: unmuted — typed plus spoken replies.")
            if announce {
                speak("Unmuted, sir.")
            }
        }
    }

    func toggleMute() { setMuted(!isMuted, announce: !isMuted) }

    /// v0.9.3 "tez bolo / slow bolo": persistent TTS rate.
    func adjustSpeechSpeed(faster: Bool) {
        let cur = state.settings.speechRateMultiplier
        state.settings.speechRateMultiplier =
            min(1.6, max(0.6, cur + (faster ? 0.15 : -0.15)))
        state.saveSettings()
        speak(faster ? "Speed badha di, sir." : "Speed kam kar di, sir.")
    }

    /// Optional spoken greeting on launch. Default OFF; parent/settings
    /// can wire a toggle to this. Respects mute (typed only then).
    var speakGreetingOnLaunch: Bool {
        get { UserDefaults.standard.bool(forKey: Self.greetingDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.greetingDefaultsKey) }
    }

    private func maybeSpeakLaunchGreeting() {
        guard speakGreetingOnLaunch, !greetingSpokenThisLaunch else { return }
        greetingSpokenThisLaunch = true
        speak(state.settings.replyLanguage == "hindi"
            ? "Jarvis online hai, sir. Boliye, kya karna hai?"
            : "Jarvis online, sir. What shall we do?")
    }

    // MARK: - Listening control (existing public API, unchanged signatures)

    func toggleListening() {
        if isListening || desiredListening {
            stopListening()
        } else {
            startListening()
        }
    }

    func startListening() {
        desiredListening = true
        // Starting to listen never changes voice mute (text-only stays
        // text-only until Jay explicitly unmutes).
        refreshPermissions()
        prewarmTTS()
        if micPermission == .granted && speechPermission == .granted {
            consecutiveFailures = 0
            if !isListening { beginRecognition(reason: "start requested") }
            return
        }
        if micPermission == .denied || micPermission == .restricted
            || speechPermission == .denied || speechPermission == .restricted {
            publishPermissionError()
            return
        }
        // Not determined yet: ask (speech first, then mic), then start.
        setStatus(.requestingPermission)
        SFSpeechRecognizer.requestAuthorization { [weak self] speechStatus in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshPermissions()
                guard speechStatus == .authorized else {
                    self.publishPermissionError()
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.refreshPermissions()
                        if granted {
                            self.firstPermissionGrant()
                            self.beginRecognition(reason: "permission granted")
                        } else {
                            self.publishPermissionError()
                        }
                    }
                }
            }
        }
    }

    /// User-intent stop for this session (router "chup" / HUD button).
    /// Continuous preference is kept, so next launch listens again unless
    /// Jay turns continuous OFF or mutes.
    func stopListening() {
        desiredListening = false
        restartTask?.cancel()
        restartTask = nil
        teardownRecognition(full: true)
        awaitingCommand = false
        inConversation = false
        awaitingExpiryTask?.cancel()
        awaitingExpiryTask = nil
        clearHeldFragment()
        latestPartial = ""
        partialTranscript = ""
        if isSpeechActive {
            setStatus(.speaking)
        } else {
            setStatus(.idle)
            if state.pendingConfirmation == nil { state.assistantState = .idle }
        }
    }

    /// First successful grant turns continuous listening ON persistently,
    /// per Jay's "always listening" instruction.
    private func firstPermissionGrant() {
        if UserDefaults.standard.object(forKey: Self.continuousListeningDefaultsKey) == nil {
            continuousEnabled = true
            UserDefaults.standard.set(true, forKey: Self.continuousListeningDefaultsKey)
            state.settings.continuousListening = true
            state.saveSettings()
            state.addLog(speaker: "SYSTEM",
                         text: "Voice: permission granted — continuous listening is now ON. Bolo “hello Jarvis” anytime, sir.")
        }
    }

    func refreshPermissions() {
        let mic: VoicePermissionState
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: mic = .granted
        case .denied: mic = .denied
        case .restricted: mic = .restricted
        case .notDetermined: mic = .notDetermined
        @unknown default: mic = .unknown
        }
        if micPermission != mic { micPermission = mic }
        let speech: VoicePermissionState
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speech = .granted
        case .denied: speech = .denied
        case .restricted: speech = .restricted
        case .notDetermined: speech = .notDetermined
        @unknown default: speech = .unknown
        }
        if speechPermission != speech { speechPermission = speech }
    }

    private func publishPermissionError() {
        refreshPermissions()
        let which = micPermission != .granted ? "Microphone" : "Speech Recognition"
        let message = "Sir, \(which) permission is off, so I cannot hear you."
        lastError = message
        recoveryHint = "System Settings → Privacy & Security → \(which) → turn ON Jarvis. I will start listening automatically once it is on."
        setStatus(.error(message))
        state.addLog(speaker: "SYSTEM", text: "Voice: \(message) \(recoveryHint)")
        if !spokeCurrentError {
            spokeCurrentError = true
            speak("Sir, \(which) permission is off. Please enable Jarvis in System Settings, Privacy and Security, \(which). I will start listening automatically after that.")
        }
    }

    func openMicrophoneSettings() { PermissionsHelper.openSettings(PermissionsHelper.microphoneSettingsURL) }
    func openSpeechSettings() { PermissionsHelper.openSettings(PermissionsHelper.speechRecognitionSettingsURL) }

    /// One-tap fix for whatever the current error is (diagnostics button).
    func performRecoveryAction() {
        refreshPermissions()
        if micPermission == .denied || micPermission == .restricted {
            openMicrophoneSettings()
        } else if speechPermission == .denied || speechPermission == .restricted {
            openSpeechSettings()
        } else if micPermission != .granted || speechPermission != .granted {
            startListening()
        } else {
            restartListening()
        }
    }

    /// Full mic restart (diagnostics "Restart listening").
    func restartListening() {
        teardownRecognition(full: true)
        desiredListening = true
        consecutiveFailures = 0
        spokeCurrentError = false
        startListening()
    }

    // MARK: - Recognition session (never silently dies)

    private func makeRecognizerIfNeeded() -> SFSpeechRecognizer? {
        let wanted = state.settings.localeID
        if let existing = speechRecognizer,
           existing.locale.identifier.replacingOccurrences(of: "_", with: "-")
               .caseInsensitiveCompare(wanted) == .orderedSame {
            return existing
        }
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: wanted))
            ?? SFSpeechRecognizer(locale: Locale(identifier: "en-IN"))
            ?? SFSpeechRecognizer(locale: Locale(identifier: "en-GB"))
            ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        speechRecognizer = recognizer
        recognizer?.delegate = self
        if let recognizer {
            recognizerLocale = recognizer.locale.identifier
            recognizerAvailable = recognizer.isAvailable
            onDeviceRecognition = recognizer.supportsOnDeviceRecognition
        }
        return recognizer
    }

    /// full=true stops the audio engine and removes the tap (stop/mute/
    /// device change). full=false only ends the recognition task; the
    /// engine keeps running so the next session starts with no gap.
    private func teardownRecognition(full: Bool) {
        recognitionGeneration += 1
        silenceTask?.cancel()
        silenceTask = nil
        ackTask?.cancel()
        ackTask = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        tapBox.setRequest(nil)
        if full {
            if audioEngine.isRunning { audioEngine.stop() }
            if tapInstalled {
                audioEngine.inputNode.removeTap(onBus: 0)
                tapInstalled = false
            }
            isListening = false
            inputLevel = 0
        }
        wakeAnnouncedThisUtterance = false
        sessionPollutedByEcho = false
    }

    /// Starts or cleanly restarts a recognition session. On failure it
    /// publishes a plain-language error and schedules a backoff retry
    /// instead of dying (the v0.4.1 "processing then stops" bug).
    private func beginRecognition(reason: String) {
        guard desiredListening else { return }
        refreshPermissions()
        guard micPermission == .granted, speechPermission == .granted else {
            if micPermission == .denied || micPermission == .restricted
                || speechPermission == .denied || speechPermission == .restricted {
                publishPermissionError()
            }
            return
        }
        restartTask?.cancel()
        restartTask = nil
        teardownRecognition(full: false)
        latestPartial = ""
        partialTranscript = ""

        guard let recognizer = makeRecognizerIfNeeded() else {
            failAndScheduleRetry(
                message: "Sir, no speech recogniser is available for \(state.settings.localeID).",
                hint: "Try English (India) or English (UK) in Settings → Recognition language. Retrying automatically.")
            return
        }
        recognizerAvailable = recognizer.isAvailable
        onDeviceRecognition = recognizer.supportsOnDeviceRecognition
        guard recognizer.isAvailable else {
            failAndScheduleRetry(
                message: "Sir, speech recognition is temporarily unavailable.",
                hint: "This usually clears in a few seconds. I keep retrying automatically — no need to press anything.")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        // Boost the words that matter so "Jarvis" + Hinglish commands are
        // heard correctly the first time.
        request.contextualStrings = [
            "Jarvis", "hello Jarvis", "hey Jarvis", "oye Jarvis", "Jarvis stop", "stop", "mute",
            "kholo", "band karo", "chalu karo", "screenshot lo", "battery batao",
            "Chrome kholo", "music chalao", "volume badhao", "volume kam karo",
            "haan", "nahi", "chup ho jao", "kya kar sakte ho",
            "scan my MacBook", "clean my MacBook", "useless data",
            "MacBook scan karo", "kachra saaf karo", "faltu data",
            "storage batao", "space khali karo", "mute ho jao",
            "unmute", "bolna shuru karo", "awaaz on karo",
            "downloads folder", "desktop par", "documents me",
            "file delete karo", "video delete karo", "photo kholo",
            "pdf kholo", "dusra wala", "pehla wala", "teesra wala",
            "bluetooth on karo", "bluetooth band karo", "blue tooth"
        ]
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        } else if !loggedOnDeviceFallback {
            loggedOnDeviceFallback = true
            state.addLog(speaker: "SYSTEM",
                         text: "Voice: on-device recognition not supported for \(state.settings.localeID); Apple may process audio on its servers for this locale. en-IN/en-GB are usually fully on-device.")
        }

        // Start engine + tap once; later sessions only swap the request.
        if !audioEngine.isRunning {
            let inputNode = audioEngine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                failAndScheduleRetry(
                    message: "Sir, I cannot find a working microphone input.",
                    hint: "Check System Settings → Sound → Input, then I will recover automatically.")
                return
            }
            if tapInstalled {
                inputNode.removeTap(onBus: 0)
                tapInstalled = false
            }
            let box = tapBox
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                box.append(buffer)
                box.reportLevel(buffer)
            }
            tapInstalled = true
            audioEngine.prepare()
            do {
                try audioEngine.start()
            } catch {
                teardownRecognition(full: true)
                failAndScheduleRetry(
                    message: "Sir, the microphone could not be started. \(error.localizedDescription)",
                    hint: "Another app may be holding the mic, or the input device changed. Retrying automatically.")
                return
            }
        }

        tapBox.setRequest(request)
        isListening = true
        sessionStartedAt = Date()
        lastCallbackAt = Date()
        sessionRestartCount += 1
        lastRestartReason = reason
        if state.pendingConfirmation != nil {
            setStatus(.confirming)
        } else if isSpeechActive {
            setStatus(.speaking)
        } else if awaitingCommand {
            setStatus(.hearing)
        } else {
            setStatus(.listening)
        }

        let generation = recognitionGeneration
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            // Extract Sendable values before hopping to the main actor.
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errorCode = (error as NSError?)?.code
            let errorText = error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, self.recognitionGeneration == generation else { return }
                self.handleRecognition(text: text, isFinal: isFinal,
                                       errorCode: errorCode, errorText: errorText)
            }
        }
    }

    private func failAndScheduleRetry(message: String, hint: String) {
        isListening = false
        lastError = message
        recoveryHint = hint
        setStatus(.error(message))
        if consecutiveFailures >= 2 {
            state.addLog(speaker: "SYSTEM", text: "Voice: \(message) \(hint)")
        }
        if !spokeCurrentError {
            spokeCurrentError = true
            speak(message)
        }
        scheduleRestart(reason: message)
    }

    /// Backoff restart: 0.25s, 0.5s, 1s, 2s, 4s, capped at 5s. Normal
    /// session refreshes (after a command/ack) don't come through here —
    /// they restart immediately with no backoff.
    private func scheduleRestart(reason: String) {
        guard desiredListening, restartTask == nil else { return }
        consecutiveFailures += 1
        let delay = min(0.25 * pow(2.0, Double(min(consecutiveFailures - 1, 5))), 5.0)
        lastRestartReason = reason
        restartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.restartTask = nil
            if self.desiredListening, !self.isListening {
                self.beginRecognition(reason: "retry after: \(reason)")
            }
        }
    }

    private func handleRecognition(text: String?, isFinal: Bool,
                                   errorCode: Int?, errorText: String?) {
        guard desiredListening else { return }
        lastCallbackAt = Date()

        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            consecutiveFailures = 0
            spokeCurrentError = false
            processPartial(text)
            if isFinal {
                finalise(text)
                return
            }
        }

        if let errorText {
            // Tasks end with an error on silence/timeout (~60s max) and on
            // no-speech. Finalise anything heard; otherwise restart with
            // backoff. Never just stop while listening is desired.
            if !latestPartial.isEmpty {
                finalise(latestPartial)
            } else {
                isListening = false
                scheduleRestart(reason: "recognition ended (\(errorCode.map(String.init) ?? "?")): \(errorText)")
            }
        } else if isFinal, latestPartial.isEmpty {
            isListening = false
            scheduleRestart(reason: "recognition finished with no speech")
        }
    }

    // MARK: - Partial transcripts: instant ack, barge-in, live captions

    private func processPartial(_ text: String) {
        latestPartial = text
        partialTranscript = text
        lastHeardTranscript = text
        onPartialTranscript?(text)

        // v0.9.9 CORE: STOP/MUTE WHILE SPEAKING, checked FIRST —
        // before paused/ack/echo/routing. Recognition stays live
        // during TTS and own output is ducked (see enqueue), so
        // Jay's voice can win. Any stop/mute word anywhere in a
        // partial while speech is active/paused hard-kills every
        // queue instantly. Echo can never block this.
        if isSpeechActive || isSpeechPaused {
            let words = Self.normalize(text).split(separator: " ").map(String.init)
            // No "wait/bas": Jarvis's own replies contain those and
            // echo must not self-stop a long answer.
            let stopWords: Set<String> = ["stop", "mute", "ruko", "ruk",
                                          "chup", "quiet"]
            let shutUp = Self.normalize(text).contains("shut up")
            if shutUp || !Set(words).intersection(stopWords).isEmpty {
                if words.contains("mute") {
                    setMuted(true)
                } else {
                    stopSpeaking()
                }
                echoGateUntil = nil
                silenceTask?.cancel(); silenceTask = nil
                latestPartial = ""; partialTranscript = ""
                state.transcript = ""
                beginAwaitingWindow()
                setStatus(.hearing)
                beginRecognition(reason: "v0.9.9 stop/mute while speaking — clean session")
                return
            }
        }
        // v0.9.9 greeting language: "Hello/Hey Jarvis" -> English ack;
        // "Namaste/Oye/Suno Jarvis" -> Hindi ack. Auto mode only.
        if state.settings.replyLanguage == "auto" {
            let n = Self.normalize(text)
            if n.hasPrefix("hello") || n.hasPrefix("hey") || n.hasPrefix("hi ") {
                lastReplyWasHindi = false
            } else if n.hasPrefix("namaste") || n.hasPrefix("oye")
                        || n.hasPrefix("suno") || n.hasPrefix("arre") {
                lastReplyWasHindi = true
            }
        }

        // While speaking: INSTANT barge-in (Jay: "won't shut up
        // until done" is unacceptable). Interrupt words are checked
        // BEFORE the echo filter and match anywhere in the partial,
        // so Jarvis stops mid-sentence, not at the end.
        // v0.9.0: "continue" while paused resumes instantly,
        // even as a single word (never treated as echo).
        if isSpeechPaused {
            let normalizedPaused = Self.normalize(text)
            let continuePhrases = ["continue", "aage bolo", "wahi se",
                                   "bolte raho", "resume"]
            if continuePhrases.contains(where: {
                normalizedPaused.contains($0)
            }), !isEchoOfSpeech(text) {
                resumeSpeaking()
                beginRecognition(reason: "resume — clean session")
                return
            }
        }
        // v0.9.1 HARD ECHO GATE: while Jarvis speaks and for
        // 900ms after, ALL mic input is ignored except a short
        // explicit interrupt ("ruko/chup/stop/mute"). Jarvis can
        // never hear itself, reply to itself, or loop.
        let inEchoGate = isSpeechActive
            || (echoGateUntil.map { Date() < $0 } ?? false)
        // v0.9.4 WAKE+COMMAND ONE BREATH: a command spoken over /
        // right after the short wake ack ("Jarvis do this for me")
        // must NEVER be eaten by the echo gate. If real command
        // words are present (wake + "yes sir" echo stripped, not
        // echo of our speech, no stop word), cut the ack and fall
        // through to normal awaiting-command handling below.
        var commandOverAck = false
        let ackRecent = lastWakeAckAt.map { Date().timeIntervalSince($0) < 2.5 } ?? false
        if inEchoGate, isSpeakingAck || ackRecent
            || (wakeAnnouncedThisUtterance && !isSpeechActive) {
            let candidate = commandCandidate(from: text)
            let candidateWords = Self.normalize(candidate)
                .split(separator: " ").map(String.init)
            let stopWords: Set<String> = ["ruko", "ruk", "chup",
                                          "stop", "mute", "wait"]
            if !candidateWords.isEmpty,
               Set(candidateWords).intersection(stopWords).isEmpty,
               !isEchoOfSpeech(candidate) {
                commandOverAck = true
                ackTask?.cancel()
                ackTask = nil
                if isSpeakingAck { stopSpeaking() }
                echoGateUntil = nil
                sessionPollutedByEcho = false
            }
        }
        if inEchoGate, !commandOverAck {
            let normalized = Self.normalize(text)
            let words = normalized.split(separator: " ").map(String.init)
            let interruptWords: Set<String> = ["ruko", "ruk", "chup",
                                               "stop", "mute", "wait"]
            let yesNo: Set<String> = ["haan", "han", "yes", "nahi",
                                      "nahin", "no", "confirm", "cancel"]
            // v0.9.3 STOP MUST ALWAYS WORK: stop/ruko/chup/mute
            // anywhere in the partial (incl. "Jarvis stop",
            // mis-heard extra words) stops instantly. Echo check
            // NEVER blocks stop — Jay shouting stop over news
            // must win over every gate.
            let hasInterrupt = !Set(words).intersection(interruptWords).isEmpty
            let isShortInterrupt = hasInterrupt
                || (words.count <= 3
                    && state.pendingConfirmation != nil
                    && !Set(words).intersection(yesNo).isEmpty
                    && !isEchoOfSpeech(text))
            if isShortInterrupt {
                if state.pendingConfirmation != nil,
                   !Set(words).intersection(yesNo).isEmpty,
                   Set(words).intersection(interruptWords).isEmpty {
                    // Confirmation answer over the prompt: stop
                    // speaking, route the answer normally.
                    stopSpeaking()
                    echoGateUntil = nil
                    scheduleSilenceFinalise(after: 0.6)
                    return
                }
                if words.contains("mute") {
                    setMuted(true)
                } else if isSpeechActive || isSpeechPaused {
                    // Hard stop: news/long reply dies NOW, queues
                    // cleared, nothing resumes by itself.
                    stopSpeaking()
                    echoGateUntil = nil
                    beginAwaitingWindow()
                    setStatus(.hearing)
                }
                silenceTask?.cancel()
                silenceTask = nil
                latestPartial = ""
                partialTranscript = ""
                beginRecognition(reason: "interrupt — clean session")
                return
            }
            sessionPollutedByEcho = true
            silenceTask?.cancel()
            silenceTask = nil
            return
        }

        if state.pendingConfirmation != nil {
            state.transcript = text
            setStatus(.confirming)
            scheduleSilenceFinalise(after: Self.endpointSilenceConfirmation)
            return
        }

        if awaitingCommand {
            let command = commandCandidate(from: text)
            // Show the accumulated command (held fragment + continuation).
            state.transcript = mergedWithHeldFragment(command)
            setStatus(.hearing)
            keepHUDOpen(seconds: 20)
            if !command.isEmpty {
                ackTask?.cancel()
                ackTask = nil
                // Jay is continuing a held fragment: its expiry must not
                // route the fragment alone mid-sentence.
                fragmentHoldTask?.cancel()
                fragmentHoldTask = nil
                scheduleSilenceFinalise(after: Self.endpointSilenceAwaiting)
            } else {
                // Bare wake repeated while awaiting: finalise re-acks.
                scheduleSilenceFinalise(after: 1.0)
            }
            return
        }

        if let wake = Self.detectWake(in: text, extraWakePhrase: state.settings.wakePhrase) {
            // INSTANT visual ack — no waiting for silence or final result.
            if !wakeAnnouncedThisUtterance {
                wakeAnnouncedThisUtterance = true
                lastWakeAt = Date()
                onWakeDetected?()
                onRequestShowHUD?()
            }
            keepHUDOpen(seconds: 20)
            setStatus(.hearing)
            if let command = wake.command, !command.isEmpty {
                // Wake + command in one breath: no spoken ack, route fast.
                ackTask?.cancel()
                ackTask = nil
                state.transcript = command
                scheduleSilenceFinalise(after: Self.endpointSilenceWakeCommand)
            } else {
                // Bare wake so far. Give Jay ~850ms to keep talking; if no
                // command words arrive, speak "Yes, sir?". v0.9.4: the
                // old 300ms ack fired before ASR partials delivered the
                // command words, then restarted recognition and ate them.
                state.transcript = text
                scheduleSpokenAck(after: 0.85)
            }
            return
        }

        if !continuousEnabled {
            // Push-to-talk session: anything said is the command.
            state.transcript = text
            setStatus(.hearing)
            scheduleSilenceFinalise(after: Self.endpointSilencePushToTalk)
        } else {
            // Ambient speech, not addressed to Jarvis: don't show it as a
            // command; finalise on silence only to reset the transcript.
            setStatus(.listening)
            scheduleSilenceFinalise(after: Self.endpointSilenceAmbient)
        }
    }

    private func scheduleSpokenAck(after seconds: Double) {
        guard ackTask == nil else { return }
        ackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.ackTask = nil
            // Still a bare wake (no command words arrived)? Ack now.
            guard self.desiredListening, !self.awaitingCommand,
                  self.state.pendingConfirmation == nil,
                  let wake = Self.detectWake(in: self.latestPartial,
                                             extraWakePhrase: self.state.settings.wakePhrase),
                  wake.command == nil || wake.command?.isEmpty == true
            else { return }
            self.fireWakeAck()
        }
    }

    /// Spoken "Yes, sir?" + clean session for the command. The engine/tap
    /// keep running, so Jay can talk over the ack tail (barge-in) and the
    /// command transcript starts clean (no "hello jarvis yes sir …").
    private func fireWakeAck(restartRecognition: Bool = false) {
        // v0.9.4: never re-ack the same bare wake (finalise of the
        // wake utterance used to ack a second time over the command).
        if let last = lastWakeAckAt, Date().timeIntervalSince(last) < 2.5,
           awaitingCommand {
            if restartRecognition, isListening {
                beginRecognition(reason: "bare wake finalised — clean command session")
            }
            return
        }
        lastWakeAckAt = Date()
        beginAwaitingWindow()
        lastWakeAt = Date()
        keepHUDOpen(seconds: 20)
        acknowledge()
        // v0.9.4 CRITICAL: do NOT restart recognition here when the
        // ack came from a partial — Jay may already be mid-command
        // ("Jarvis do this…") and restarting ate everything except
        // the tail. Same session keeps capturing; commandCandidate
        // strips wake + "yes sir" echo. Restart only when the wake
        // utterance already finalised (task ended, nothing in flight).
        if restartRecognition, isListening {
            beginRecognition(reason: "wake ack — clean command session")
        }
        setStatus(isSpeechActive ? .speaking : .hearing)
    }

    private func scheduleSilenceFinalise(after seconds: Double) {
        silenceTask?.cancel()
        let snapshot = latestPartial
        silenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            // Only finalise if nothing newer arrived meanwhile.
            guard self.desiredListening,
                  self.latestPartial == snapshot, !snapshot.isEmpty else { return }
            self.finalise(snapshot)
        }
    }

    // MARK: - Finalise & route

    private func finalise(_ rawUtterance: String) {
        silenceTask?.cancel()
        silenceTask = nil
        let utterance = rawUtterance.trimmingCharacters(in: .whitespacesAndNewlines)
        let wakeAlreadyAnnounced = wakeAnnouncedThisUtterance
        latestPartial = ""
        partialTranscript = ""
        wakeAnnouncedThisUtterance = false
        guard !utterance.isEmpty else {
            if desiredListening { beginRecognition(reason: "empty utterance") }
            return
        }
        lastHeardTranscript = utterance

        // v0.9.1: never route echo / speech-gate transcripts.
        let confirmAnswer = state.pendingConfirmation != nil
            && Self.normalize(utterance).split(separator: " ").count <= 3
        // v0.9.4: a real command finalising during/just after the
        // wake ack is Jay's, not echo — route it, never discard.
        let awaitingCandidate = awaitingCommand
            ? commandCandidate(from: utterance) : ""
        let commandOverAckFinal = !awaitingCandidate.isEmpty
            && !isEchoOfSpeech(awaitingCandidate)
        if !confirmAnswer, !commandOverAckFinal,
           isSpeechActive || (echoGateUntil.map { Date() < $0 } ?? false)
            || isEchoOfSpeech(utterance) {
            sessionPollutedByEcho = false
            state.transcript = ""
            if desiredListening {
                beginRecognition(reason: "echo discarded — clean session")
            }
            return
        }

        if state.pendingConfirmation != nil {
            routeOrHold(command: commandCandidate(from: utterance))
            return
        }

        if awaitingCommand {
            let command = commandCandidate(from: utterance)
            if command.isEmpty {
                // Bare wake again: ack again, keep waiting (any held
                // fragment is preserved for the continuation).
                ackTask?.cancel()
                ackTask = nil
                fireWakeAck(restartRecognition: true)
            } else {
                routeOrHold(command: command)
            }
            return
        }

        if continuousEnabled {
            guard let wake = Self.detectWake(in: utterance,
                                             extraWakePhrase: state.settings.wakePhrase) else {
                // Not addressed to us: discard quietly, keep listening.
                state.transcript = ""
                setStatus(.listening)
                beginRecognition(reason: "ambient speech discarded")
                return
            }
            if let command = wake.command, !command.isEmpty {
                routeOrHold(command: command)
            } else {
                ackTask?.cancel()
                ackTask = nil
                if !wakeAlreadyAnnounced {
                    onWakeDetected?()
                    onRequestShowHUD?()
                }
                fireWakeAck(restartRecognition: true)
            }
            return
        }

        // Push-to-talk: strip wake if present, bare wake acks + waits.
        if let wake = Self.detectWake(in: utterance,
                                      extraWakePhrase: state.settings.wakePhrase),
           wake.command == nil || wake.command?.isEmpty == true {
            fireWakeAck(restartRecognition: true)
            return
        }
        routeOrHold(command: commandCandidate(from: utterance))
    }

    // MARK: - Fragment hold/merge (v0.6.0 endpointing)
    //
    // A fragment is never routed alone: it is held and merged with the
    // next utterance inside the merge window ("Can my MacBook…" +
    // "Useless data" -> one health-scan command). Only when the hold
    // expires with no continuation is it routed alone, where the
    // router's fuzzy engine / clarifying guess handles it — never a
    // repeated canned apology. Single-word stop/help/mute/yes/no and
    // complete two-word verb commands ("chrome kholo") route instantly.

    private func routeOrHold(command: String) {
        let merged = mergedWithHeldFragment(command)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !merged.isEmpty else { return }
        if Self.isEndPhrase(merged) {
            clearHeldFragment()
            route(command: merged)
            return
        }
        if Self.isFragment(merged) {
            heldFragment = merged
            heldFragmentAt = Date()
            beginAwaitingWindow()
            state.transcript = merged
            setStatus(.hearing)
            keepHUDOpen(seconds: 20)
            state.addLog(speaker: "SYSTEM",
                         text: "Voice: holding fragment \"\(merged)\" for continuation (merge window \(Int(Self.fragmentMergeWindowSeconds))s).")
            scheduleFragmentExpiry()
            if desiredListening, isListening {
                beginRecognition(reason: "fragment held — clean session for continuation")
            }
            return
        }
        clearHeldFragment()
        route(command: merged)
    }

    private func mergedWithHeldFragment(_ command: String) -> String {
        guard let held = heldFragment, !held.isEmpty else { return command }
        if let at = heldFragmentAt,
           Date().timeIntervalSince(at) > Self.fragmentMergeWindowSeconds {
            // Stale fragment: do not contaminate an unrelated command.
            clearHeldFragment()
            return command
        }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return held }
        if Self.normalize(trimmed).hasPrefix(Self.normalize(held)) {
            return trimmed
        }
        return held + " " + trimmed
    }

    private func clearHeldFragment() {
        heldFragment = nil
        heldFragmentAt = nil
        fragmentHoldTask?.cancel()
        fragmentHoldTask = nil
    }

    private func scheduleFragmentExpiry() {
        fragmentHoldTask?.cancel()
        fragmentHoldTask = Task { [weak self] in
            try? await Task.sleep(
                nanoseconds: UInt64(Self.fragmentHoldSeconds * 1_000_000_000))
            guard let self, !Task.isCancelled,
                  let held = self.heldFragment else { return }
            self.heldFragment = nil
            self.heldFragmentAt = nil
            self.fragmentHoldTask = nil
            guard self.desiredListening else { return }
            // v0.9.1: stale fragments expire SILENTLY, never
            // routed alone as a command.
            self.state.addLog(speaker: "SYSTEM",
                              text: "Voice: fragment expired silently: \"\(held)\"")
            if self.state.transcript == held { self.state.transcript = "" }
        }
    }

    /// Fragment test, mirrored in the Python simulation. <3 words with
    /// no action verb, a trailing incomplete word ("scan my…"), or a
    /// short modal start with no main verb ("can my MacBook") counts.
    static func isFragment(_ command: String) -> Bool {
        let words = normalize(command).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return true }
        let joined = words.joined(separator: " ")
        let singleWordCommands: Set<String> = [
            "stop", "help", "mute", "unmute", "yes", "no", "haan", "nahi",
            "nahin", "chup", "ruko", "bas", "cancel", "confirm", "ok",
            "okay", "suno",
            // File-candidate picks must route instantly, never be
            // held as fragments ("dusra wala", "2").
            "pehla", "dusra", "doosra", "teesra", "chautha", "paanchwa",
            "pehla wala", "dusra wala", "doosra wala", "teesra wala",
            "chautha wala", "paanchwa wala", "last wala", "aakhri wala",
            "first", "second", "third", "fourth", "fifth"
        ]
        if singleWordCommands.contains(joined) { return false }
        if words.count == 1, Int(words[0]) != nil { return false }
        let actionVerbs: Set<String> = [
            "kholo", "batao", "karo", "lo", "band", "chalu", "open",
            "close", "scan", "clean", "saaf", "chalao", "dikhao",
            "sunao", "likho", "banao", "check", "delete", "dilit",
            "hatao", "edit", "remove", "do", "play", "search",
            "verify", "find", "tell", "show", "make", "write",
            "dhundho", "dhoondho", "khojo"
        ]
        let tailIncomplete: Set<String> = [
            "my", "the", "a", "an", "for", "to", "of", "ka", "ki", "ke",
            "ko", "mein", "me", "par", "pe", "aur", "and", "with",
            "mera", "meri", "mere", "se"
        ]
        if let last = words.last, tailIncomplete.contains(last) {
            // v0.9.4: "...do that for me" is a COMPLETE command —
            // a trailing "me/for" on a longer utterance with an
            // action verb must not be held as a fragment and lost.
            let hardTail: Set<String> = ["my", "the", "a", "an", "ka",
                                         "ki", "ke", "ko", "aur", "and"]
            if hardTail.contains(last) { return true }
            if words.count <= 3 { return true }
            if Set(words).intersection(actionVerbs).isEmpty { return true }
        }
        if let first = words.first, first == "can" || first == "could",
           words.count <= 4,
           Set(words).intersection(actionVerbs).isEmpty {
            return true
        }
        if words.count < 3 {
            if words.count == 2,
               !Set(words).intersection(actionVerbs).isEmpty {
                return false
            }
            return true
        }
        return false
    }

    /// Opens (or refreshes) the 9.5s command/follow-up window with a
    /// precise expiry, instead of relying on the 2s watchdog tick.
    private func beginAwaitingWindow() {
        awaitingCommand = true
        inConversation = true
        awaitingSince = Date()
        // Session stays open for follow-ups, refreshed by every
        // command; 60s of true idle drops back to wake-only
        // (visual pill: IN CONVERSATION -> WAITING FOR JARVIS).
        scheduleAwaitingExpiry(after: 60)  // v0.9.9 idle timeout: session never listens forever
    }

    /// Ends the conversation session: back to WAITING FOR JARVIS.
    func endConversation(announce: Bool = true) {
        inConversation = false
        awaitingCommand = false
        awaitingSince = nil
        awaitingExpiryTask?.cancel()
        awaitingExpiryTask = nil
        clearHeldFragment()
        if desiredListening { setStatus(.listening) }
        state.addLog(speaker: "SYSTEM",
                     text: "Voice: conversation ended — waiting for \"Jarvis\" again. Ambient speech ignored.")
        if announce {
            speak("Theek hai, sir. Jab zaroorat ho, Jarvis boliye.")
        }
    }

    /// End phrases (Hinglish + English), matched on the whole
    /// normalised utterance or as its tail.
    static func isEndPhrase(_ text: String) -> Bool {
        let n = normalize(text)
        let phrases = ["thats it", "that is it", "bas abhi ke liye itna hi",
                       "abhi ke liye itna hi", "okay bas", "ok bas",
                       "bas itna hi", "itna hi", "so jao", "chup karo",
                       "end", "conversation end", "baat khatam",
                       "khatam karo", "done jarvis", "thank you jarvis",
                       "thanks jarvis", "shukriya jarvis"]
        return phrases.contains { n == $0 || n.hasSuffix(" " + $0) }
    }

    private func scheduleAwaitingExpiry(after seconds: Double) {
        awaitingExpiryTask?.cancel()
        awaitingExpiryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled, self.awaitingCommand else {
                return
            }
            // Mid-speech, speaking a reply, or awaiting yes/no: wait more.
            if !self.latestPartial.isEmpty || self.isSpeechActive
                || self.state.pendingConfirmation != nil
                || self.heldFragment != nil {
                self.scheduleAwaitingExpiry(after: 2.0)
                return
            }
            self.awaitingCommand = false
            self.inConversation = false
            self.awaitingSince = nil
            self.awaitingExpiryTask = nil
            if self.continuousEnabled, self.desiredListening {
                self.setStatus(.listening)
            } else if self.desiredListening {
                // Push-to-talk follow-up window over: stop, HUD may close.
                self.stopListening()
            }
        }
    }

    /// Strips wake/greeting and any echo prefix ("yes sir …") from a
    /// command candidate spoken while/after Jarvis was talking.
    private func commandCandidate(from text: String) -> String {
        var candidate = text
        if let wake = Self.detectWake(in: text, extraWakePhrase: state.settings.wakePhrase) {
            guard let command = wake.command, !command.isEmpty else { return "" }
            candidate = command
        }
        candidate = stripEchoPrefix(candidate)
        return candidate.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?"))
    }

    private func route(command: String) {
        ackTask?.cancel()
        ackTask = nil
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            if desiredListening {
                beginRecognition(reason: "empty command — clean session")
            }
            return
        }
        if Self.isEndPhrase(trimmed) {
            state.transcript = trimmed
            endConversation()
            if desiredListening {
                beginRecognition(reason: "conversation ended — wake-only")
            }
            return
        }
        // A fresh command means the next reply always speaks, even if
        // its text matches the previous reply (dedupe never silences
        // the first/only reply to a command).
        commandRoutedSinceReply = true
        lastCommandAt = Date()
        // v0.9.1: a fresh command clears any stuck paused state
        // and the resume offer (offered once total, then forgotten).
        if isSpeechPaused {
            isSpeechPaused = false
            pausedSentences = []
            pausedSayProcess = false
            offerResumeAfterReply = false
            resumeOfferMade = true
            if synthesizer.isPaused {
                synthesizer.stopSpeaking(at: .immediate)
            }
            if let process = sayProcess, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                sayProcess = nil
            }
            speechQueue.removeAll()
            sayQueue.removeAll()
        }
        state.transcript = trimmed
        setStatus(.thinking)
        state.assistantState = .thinking
        keepHUDOpen(seconds: 30)
        onCommandRouted?(trimmed)
        onRequestShowHUD?()

        // Fast path vs brain path: common commands route instantly and the
        // router speaks its confirmation; slow/brain-sounding tasks get an
        // instant spoken ack first so Jay never stares at "PROCESSING".
        if Self.looksLikeSlowTask(trimmed) {
            speakAck(Self.isHinglish(trimmed)
                ? "Bilkul, sir. Kar raha hoon."
                : "Right away, sir. Working on it.", interruptible: false)
        }
        router.handle(transcript: trimmed)
        // v0.9.0 human filler: only if still processing after
        // 1.2s and not already speaking — never before instant
        // commands, never over a reply.
        let fillerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, !Task.isCancelled,
                  self.status == .thinking, !self.isSpeechActive,
                  !self.isMuted else { return }
            // Filler speaks the locked ack voice's language, so
            // ack -> filler -> reply is one voice throughout.
            let hindi = self.ackVoicePlan?.isHindi
                ?? self.lastReplyWasHindi
            let fillers = hindi
                ? ["Ek second, sir…", "Sochne dijiye, sir…",
                   "Bas ek pal, sir…"]
                : ["One second, sir…", "Let me think, sir…",
                   "Just a moment, sir…"]
            self.speakAck(fillers.randomElement() ?? fillers[0],
                          forceHindi: hindi)
        }
        _ = fillerTask

        // Router may have stopped listening ("chup") — respect that.
        guard desiredListening else {
            if isSpeechActive { setStatus(.speaking) }
            return
        }
        // Follow-up window: next utterance is taken as a command without
        // the wake word (confirmation yes/no, or a natural follow-up).
        // The window is 9.5s (precise expiry task; watchdog is backstop);
        // in push-to-talk it then stops, in continuous it drops back to
        // wake-word mode. The HUD stays open throughout.
        beginAwaitingWindow()
        if state.pendingConfirmation != nil {
            setStatus(isSpeechActive ? .speaking : .confirming)
        } else if isSpeechActive {
            setStatus(.speaking)
        } else {
            setStatus(.hearing)
        }
        // Clean session immediately (engine keeps running): barge-in and
        // follow-ups start from an empty transcript even during the reply.
        beginRecognition(reason: "command routed — clean session")
    }

    private static func looksLikeSlowTask(_ command: String) -> Bool {
        let cmd = command.lowercased()
        let markers = ["likho", "script", "kahani", "story banao", "essay",
                       "research", "explain", "samjhao", "detail mein",
                       "kyun", "why ", "plan banao", "analyse", "analyze",
                       "review karo", "soch ke", "brain se", "idea do",
                       "caption likho", "rap likho", "shayari"]
        return markers.contains { cmd.contains($0) }
    }

    private static func isHinglish(_ command: String) -> Bool {
        let cmd = command.lowercased()
        let markers = ["kholo", "karo", "band", "batao", "kitna", "likho",
                       "chalu", "haan", "nahi", "bhai", "suno"]
        return markers.contains { cmd.contains($0) }
    }

    // MARK: - Fuzzy wake detection

    private static let wakeNames: Set<String> = [
        "jarvis", "jarves", "jarwis", "jarvish", "jervis", "jaarvis",
        "jarvisji", "jarvi", "जार्विस", "जारविस"
    ]
    private static let greetings: Set<String> = [
        "hello", "hey", "hi", "ok", "okay", "oye", "arre", "arey", "yo",
        "suno", "sun", "namaste", "hlo", "helo"
    ]
    private static let commandFillers: Set<String> = [
        "suno", "sun", "bhai", "please", "zara", "ji", "sir", "yaar"
    ]

    /// Detects the wake word anywhere sensible in a (partial) transcript.
    /// Returns nil if not addressed to Jarvis; WakeMatch(command: nil) for
    /// a bare wake; otherwise the command with wake/greeting stripped.
    /// Handles "hello Jarvis", "oye Jarvis suno, Chrome kholo", bare
    /// "Jarvis", "Chrome kholo Jarvis", and recogniser mis-hearings within
    /// edit distance 1 of jarvis/ultron. "Jarvis mode/theme" is returned
    /// as a full command so the router's theme switch still works.
    static func detectWake(in transcript: String, extraWakePhrase: String) -> WakeMatch? {
        let words = transcript.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return nil }
        let normalized = words.map { normalizeToken($0) }

        var names = wakeNames
        let extraTokens = extraWakePhrase.split(whereSeparator: { $0.isWhitespace })
            .map { normalizeToken(String($0)) }
            .filter { !$0.isEmpty }
        if extraTokens.count == 1 {
            names.insert(extraTokens[0])
        }

        // Multi-word custom wake phrase: sequence match.
        if extraTokens.count > 1, normalized.count >= extraTokens.count {
            for start in 0...(normalized.count - extraTokens.count) {
                if Array(normalized[start..<(start + extraTokens.count)]) == extraTokens {
                    let rest = Array(words[(start + extraTokens.count)...])
                    return WakeMatch(command: cleanedCommand(rest))
                }
            }
        }

        guard let wakeIndex = normalized.firstIndex(where: { isWakeToken($0, names: names) })
        else { return nil }

        let afterWords = Array(words[(wakeIndex + 1)...])
        let afterNormalized = Array(normalized[(wakeIndex + 1)...])
        if let first = afterNormalized.first, first == "mode" || first == "theme" {
            return WakeMatch(command: transcript.trimmingCharacters(in: .whitespaces))
        }
        if let command = cleanedCommand(afterWords) {
            return WakeMatch(command: command)
        }
        // Nothing after the wake word: command may be before it
        // ("Chrome kholo Jarvis"), greetings before it mean bare wake.
        let beforeWords = Array(words[..<wakeIndex])
        let beforeNormalized = Array(normalized[..<wakeIndex])
        let meaningfulBefore = zip(beforeWords, beforeNormalized)
            .filter { !greetings.contains($0.1) && !commandFillers.contains($0.1) }
            .map { $0.0 }
        if meaningfulBefore.count >= 2 {
            return WakeMatch(command: meaningfulBefore.joined(separator: " "))
        }
        return WakeMatch(command: nil)
    }

    /// Joins command words, dropping leading filler ("suno/bhai/please…").
    /// Returns nil when nothing meaningful remains (bare wake).
    private static func cleanedCommand(_ words: [String]) -> String? {
        var rest = words
        while let first = rest.first, commandFillers.contains(normalizeToken(first)) {
            rest.removeFirst()
        }
        let joined = rest.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?"))
        return joined.isEmpty ? nil : joined
    }

    private static func isWakeToken(_ token: String, names: Set<String>) -> Bool {
        if names.contains(token) { return true }
        guard token.count >= 5, token.count <= 8,
              token.first == "j" else { return false }
        return editDistance(token, "jarvis") <= 1
    }

    static func normalize(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace })
            .map { normalizeToken(String($0)) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func normalizeToken(_ token: String) -> String {
        var result = token.lowercased()
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?\"'()[]{}।"))
        result = result.replacingOccurrences(of: ".", with: "")
        result = result.replacingOccurrences(of: "'", with: "")
        // Fold accents for Latin tokens only (keeps Devanagari intact).
        if result.allSatisfy({ $0.isASCII }) {
            result = result.folding(options: .diacriticInsensitive, locale: nil)
        }
        return result
    }

    private static func editDistance(_ a: String, _ b: String) -> Int {
        let aChars = Array(a)
        let bChars = Array(b)
        if abs(aChars.count - bChars.count) > 1 { return 2 }
        var previous = Array(0...bChars.count)
        var current = [Int](repeating: 0, count: bChars.count + 1)
        for i in 1...max(aChars.count, 1) where i <= aChars.count {
            current[0] = i
            for j in 1...max(bChars.count, 1) where j <= bChars.count {
                let cost = aChars[i - 1] == bChars[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[bChars.count]
    }

    // MARK: - Echo filter (don't transcribe our own TTS)

    private func isEchoOfSpeech(_ text: String) -> Bool {
        let heard = Self.normalize(text)
        guard !heard.isEmpty else { return true }
        let heardTokens = heard.split(separator: " ").map(String.init)
        // Compare against everything spoken in the last 20s,
        // not just the current sentence.
        let cutoff = Date().addingTimeInterval(-20)
        var spokenTexts = recentSpoken.filter { $0.at > cutoff }.map(\.text)
        if !speakingText.isEmpty { spokenTexts.append(speakingText) }
        for spokenRaw in spokenTexts {
            let spoken = Self.normalize(spokenRaw)
            guard !spoken.isEmpty else { continue }
            if spoken == heard || spoken.contains(heard)
                || heard.contains(spoken) { return true }
            let spokenTokens = spoken.split(separator: " ").map(String.init)
            let spokenSet = Set(spokenTokens)
            let overlap = heardTokens.filter { spokenSet.contains($0) }.count
            if heardTokens.count >= 2,
               Double(overlap) / Double(heardTokens.count) > 0.5 {
                return true
            }
            // Any shared 3-word sequence = echo.
            if heardTokens.count >= 3, spokenTokens.count >= 3 {
                let spokenTriples = Set((0...(spokenTokens.count - 3)).map {
                    spokenTokens[$0...($0 + 2)].joined(separator: " ")
                })
                for i in 0...(heardTokens.count - 3) {
                    if spokenTriples.contains(
                        heardTokens[i...(i + 2)].joined(separator: " ")) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private func recordSpoken(_ text: String) {
        recentSpoken.append((text: text, at: Date()))
        let cutoff = Date().addingTimeInterval(-30)
        recentSpoken.removeAll { $0.at < cutoff }
        if recentSpoken.count > 12 {
            recentSpoken.removeFirst(recentSpoken.count - 12)
        }
    }

    private func stripEchoPrefix(_ candidate: String) -> String {
        let spoken = Self.normalize(speakingText)
        guard !spoken.isEmpty else { return candidate }
        let normalizedCandidate = Self.normalize(candidate)
        guard normalizedCandidate.hasPrefix(spoken + " ") else { return candidate }
        let dropCount = spoken.split(separator: " ").count
        let words = candidate.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard words.count > dropCount else { return candidate }
        return words.dropFirst(dropCount).joined(separator: " ")
    }

    // MARK: - Text to speech
    //
    // Jay's rule: default EVERY reply is typed in the conversation AND
    // spoken. Only explicit mute makes replies text-only (listening
    // stays on). speak()/speakAck() always state.reply() first (typed),
    // then enqueue TTS unless muted. Dedupe suppresses only an identical
    // repeat within 6s with no new command in between — the first reply
    // to any command always speaks exactly once.

    /// Speaks `text` and logs it as the reply (single entry point the
    /// router uses, unchanged). Interrupts a short ack automatically;
    /// queues behind a longer reply unless interrupt=true.
    func speak(_ text: String) {
        speak(text, interrupt: isSpeakingAck && ackInterruptible)
    }

    func speak(_ text: String, interrupt: Bool,
               inheritedPlan: SpeechVoicePlan? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if streamingActive { finishStreaming(logPartial: true) }
        // Typed reply always, even when muted or speech-deduped.
        state.reply(trimmed, announce: false)
        guard !isMuted else {
            recordSpeakAttempt(text: trimmed, engine: "muted (text-only)",
                               result: "Not spoken — explicit mute is ON this session. Bolo \"unmute\" ya Cmd+Option+M.")
            return
        }
        // v0.9.1: identical consecutive reply is NEVER re-spoken.
        if trimmed == lastSpokenReply, !lastSpokenReply.isEmpty {
            recordSpeakAttempt(text: trimmed, engine: "deduped",
                               result: "Identical consecutive reply not re-spoken (typed above).")
            return
        }
        recordSpoken(trimmed)
        // v0.9.2: lock ONE voice for the whole reply before anything
        // is interrupted — dominant language of the full text, or
        // the voice the ack/filler already locked for this reply.
        let plan = planForReply(trimmed, inherited: inheritedPlan)
        flushPausedForNewReply()
        if interrupt, isSpeechActive, !isSpeechPaused {
            interruptCurrentSpeech()
        }
        lastSpokenReply = trimmed
        lastSpokenReplyAt = Date()
        commandRoutedSinceReply = false
        enqueueUtterance(trimmed, isAck: false, plan: plan)
    }

    /// Speaks a reply that AppState.reply already typed/logged (health
    /// summaries, studio completions). Respects mute; very long text is
    /// spoken as its first sentence plus a pointer to the typed reply.
    func speakLoggedReply(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !isMuted else {
            recordSpeakAttempt(text: trimmed, engine: "muted (text-only)",
                               result: "Not spoken — explicit mute is ON this session.")
            return
        }
        var spoken = trimmed
        if trimmed.count > 420 {
            let first = trimmed.split(separator: ".", maxSplits: 1).first.map(String.init) ?? trimmed
            spoken = first + ". Poori detail screen par hai, sir."
        }
        if spoken == lastSpokenReply, !lastSpokenReply.isEmpty { return }
        recordSpoken(spoken)
        let plan = planForReply(spoken, inherited: nil)
        lastSpokenReply = spoken
        lastSpokenReplyAt = Date()
        commandRoutedSinceReply = false
        enqueueUtterance(spoken, isAck: false, plan: plan)
    }

    /// Instant acknowledgement ("Yes, sir?" / "Right away, sir").
    /// Typed like any reply, spoken unless muted; barging in over it is
    /// always allowed. Acks are exempt from dedupe.
    func acknowledge(_ line: String? = nil) {
        // v0.9.2: default ack matches the last reply's language so
        // ack -> reply stays in one voice (no male/female flip).
        let fallback = ackHindi ? "Ji, sir?" : "Yes, sir?"
        speakAck(line ?? fallback,
                 forceHindi: line == nil
                     ? ackHindi
                     : nil)
    }

    private func speakAck(_ text: String, interruptible: Bool = true,
                          forceHindi: Bool? = nil) {
        state.reply(text, announce: false)
        guard !isMuted else {
            recordSpeakAttempt(text: text, engine: "muted (text-only)",
                               result: "Ack not spoken — explicit mute is ON this session.")
            return
        }
        // v0.9.2: the ack LOCKS the voice for itself, any filler,
        // and the reply that follows — one voice end to end.
        let plan = planForAck(text, forceHindi: forceHindi)
        flushPausedForNewReply()
        if isSpeechActive, !isSpeakingAck, !isSpeechPaused {
            interruptCurrentSpeech()
        }
        enqueueUtterance(text, isAck: true,
                         ackInterruptible: interruptible, plan: plan)
    }

    /// Diagnostics bookkeeping for every speak attempt, including
    /// muted/deduped ones, so Voice Diagnostics always explains
    /// why the last reply was or was not heard.
    private func recordSpeakAttempt(text: String, engine: String,
                                    result: String) {
        lastSpeakAttemptAt = Date()
        lastSpeakText = text
        lastSpeakEngine = engine
        lastSpeakResult = result
    }

    /// Kills whichever engine is talking (synthesizer and/or the
    /// say fallback) and clears both queues. Used by interrupt,
    /// barge-in, mute and stop.
    private func interruptCurrentSpeech() {
        didStartWatchdogTask?.cancel()
        didStartWatchdogTask = nil
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        if let process = sayProcess, process.isRunning {
            // A SIGSTOP-paused say ignores SIGTERM: kill it outright.
            if pausedSayProcess {
                kill(process.processIdentifier, SIGKILL)
            } else {
                process.terminate()
            }
        }
        pausedSayProcess = false
        sayProcess = nil
        currentSaySpeech = nil
        sayQueue.removeAll()
        speechQueue.removeAll()
    }

    /// Stops TTS immediately (barge-in / "stop" / mute). Listening
    /// continues; typed replies are unaffected.
    func stopSpeaking() {
        if streamingActive { finishStreaming(logPartial: true) }
        isSpeechPaused = false
        pausedSentences = []
        pausedSayProcess = false
        offerResumeAfterReply = false
        interruptCurrentSpeech()
        isSpeakingAck = false
        isSpeaking = false
        speakingText = ""
        if desiredListening {
            setStatus(awaitingCommand ? .hearing : .listening)
        }
    }

    /// v0.9.0 interrupt = PAUSE, not destroy. Native pauseSpeaking
    /// freezes at the word boundary; continueSpeaking resumes from
    /// the exact point. Queue snapshot is the fallback if the
    /// synthesizer was flushed meanwhile.
    func pauseSpeakingForInterrupt() {
        guard isSpeechActive, !isSpeechPaused else { return }
        pausedSentences = speechQueue + sayQueue
        pausedVoicePlan = currentlySpeakingPlan()
        didStartWatchdogTask?.cancel()
        didStartWatchdogTask = nil
        if synthesizer.isSpeaking {
            synthesizer.pauseSpeaking(at: .word)
        }
        if let process = sayProcess, process.isRunning {
            kill(process.processIdentifier, SIGSTOP)
            pausedSayProcess = true
        }
        isSpeechPaused = true
        isSpeaking = false
        isSpeakingAck = false
        if desiredListening {
            setStatus(awaitingCommand ? .hearing : .listening)
        }
        state.addLog(speaker: "SYSTEM",
                     text: "Voice: paused mid-reply — bolo \"continue\" ya \"aage bolo\", wahi se shuru karunga.")
    }

    /// "continue / aage bolo" — resume exact point. Returns false
    /// when nothing is paused.
    @discardableResult
    func resumeSpeaking() -> Bool {
        guard isSpeechPaused else { return false }
        isSpeechPaused = false
        offerResumeAfterReply = false
        if synthesizer.isPaused {
            synthesizer.continueSpeaking()
            isSpeaking = true
            setStatus(.speaking)
            return true
        }
        if pausedSayProcess, let process = sayProcess, process.isRunning {
            kill(process.processIdentifier, SIGCONT)
            pausedSayProcess = false
            isSpeaking = true
            setStatus(.speaking)
            return true
        }
        // Synthesizer flushed (mute/new reply): re-speak held
        // sentences from where we stopped, not from the start.
        let held = pausedSentences
        pausedSentences = []
        speechQueue.removeAll()
        sayQueue.removeAll()
        guard !held.isEmpty else { return false }
        for item in held {
            // Same locked plan as before the pause — resume can
            // never flip voice. Text is already normalised, so it
            // is queued as-is without re-splitting/re-picking.
            enqueueUtterance(item.text, isAck: item.isAck,
                             chunked: true, plan: item.plan,
                             alreadyNormalised: true)
        }
        return true
    }

    var hasPausedSpeech: Bool { isSpeechPaused }

    /// New reply while paused: flush the frozen queue so the new
    /// reply can speak now; pausedSentences snapshot keeps the old
    /// point for "continue" afterwards.
    private func flushPausedForNewReply() {
        guard isSpeechPaused else { return }
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        if pausedSayProcess, let process = sayProcess {
            kill(process.processIdentifier, SIGKILL)
            sayProcess = nil
            currentSaySpeech = nil
            pausedSayProcess = false
        }
        speechQueue.removeAll()
        sayQueue.removeAll()
    }

    // MARK: - v0.9.2 locked voice plan (one voice per reply)

    /// Dominant language of the WHOLE reply: each sentence votes
    /// with its word count, so a Hinglish reply containing one
    /// English sentence (or vice versa) still gets ONE voice.
    static func dominantIsHindi(_ text: String) -> Bool {
        var hindiWords = 0
        var englishWords = 0
        for sentence in speechSentences(text) {
            let words = sentence.split(whereSeparator: { $0.isWhitespace }).count
            if isHinglishText(sentence) {
                hindiWords += max(words, 1)
            } else {
                englishWords += max(words, 1)
            }
        }
        if hindiWords == englishWords {
            return isHinglishText(text)
        }
        return hindiWords > englishWords
    }

    /// Creates the locked plan for a reply. Settings voice picks
    /// are respected: Hindi plan -> Settings Hindi voice (auto
    /// Lekha), English plan -> Settings English voice (auto
    /// Daniel). Base rate/pitch are fixed for the whole reply.
    private func makeVoicePlan(isHindi: Bool) -> SpeechVoicePlan {
        // v0.9.3 ONE CONSTANT VOICE ALWAYS: Daniel (Settings
        // voice) for English AND Hindi/Hinglish. Never female/
        // male switching. Hinglish stays Roman so Daniel reads
        // it acceptably; Devanagari is romanised in normalise.
        _ = isHindi
        let voice = pickVoice()
        let mult = Float(min(1.6, max(0.6,
            state.settings.speechRateMultiplier)))
        let baseRate: Float
        let basePitch: Float
        baseRate = min(0.75, 0.54 * mult)  // normal, not slow
        basePitch = 0.95
        let plan = SpeechVoicePlan(
            id: nextVoicePlanID, voice: voice, isHindi: isHindi,
            baseRate: baseRate, basePitch: basePitch,
            sayRate: Int((baseRate / 0.54 * 190).rounded()))
        nextVoicePlanID += 1
        lastReplyWasHindi = isHindi
        selectedVoiceName = plan.label
        return plan
    }

    /// Plan currently audible/queued, if any.
    private func currentlySpeakingPlan() -> SpeechVoicePlan? {
        if let currentSaySpeech { return currentSaySpeech.plan }
        if let head = speechQueue.first, !head.isPrewarm {
            return head.plan
        }
        if let head = sayQueue.first { return head.plan }
        return nil
    }

    /// Ack/filler plan: reuse the voice already speaking, else the
    /// plan a previous ack locked for this reply, else lock a new
    /// plan from the ack's language. The lock is kept so the reply
    /// that follows inherits the SAME voice.
    private func planForAck(_ text: String,
                            forceHindi: Bool? = nil) -> SpeechVoicePlan {
        let plan: SpeechVoicePlan
        if let speaking = currentlySpeakingPlan() {
            plan = speaking
        } else if let locked = ackVoicePlan,
                  let expiry = ackVoicePlanExpiresAt, expiry > Date() {
            plan = locked
        } else {
            plan = makeVoicePlan(
                isHindi: forceHindi ?? Self.dominantIsHindi(text))
        }
        ackVoicePlan = plan
        ackVoicePlanExpiresAt = Date().addingTimeInterval(30)
        return plan
    }

    /// Reply plan: explicit inheritance (resume offer) wins, then
    /// the ack/filler lock for this reply, else a fresh plan from
    /// the dominant language of the whole reply text.
    private func planForReply(_ text: String,
                              inherited: SpeechVoicePlan?)
        -> SpeechVoicePlan {
        if let inherited {
            lastReplyWasHindi = inherited.isHindi
            return inherited
        }
        if let locked = ackVoicePlan,
           let expiry = ackVoicePlanExpiresAt, expiry > Date() {
            ackVoicePlan = nil
            ackVoicePlanExpiresAt = nil
            lastReplyWasHindi = locked.isHindi
            return locked
        }
        ackVoicePlan = nil
        ackVoicePlanExpiresAt = nil
        return makeVoicePlan(isHindi: Self.dominantIsHindi(text))
    }

    private func enqueueUtterance(_ text: String, isAck: Bool,
                                  ackInterruptible: Bool = true,
                                  retried: Bool = false,
                                  bypassMute: Bool = false,
                                  chunked: Bool = false,
                                  plan: SpeechVoicePlan,
                                  emphasis: Bool = false,
                                  alreadyNormalised: Bool = false) {
        // v0.9.0 emphasis: split a sentence around its key word
        // (number, negation, quoted term) into before/KEY/after
        // utterances. v0.9.2: every fragment carries the SAME
        // locked plan — emphasis can never flip the voice.
        if chunked, !isAck, !alreadyNormalised,
           let parts = Self.emphasisSplit(text) {
            enqueueUtterance(parts.before, isAck: isAck,
                             ackInterruptible: ackInterruptible,
                             retried: retried,
                             bypassMute: bypassMute, chunked: true,
                             plan: plan)
            enqueueUtterance(parts.key, isAck: isAck,
                             ackInterruptible: ackInterruptible,
                             retried: retried,
                             bypassMute: bypassMute, chunked: true,
                             plan: plan, emphasis: true)
            if !parts.after.isEmpty {
                enqueueUtterance(parts.after, isAck: isAck,
                                 ackInterruptible: ackInterruptible,
                                 retried: retried,
                                 bypassMute: bypassMute, chunked: true,
                                 plan: plan)
            }
            return
        }
        // v0.8.0 clarity: speak sentence by sentence with pauses,
        // never one merged rush. Strict queue = no overlap ever.
        // Sentences are NOT re-classified: the plan was locked from
        // the dominant language of the whole reply.
        if !chunked {
            let sentences = Self.speechSentences(text)
            if sentences.count > 1 {
                for sentence in sentences {
                    enqueueUtterance(sentence, isAck: isAck,
                                     ackInterruptible: ackInterruptible,
                                     retried: retried,
                                     bypassMute: bypassMute, chunked: true,
                                     plan: plan)
                }
                return
            }
        }
        let text = alreadyNormalised ? text
            : Self.normaliseForSpeech(
                text, transliterate: plan.transliterateHinglish)
        // Central mute gate: no TTS path (ack, reply, streaming chunk)
        // can speak while muted, except the explicit audible self-test.
        guard !isMuted || bypassMute else {
            recordSpeakAttempt(text: text, engine: "muted (text-only)",
                               result: "Not spoken — explicit mute is ON this session.")
            return
        }
        // While the say fallback is talking/queued, stay on it:
        // speaking through the synthesizer now would talk over it.
        // The queued item keeps its locked plan, and the fallback
        // speaks it in exactly that voice.
        if sayProcess != nil || !sayQueue.isEmpty {
            isSpeakingAck = isAck
            self.ackInterruptible = ackInterruptible
            isSpeaking = true
            keepHUDOpen(seconds: 30)
            setStatus(.speaking)
            sayQueue.append(QueuedSpeech(
                text: text, enqueuedAt: Date(), startedAt: nil,
                isAck: isAck, isPrewarm: false, retried: retried,
                bypassMute: bypassMute, plan: plan))
            recordSpeakAttempt(
                text: text, engine: "/usr/bin/say (queued, \(plan.label))",
                result: "Queued behind say fallback (position \(sayQueue.count)).")
            if sayProcess == nil { speakNextFromSayQueue() }
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        // Locked voice for the whole reply. Never re-picked here,
        // never nil-swapped to the system default (Samantha) —
        // plan.voice is nil only when no voice exists at all.
        utterance.voice = plan.voice
        // v0.9.2 consistent delivery: fixed base rate/pitch from
        // the plan, deterministic sentence-type prosody on top.
        // No random jitter — that read as inconsistent speech.
        let profile = Self.prosodyProfile(for: text)
        let emphasisRate: Float = emphasis ? 0.94 : 1.0
        let emphasisPitch: Float = emphasis ? 1.05 : 1.0
        utterance.rate = min(0.62, max(0.38,
            plan.baseRate * profile.rateFactor * emphasisRate))
        utterance.pitchMultiplier = min(1.25, max(0.8,
            plan.basePitch * profile.pitchFactor * emphasisPitch))
        utterance.postUtteranceDelay = profile.pauseAfter
        utterance.volume = desiredListening ? 0.62 : 1.0  // v0.9.9 duck own TTS so mic hears Jay stop/mute over it
        utterance.preUtteranceDelay = 0
        if utterance.postUtteranceDelay == 0 {
            utterance.postUtteranceDelay = 0.12
        }
        isSpeakingAck = isAck
        self.ackInterruptible = ackInterruptible
        speakingText = streamingActive && !streamingBuffer.isEmpty
            ? streamingBuffer : text
        isSpeaking = true
        keepHUDOpen(seconds: 30)
        setStatus(.speaking)
        speechQueue.append(QueuedSpeech(text: text, enqueuedAt: Date(),
                                        startedAt: nil, isAck: isAck,
                                        isPrewarm: false, retried: retried,
                                        bypassMute: bypassMute, plan: plan))
        recordSpeakAttempt(
            text: text,
            engine: "AVSpeechSynthesizer (\(plan.label))",
            result: "Queued; waiting for didStart (1s watchdog armed). "
                + "System volume at last check: "
                + "\(systemVolumeAtLastSpeak.map(String.init) ?? "unknown").")
        synthesizer.speak(utterance)
        scheduleDidStartWatchdog()
        // Recognition MUST stay live during TTS for barge-in.
        if desiredListening, !isListening {
            beginRecognition(reason: "TTS started — barge-in listening")
        }
    }

    // MARK: - /usr/bin/say fallback
    //
    // If the synthesizer gives no didStart within 1s for the head
    // utterance (stuck queue, missing voice, silent premium voice
    // that never starts), or an utterance instant-finishes/overruns,
    // the pending text is spoken by /usr/bin/say instead. The
    // process is retained and terminated on stop/barge-in/mute.
    // v0.9.2: it MUST speak in the reply's locked voice (same
    // voice name via -v, rate from the plan). It never retries in
    // the system default voice — that was the sudden female
    // (Samantha) flip Jay heard. A failed attempt retries once in
    // the SAME voice, then that item is dropped, never re-voiced.

    /// Arms the 1s didStart watchdog for the current head utterance.
    /// Only the head is watched: queued utterances legitimately
    /// start later. Re-armed whenever the head changes.
    private func scheduleDidStartWatchdog() {
        didStartWatchdogTask?.cancel()
        guard let head = speechQueue.first, head.startedAt == nil else {
            didStartWatchdogTask = nil
            return
        }
        let headText = head.text
        let headEnqueuedAt = head.enqueuedAt
        didStartWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.didStartWatchdogTask = nil
            guard let current = self.speechQueue.first,
                  current.text == headText,
                  current.enqueuedAt == headEnqueuedAt,
                  current.startedAt == nil else { return }
            self.fallbackToSay(
                reason: "no didStart within 1s (head: \"\(headText.prefix(40))\")")
        }
    }

    /// Moves every pending non-prewarm utterance to the say queue
    /// and starts speaking. Safe voice mode is enabled so future
    /// synthesizer picks avoid the voice that just failed.
    private func fallbackToSay(reason: String) {
        let pending = speechQueue.filter { !$0.isPrewarm }
        enableSafeVoiceMode(reason: reason)
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        speechQueue.removeAll()
        guard !pending.isEmpty else {
            // Only the silent pre-warm was stuck; nothing to say.
            if sayProcess == nil, sayQueue.isEmpty {
                isSpeaking = false
                isSpeakingAck = false
                speakingText = ""
                if desiredListening {
                    setStatus(awaitingCommand ? .hearing : .listening)
                }
            }
            return
        }
        sayFallbackCount += 1
        lastError = "Voice output fell back to /usr/bin/say: \(reason)."
        recoveryHint = "If still silent, check Mac output device/volume, then run Test Speaker in Voice Diagnostics."
        state.addLog(speaker: "SYSTEM",
                     text: "Voice: AVSpeechSynthesizer failed (\(reason)); speaking \(pending.count) queued repl\(pending.count == 1 ? "y" : "ies") via /usr/bin/say instead.")
        sayQueue.append(contentsOf: pending)
        isSpeaking = true
        setStatus(.speaking)
        if sayProcess == nil { speakNextFromSayQueue() }
    }

    private func speakNextFromSayQueue() {
        guard sayProcess == nil, !sayQueue.isEmpty else { return }
        var item = sayQueue.removeFirst()
        item.startedAt = Date()
        isSpeakingAck = item.isAck
        speakingText = item.text
        isSpeaking = true
        keepHUDOpen(seconds: 30)
        setStatus(.speaking)
        lastTTSStartedAt = Date()
        currentSaySpeech = item
        startSayProcess(item: item, retriedSameVoice: false)
    }

    private func startSayProcess(item: QueuedSpeech,
                                 retriedSameVoice: Bool) {
        // Locked plan only: no per-item language detection, no
        // re-pick, no default-voice retry.
        let plan = item.plan
        sayRetriedSameVoice = retriedSameVoice
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        var arguments: [String] = []
        if let voice = plan.voice {
            arguments += ["-v", voice.name]
        }
        // item.text was normalised at enqueue time under this plan.
        arguments += ["-r", String(plan.sayRate), "[[volm 0.62]] " + item.text]  // ducked for barge-in
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let startedAt = Date()
        let processID = ObjectIdentifier(process)
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            Task { @MainActor [weak self] in
                guard let self,
                      self.sayProcess.map(ObjectIdentifier.init) == processID
                else { return }
                self.sayProcess = nil
                let elapsed = Date().timeIntervalSince(startedAt)
                // say with an uninstalled voice exits non-zero
                // immediately. Retry ONCE in the same locked voice;
                // never fall through to the default voice.
                if status != 0, !self.sayRetriedSameVoice, elapsed < 1.0 {
                    self.state.addLog(
                        speaker: "SYSTEM",
                        text: "Voice: say -v \(plan.voiceName) failed (status \(status)); retrying once in the same voice.")
                    self.startSayProcess(item: item,
                                         retriedSameVoice: true)
                    return
                }
                self.currentSaySpeech = nil
                if status == 0 {
                    self.recordSpeakAttempt(
                        text: item.text,
                        engine: "/usr/bin/say (\(plan.label), rate \(plan.sayRate))",
                        result: "Spoken via say fallback in the locked voice, finished OK in \(String(format: "%.1f", elapsed))s.")
                } else {
                    self.recordSpeakAttempt(
                        text: item.text,
                        engine: "/usr/bin/say (\(plan.label))",
                        result: "say exited with status \(status) after \(String(format: "%.1f", elapsed))s — item dropped rather than re-voiced in a different voice.")
                    self.state.addLog(
                        speaker: "SYSTEM",
                        text: "Voice: /usr/bin/say (\(plan.voiceName)) exited status \(status); not retrying in another voice.")
                }
                if !self.sayQueue.isEmpty {
                    self.speakNextFromSayQueue()
                } else {
                    self.speechEnded()
                }
            }
        }
        sayProcess = process
        recordSpeakAttempt(
            text: item.text,
            engine: "/usr/bin/say (\(plan.label), rate \(plan.sayRate))",
            result: "Speaking via say fallback in the locked voice…")
        do {
            try process.run()
        } catch {
            sayProcess = nil
            currentSaySpeech = nil
            recordSpeakAttempt(
                text: item.text,
                engine: "/usr/bin/say (\(plan.label))",
                result: "Could not launch /usr/bin/say: \(error.localizedDescription)")
            state.addLog(speaker: "SYSTEM",
                         text: "Voice: could not launch /usr/bin/say: \(error.localizedDescription)")
            if !sayQueue.isEmpty {
                speakNextFromSayQueue()
            } else {
                speechEnded()
            }
        }
    }

    /// Warms the synthesiser + voice cache with a silent utterance so the
    /// first real "Yes, sir?" has no cold-start delay. Tracked in the
    /// mirror queue so a stuck pre-warm cannot silently block replies.
    func prewarmTTS() {
        _ = pickVoice()
        guard !prewarmedTTS, !isSpeechActive, !isMuted else { return }
        prewarmedTTS = true
        let silent = AVSpeechUtterance(string: ".")
        silent.voice = cachedVoice
        silent.volume = 0
        silent.rate = 1.0
        speechQueue.append(QueuedSpeech(
            text: ".", enqueuedAt: Date(), startedAt: nil,
            isAck: false, isPrewarm: true, retried: false,
            bypassMute: false,
            plan: SpeechVoicePlan(
                id: 0, voice: cachedVoice, isHindi: false,
                baseRate: 0.50, basePitch: 0.95, sayRate: 175)))
        synthesizer.speak(silent)
        // A stuck silent pre-warm must never block real replies:
        // the 1s watchdog moves anything queued behind it to say.
        scheduleDidStartWatchdog()
    }

    // MARK: - v0.8.0 voice clarity (language-matched TTS)

    /// Hinglish/Hindi detection: Devanagari, or common Hinglish
    /// function words. Such text must NEVER be read by an English
    /// voice (that was Jay's "ghatiya Hindi, samajh nahi aati").
    static func isHinglishText(_ text: String) -> Bool {
        if text.unicodeScalars.contains(where: { (0x0900...0x097F).contains($0.value) }) {
            return true
        }
        let markers: Set<String> = ["hai", "hain", "karo", "kar", "raha",
            "rahi", "nahi", "kya", "sirf", "abhi", "theek", "thik",
            "boliye", "batao", "kitna", "kitni", "chalu", "band",
            "kholo", "chalega", "dunga", "dungi", "mera", "meri",
            "aap", "tum", "yeh", "ye", "woh", "wo", "bhi", "toh",
            "mat", "phir", "baad", "pehle", "sab", "kuch", "kaise",
            "kyun", "kyu", "jab", "zaroorat", "sunna", "bolna",
            "ji", "bolo", "dijiye", "bilkul", "ek", "bas"]
        let words = Set(normalize(text).split(separator: " ").map(String.init))
        return words.intersection(markers).count >= 2
            || (words.contains("sir") && words.intersection(markers).count >= 1)
    }

    /// Best installed voice for the plan's locked language: hi-IN
    /// for a Hindi-dominant reply, Daniel en-GB for English.
    /// Settings picks win. Called ONCE per reply (plan creation),
    /// never per sentence.
    func pickVoice(hindi: Bool) -> AVSpeechSynthesisVoice? {
        guard hindi else { return pickVoice() }
        let identifier = state.settings.hindiVoiceIdentifier
            .trimmingCharacters(in: .whitespaces)
        if !identifier.isEmpty,
           let chosen = AVSpeechSynthesisVoice(identifier: identifier) {
            return chosen
        }
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix("hi") }
        func rank(_ voice: AVSpeechSynthesisVoice) -> Int {
            var score = 0
            if voice.quality == .default { score += 4 }
            if voice.quality == .enhanced { score += 2 }
            if voice.name.lowercased().contains("lekha") { score += 2 }
            return score
        }
        if let best = voices.sorted(by: { rank($0) > rank($1) }).first {
            selectedVoiceName = "\(best.name) (\(best.language))"
            return best
        }
        // No Hindi voice installed: en-IN reads Hinglish far better
        // than en-GB. Settings explains how to download Lekha.
        return AVSpeechSynthesisVoice(language: "hi-IN") ?? pickVoice()
    }

    /// v0.9.0 prosody profile per sentence type (research table).
    static func prosodyProfile(for text: String)
        -> (pitchFactor: Float, rateFactor: Float, pauseAfter: Double) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        if trimmed.hasSuffix("?") {
            return (1.06, 1.0, 0.35)          // question invites answer
        }
        if trimmed.hasSuffix("!") {
            return (1.10, 1.08, 0.20)         // excitement
        }
        let warning = ["warning", "dhyan", "khatra", "important",
                       "zaroori", "rukiye", "mat karo"]
        if warning.contains(where: { lower.contains($0) }) {
            return (0.94, 0.90, 0.40)         // important: slower, lower
        }
        if trimmed.hasSuffix("…") || trimmed.hasSuffix("...") {
            return (0.96, 0.95, 0.30)         // trailing thought
        }
        return (1.0, 1.0, 0.25)               // statement
    }

    /// Key-word emphasis split: before / KEY / after. Key = first
    /// number, negation, or quoted term. Nil when no clear key or
    /// sentence too short (avoids robotic over-emphasis).
    static func emphasisSplit(_ text: String)
        -> (before: String, key: String, after: String)? {
        let words = text.split(separator: " ").map(String.init)
        guard words.count >= 5 else { return nil }
        let negations: Set<String> = ["nahi", "nahin", "mat", "never",
                                      "bilkul", "sabse", "hamesha"]
        var keyIndex: Int?
        for (index, word) in words.enumerated() {
            let clean = word.lowercased()
                .trimmingCharacters(in: CharacterSet.punctuationCharacters)
            if clean.contains(where: { $0.isNumber })
                || negations.contains(clean) {
                keyIndex = index
                break
            }
        }
        guard let index = keyIndex, index > 0, index < words.count - 1
        else { return nil }
        return (words[..<index].joined(separator: " "),
                words[index],
                words[(index + 1)...].joined(separator: " "))
    }

    /// Sentence chunks for paced speech (keeps punctuation).
    static func speechSentences(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if ".!?।".contains(character) {
                let trimmed = current.trimmingCharacters(in: .whitespaces)
                if trimmed.count > 1 { out.append(trimmed) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if tail.count > 1 { out.append(tail) }
        return out.isEmpty ? [text] : out
    }

    /// Speech normalisation: strip markdown/symbols, expand units,
    /// and transliterate common Hinglish words to Devanagari so the
    /// Hindi voice pronounces them correctly instead of spelling.
    static func normaliseForSpeech(_ text: String,
                                   transliterate: Bool) -> String {
        var result = text
        for symbol in ["**", "*", "#", "`", "•", "—", "–", "→", "🔵", "🌙"] {
            result = result.replacingOccurrences(of: symbol, with: " ")
        }
        result = result.replacingOccurrences(of: " GB", with: " gigabyte")
        result = result.replacingOccurrences(of: " MB", with: " megabyte")
        result = result.replacingOccurrences(of: "%", with: " percent")
        // Transliteration follows the LOCKED voice, not this
        // sentence: a Hindi-locked reply transliterates every
        // sentence; an English-locked reply never gets Devanagari.
        guard transliterate else {
            // v0.9.3 one constant Daniel voice: romanise any
            // Devanagari to Hinglish so he pronounces it, never
            // switches to a female Hindi voice.
            if result.unicodeScalars.contains(where: {
                (0x0900...0x097F).contains($0.value)
            }), let latin = result.applyingTransform(.toLatin,
                                                     reverse: false) {
                return latin.applyingTransform(.stripDiacritics,
                                               reverse: false) ?? latin
            }
            return result
        }
        let words: [String: String] = [
            "hai": "है", "hain": "हैं", "karo": "करो", "kar": "कर",
            "raha": "रहा", "rahi": "रही", "nahi": "नहीं", "kya": "क्या",
            "sirf": "सिर्फ़", "abhi": "अभी", "theek": "ठीक", "thik": "ठीक",
            "boliye": "बोलिए", "batao": "बताओ", "kitna": "कितना",
            "kitni": "कितनी", "chalu": "चालू", "band": "बंद",
            "kholo": "खोलो", "chalega": "चलेगा", "dunga": "दूंगा",
            "mera": "मेरा", "meri": "मेरी", "aap": "आप", "tum": "तुम",
            "yeh": "यह", "ye": "ये", "woh": "वह", "bhi": "भी",
            "toh": "तो", "mat": "मत", "phir": "फिर", "baad": "बाद",
            "pehle": "पहले", "sab": "सब", "kuch": "कुछ", "kaise": "कैसे",
            "kyun": "क्यों", "kyu": "क्यों", "jab": "जब",
            "zaroorat": "ज़रूरत", "sunna": "सुनना", "bolna": "बोलना",
            "ho": "हो", "gaya": "गया", "gayi": "गयी", "diya": "दिया",
            "liya": "लिया", "wala": "वाला", "wali": "वाली",
            "mein": "में", "me": "में", "par": "पर", "se": "से",
            "ko": "को", "ka": "का", "ki": "की", "ke": "के",
            "aur": "और", "ya": "या", "lekin": "लेकिन",
            "chaliye": "चलिए", "shukriya": "शुक्रिया",
            "samajh": "समझ", "aaya": "आया", "aayi": "आयी",
            "bataiye": "बताइए", "dijiye": "दीजिए", "kijiye": "कीजिए",
            "rahega": "रहेगा", "rahegi": "रहेगी", "hoga": "होगा",
            "hogi": "होगी", "chahta": "चाहता", "chahiye": "चाहिए",
            "sunao": "सुनाओ", "dikhao": "दिखाओ", "likho": "लिखो",
            "banao": "बनाओ", "dekho": "देखो", "suno": "सुनो",
        ]
        return result.split(whereSeparator: { $0.isWhitespace })
            .map { token -> String in
                let raw = String(token)
                let core = raw.trimmingCharacters(
                    in: CharacterSet(charactersIn: " ,.:;!?\"'()"))
                if let hindi = words[core.lowercased()] {
                    return raw.replacingOccurrences(of: core, with: hindi)
                }
                return raw
            }
            .joined(separator: " ")
    }

    /// Settings test buttons: hear the exact voice Jarvis will use.
    func testVoice(hindi: Bool) {
        let line = hindi
            ? "Sir, ye Hindi voice hai. Ab main saaf aur dheere bolunga."
            : "Sir, this is my English voice. Clear and steady."
        state.reply(line, announce: false)
        let previousHindi = lastReplyWasHindi
        let plan = makeVoicePlan(isHindi: hindi)
        lastReplyWasHindi = previousHindi
        enqueueUtterance(line, isAck: true, plan: plan)  // mute absolute: no bypass
    }

    /// System voices only (no cloning). Guaranteed fallback chain:
    /// explicit Settings identifier → Daniel → en-GB male → en-GB →
    /// en-IN → en-US → ANY English voice → ANY installed voice →
    /// en-GB/en-US language default → nil (system default voice, which
    /// always speaks). A missing Daniel can never mean silence.
    /// Quality order ALWAYS prefers default quality first: a
    /// premium/enhanced voice that is listed but not downloaded can
    /// play silently with normal delegate callbacks (prime suspect
    /// for Jay's v0.6.3 total silence), so premium/enhanced are
    /// last resorts, never the first pick. An explicit Settings
    /// identifier that resolves to premium/enhanced is swapped for
    /// the default-quality voice of the same name/language when one
    /// exists (logged once per pick change).
    /// Cached; re-picked when identifier/profile/safe-mode changes.
    private func pickVoice() -> AVSpeechSynthesisVoice? {
        let key = "\(state.settings.voiceIdentifier)|\(state.settings.voiceProfile.rawValue)|\(safeVoiceMode)"
        if key == cachedVoiceKey, let cachedVoice {
            return cachedVoice
        }
        let identifier = state.settings.voiceIdentifier
            .trimmingCharacters(in: .whitespaces)
        var chosen: AVSpeechSynthesisVoice?
        if !identifier.isEmpty {
            chosen = AVSpeechSynthesisVoice(identifier: identifier)
            if let explicit = chosen, explicit.quality != .default {
                // Listed-but-not-downloaded premium/enhanced voices
                // can play silently; prefer the always-installed
                // default-quality twin of the same name/language.
                let twin = AVSpeechSynthesisVoice.speechVoices().first {
                    $0.quality == .default
                        && $0.name.lowercased() == explicit.name.lowercased()
                        && $0.language.lowercased()
                            == explicit.language.lowercased()
                }
                if let twin {
                    state.addLog(
                        speaker: "SYSTEM",
                        text: "Voice: Settings voice \(explicit.name) is \(explicit.quality == .premium ? "premium" : "enhanced") quality, which can play silently if not downloaded; using default-quality \(twin.name) instead.")
                    chosen = twin
                }
            }
        }
        if chosen == nil {
            let voices = AVSpeechSynthesisVoice.speechVoices()
            func qualityRank(_ voice: AVSpeechSynthesisVoice) -> Int {
                // Default quality first, always (see header note).
                switch voice.quality {
                case .default: return 2
                case .enhanced: return 1
                case .premium: return 0
                @unknown default: return 0
                }
            }
            func best(_ matches: (AVSpeechSynthesisVoice) -> Bool) -> AVSpeechSynthesisVoice? {
                voices.filter(matches)
                    .sorted { qualityRank($0) > qualityRank($1) }
                    .first
            }
            func isDaniel(_ voice: AVSpeechSynthesisVoice) -> Bool {
                voice.name.lowercased().contains("daniel")
            }
            func language(_ voice: AVSpeechSynthesisVoice, _ prefix: String) -> Bool {
                voice.language.lowercased().hasPrefix(prefix)
            }
            // v0.6.1: sequential picks, NOT one ?? chain — the 12-way
            // nil-coalescing chain timed out the M5 type-checker
            // ("unable to type-check this expression in reasonable time").
            if chosen == nil { chosen = best { isDaniel($0) && language($0, "en-gb") } }
            if chosen == nil { chosen = best { isDaniel($0) } }
            if chosen == nil { chosen = best { language($0, "en-gb") && $0.gender == .male } }
            if chosen == nil { chosen = best { language($0, "en-gb") } }
            if chosen == nil { chosen = best { language($0, "en-in") && $0.gender == .male } }
            if chosen == nil { chosen = best { language($0, "en-in") } }
            if chosen == nil { chosen = best { language($0, "en-us") && $0.gender == .male } }
            if chosen == nil { chosen = best { language($0, "en-us") } }
            if chosen == nil { chosen = best { language($0, "en") } }
            if chosen == nil {
                let ranked: [AVSpeechSynthesisVoice] =
                    voices.sorted { qualityRank($0) > qualityRank($1) }
                chosen = ranked.first
            }
            if chosen == nil { chosen = AVSpeechSynthesisVoice(language: "en-GB") }
            if chosen == nil { chosen = AVSpeechSynthesisVoice(language: "en-US") }
        }
        cachedVoice = chosen
        cachedVoiceKey = key
        selectedVoiceName = chosen.map { "\($0.name) (\($0.language))" }
            ?? "System default"
        return chosen
    }

    /// A chosen voice proved inaudible: prefer safe voices from now on
    /// and drop the cache so the next pick re-ranks.
    private func enableSafeVoiceMode(reason: String) {
        guard !safeVoiceMode else { return }
        safeVoiceMode = true
        UserDefaults.standard.set(true, forKey: Self.safeVoiceDefaultsKey)
        cachedVoice = nil
        cachedVoiceKey = ""
        state.addLog(speaker: "SYSTEM",
                     text: "Voice: safe voice mode ON (\(reason)) — preferring always-installed voices over premium/enhanced.")
    }

    /// Watchdog TTS health: unpause (unless Jay paused), clear stuck
    /// flags, and recover a stuck queue via the say fallback in the
    /// locked voice. Called from the 2s watchdog tick.
    private func checkTTSHealth() {
        // Jay paused speech on purpose ("ruko"): never auto-resume
        // or fall back to say behind his back.
        guard !isSpeechPaused else { return }
        if synthesizer.isPaused {
            synthesizer.continueSpeaking()
            state.addLog(speaker: "SYSTEM",
                         text: "Voice: synthesizer was paused; resumed.")
        }
        guard let head = speechQueue.first else {
            if isSpeaking, !isSpeechActive {
                isSpeaking = false
                isSpeakingAck = false
                speakingText = ""
                if desiredListening {
                    setStatus(awaitingCommand ? .hearing : .listening)
                }
            }
            return
        }
        let now = Date()
        if head.startedAt == nil,
           now.timeIntervalSince(head.enqueuedAt) > 3.0 {
            // Backstop only; the 1s didStart watchdog normally
            // fires first and moves the queue to /usr/bin/say.
            fallbackToSay(reason: "utterance never started (voice missing or queue stuck)")
        } else if let started = head.startedAt,
                  now.timeIntervalSince(started)
                    > max(8.0, Double(head.text.count) / 9.0 + 8.0) {
            fallbackToSay(reason: "utterance overran expected duration")
        }
    }

    /// Audible self-test for Voice Diagnostics (parent wires the
    /// button; existing Test Speaker already calls this). Clears any
    /// stuck queue, unmutes system output, logs the full TTS state,
    /// speaks a test phrase (bypassing voice-mute for this explicit
    /// test only — mute state itself is unchanged); the say fallback
    /// speaks it in the same locked voice if it never starts.
    func runAudibleSelfTest() {
        cachedVoice = nil
        cachedVoiceKey = ""
        let voice = pickVoice()
        let volume = SystemControl.currentVolume()
        state.addLog(speaker: "SYSTEM",
                     text: "Voice self-test: voice=\(voice.map { "\($0.name) (\($0.language), quality \($0.quality.rawValue))" } ?? "system default"), "
                        + "synthesizer speaking=\(synthesizer.isSpeaking) sayFallback=\(sayProcess != nil) paused=\(synthesizer.isPaused), "
                        + "queued=\(speechQueue.count), voiceMuted(text-only)=\(isMuted), "
                        + "listening=\(isListening) desired=\(desiredListening) continuous=\(continuousEnabled), "
                        + "systemVolume=\(volume.map(String.init) ?? "unknown"), safeVoiceMode=\(safeVoiceMode).")
        _ = SystemControl.unmute()
        if volume == 0 {
            _ = SystemControl.setVolume(percent: 50)
            state.addLog(speaker: "SYSTEM",
                         text: "Voice self-test: system volume was 0; set to 50%.")
        }
        if isSpeechActive || !speechQueue.isEmpty {
            stopSpeaking()
        }
        lastSpokenReply = ""
        lastSpokenReplyAt = nil
        if let volume = SystemControl.currentVolume() {
            systemVolumeAtLastSpeak = volume
        }
        let phrase = "Voice test, sir. Jarvis bol raha hai — typed plus voice, dono chal raha hai."
        state.reply(phrase, announce: false)
        // Same path as every reply: enqueueUtterance, with the 1s
        // didStart watchdog falling back to /usr/bin/say if the
        // synthesizer stays silent. Result lands in
        // lastSpeakEngine/lastSpeakResult for diagnostics.
        enqueueUtterance(phrase, isAck: false,
                         plan: planForReply(phrase, inherited: nil))
    }

    // MARK: - Streaming TTS (speak sentence 1 while the rest generates)

    /// Begin a streamed reply: chunks are spoken sentence-by-sentence as
    /// they arrive; the full text is logged once at endStreamingReply().
    func beginStreamingReply() {
        if isSpeechActive, isSpeakingAck, ackInterruptible {
            interruptCurrentSpeech()
        }
        streamingActive = true
        streamingBuffer = ""
        streamingTail = ""
        streamingLogged = false
        streamingVoicePlan = nil
        keepHUDOpen(seconds: 60)
        setStatus(.thinking)
    }

    /// Feed the next chunk (token, sentence, or paragraph — incomplete
    /// trailing sentences are held until completed or flushed at the end).
    func enqueueSpeechChunk(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        if !streamingActive { beginStreamingReply() }
        if !streamingBuffer.isEmpty,
           !streamingBuffer.hasSuffix(" "),
           !chunk.hasPrefix(" "),
           let first = chunk.first, !".,!?;:".contains(first) {
            streamingBuffer += " "
            streamingTail += " "
        }
        streamingBuffer += chunk
        streamingTail += chunk
        state.lastReply = streamingBuffer
        let (sentences, tail) = Self.splitCompleteSentences(streamingTail)
        streamingTail = tail
        for sentence in sentences {
            enqueueUtterance(sentence, isAck: false,
                             plan: lockedStreamingPlan())
        }
    }

    /// Locked plan for the streamed reply: inherited from the ack
    /// if one locked it, else locked from the dominant language of
    /// the text received so far at the first spoken sentence, then
    /// never changed for the rest of the stream.
    private func lockedStreamingPlan() -> SpeechVoicePlan {
        if let streamingVoicePlan { return streamingVoicePlan }
        let plan = planForReply(streamingBuffer, inherited: nil)
        streamingVoicePlan = plan
        return plan
    }

    func endStreamingReply() {
        finishStreaming(logPartial: false)
    }

    private func finishStreaming(logPartial: Bool) {
        guard streamingActive else { return }
        let tail = streamingTail.trimmingCharacters(in: .whitespacesAndNewlines)
        streamingTail = ""
        if !tail.isEmpty, !logPartial {
            enqueueUtterance(tail, isAck: false,
                             plan: lockedStreamingPlan())
        }
        streamingVoicePlan = nil
        let full = streamingBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        streamingActive = false
        streamingBuffer = ""
        if !full.isEmpty, !streamingLogged {
            streamingLogged = true
            state.reply(full, announce: false)
        }
        if !isSpeechActive, desiredListening {
            setStatus(awaitingCommand ? .hearing : .listening)
        }
    }

    /// Convenience: stream an AsyncSequence of text chunks (e.g. brain
    /// tokens) straight to speech.
    func speakStreaming<S: AsyncSequence>(_ chunks: S) where S.Element == String {
        beginStreamingReply()
        Task { [weak self] in
            do {
                for try await chunk in chunks {
                    guard let self else { return }
                    self.enqueueSpeechChunk(chunk)
                }
            } catch {
                // Stream failed mid-reply: speak/log what we already have.
            }
            guard let self else { return }
            self.endStreamingReply()
        }
    }

    /// Splits text into complete sentences + incomplete tail.
    static func splitCompleteSentences(_ text: String) -> (sentences: [String], tail: String) {
        var sentences: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            if ".!?।".contains(character) {
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                if next == nil || next == " " || next == "\n" {
                    let sentence = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if sentence.count > 1 { sentences.append(sentence) }
                    current = ""
                }
            }
        }
        return (sentences, current)
    }

    // MARK: AVSpeechSynthesizerDelegate

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didStart utterance: AVSpeechUtterance) {
        let text = utterance.speechString
        let volume = utterance.volume
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let index = self.speechQueue.firstIndex(where: {
                $0.text == text && $0.startedAt == nil
            }) {
                self.speechQueue[index].startedAt = Date()
            }
            guard volume > 0 else { return }   // pre-warm utterance
            self.lastTTSStartedAt = Date()
            self.isSpeaking = true
            self.speakingText = text
            self.setStatus(.speaking)
            self.lastSpeakResult =
                "didStart received — AVSpeechSynthesizer is speaking."
            self.didStartWatchdogTask?.cancel()
            self.didStartWatchdogTask = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didFinish utterance: AVSpeechUtterance) {
        let text = utterance.speechString
        let volume = utterance.volume
        Task { @MainActor [weak self] in
            guard let self else { return }
            let entry = self.removeFromSpeechQueue(text: text)
            guard volume > 0 else { return }   // pre-warm utterance
            // Instant finish of a real sentence = the chosen voice is
            // missing/not downloaded and played silently. Re-speak
            // via /usr/bin/say (not another synthesizer attempt) and
            // switch to safe voices.
            if let entry, !entry.retried, !entry.isPrewarm,
               text.count >= 15 {
                let started = entry.startedAt ?? entry.enqueuedAt
                if Date().timeIntervalSince(started) < 0.25 {
                    self.state.addLog(
                        speaker: "SYSTEM",
                        text: "Voice: utterance finished instantly (missing voice?); re-speaking via /usr/bin/say.")
                    // Put it back at the head so fallback speaks it
                    // plus anything queued behind it, in order.
                    self.speechQueue.insert(entry, at: 0)
                    self.fallbackToSay(reason: "instant-finish utterance (missing voice)")
                    return
                }
            }
            self.lastSpeakResult =
                "Finished OK via AVSpeechSynthesizer."
            self.scheduleDidStartWatchdog()
            self.speechEnded()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didCancel utterance: AVSpeechUtterance) {
        let text = utterance.speechString
        let volume = utterance.volume
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = self.removeFromSpeechQueue(text: text)
            guard volume > 0 else { return }   // pre-warm utterance
            self.scheduleDidStartWatchdog()
            self.speechEnded()
        }
    }

    @discardableResult
    private func removeFromSpeechQueue(text: String) -> QueuedSpeech? {
        guard let index = speechQueue.firstIndex(where: { $0.text == text })
        else { return nil }
        return speechQueue.remove(at: index)
    }

    private func speechEnded() {
        guard !isSpeechActive else { return }   // queued chunk next
        // v0.9.1: 900ms echo gate after speech ends.
        echoGateUntil = Date().addingTimeInterval(0.9)
        if offerResumeAfterReply, isSpeechPaused, !resumeOfferMade {
            resumeOfferMade = true
            offerResumeAfterReply = false
            speak("Sir, pehle wali baat wahi se continue karun? Bolo continue.",
                  interrupt: false, inheritedPlan: pausedVoicePlan)
            return
        }
        // Offer already made (or none): forget paused snapshot so
        // the PAUSED pill can never stick forever.
        if resumeOfferMade {
            isSpeechPaused = false
            pausedSentences = []
            pausedSayProcess = false
            offerResumeAfterReply = false
        }
        isSpeaking = false
        isSpeakingAck = false
        speakingText = ""
        keepHUDOpen(seconds: 20)
        if state.pendingConfirmation != nil {
            setStatus(.confirming)
        } else if desiredListening {
            setStatus(awaitingCommand ? .hearing : .listening)
        } else {
            setStatus(.idle)
        }
        // If our own voice polluted the transcript, start clean. Otherwise
        // the running session (barge-in ready) is left untouched.
        if sessionPollutedByEcho, desiredListening, isListening {
            sessionPollutedByEcho = false
            beginRecognition(reason: "speech ended — echo cleanup")
        }
    }

    // MARK: SFSpeechRecognizerDelegate

    nonisolated func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer,
                                      availabilityDidChange available: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.recognizerAvailable = available
            if available, self.desiredListening, !self.isListening {
                self.beginRecognition(reason: "recogniser became available")
            }
        }
    }

    // MARK: - Watchdog (revives anything that died, expires windows)

    private func startWatchdog() {
        watchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.watchdogTick()
            }
        }
    }

    private func watchdogTick() {
        refreshPermissions()
        checkTTSHealth()

        // Permission granted in System Settings while we showed an error:
        // start automatically, no button press needed.
        if desiredListening, !isListening,
           micPermission == .granted, speechPermission == .granted,
           restartTask == nil {
            spokeCurrentError = false
            beginRecognition(reason: "watchdog — listening desired but session dead")
        }
        // Engine died under us (device unplugged, route change).
        if desiredListening, isListening, !audioEngine.isRunning {
            isListening = false
            teardownRecognition(full: true)
            scheduleRestart(reason: "audio engine stopped unexpectedly")
        }
        // Pre-empt Apple's ~60s recognition-task limit during silence so
        // the wake word is never spoken into a dying task.
        if isListening, latestPartial.isEmpty, !awaitingCommand,
           let started = sessionStartedAt, Date().timeIntervalSince(started) > 55 {
            beginRecognition(reason: "session refresh before 60s task limit")
        }
        // Awaiting-command / follow-up window expiry.
        if awaitingCommand, !inConversation, latestPartial.isEmpty,
           !isSpeechActive,
           state.pendingConfirmation == nil, heldFragment == nil,
           let since = awaitingSince,
           Date().timeIntervalSince(since) > Self.commandWindowSeconds {
            awaitingCommand = false
            inConversation = false
            awaitingSince = nil
            if continuousEnabled, desiredListening {
                setStatus(.listening)
            } else if desiredListening {
                stopListening()
            }
        }
        // HUD stay-open expiry.
        let shouldStay = status == .hearing || status == .thinking
            || status == .speaking || status == .confirming
            || awaitingCommand
            || (hudStayOpenUntil.map { $0 > Date() } ?? false)
        if hudShouldStayOpen != shouldStay {
            hudShouldStayOpen = shouldStay
        }
        // Level meter decay when buffers stop arriving.
        if !isListening, inputLevel != 0 {
            inputLevel = 0
        }
    }

    private func keepHUDOpen(seconds: TimeInterval) {
        hudStayOpenUntil = Date().addingTimeInterval(seconds)
        if !hudShouldStayOpen { hudShouldStayOpen = true }
    }

    private func setStatus(_ newStatus: VoiceStatus) {
        guard status != newStatus else { return }
        status = newStatus
        onStatusChanged?(newStatus)
        // Mirror into AppState for existing HUD/menu-bar code.
        switch newStatus {
        case .listening, .hearing:
            if state.pendingConfirmation == nil { state.assistantState = .listening }
        case .thinking:
            state.assistantState = .thinking
        case .speaking:
            state.assistantState = .speaking
        case .confirming:
            state.assistantState = .confirming
        case .idle, .muted, .requestingPermission, .error:
            if state.pendingConfirmation == nil, !isSpeechActive {
                state.assistantState = .idle
            }
        }
    }

    private func publishLevel(_ level: Double) {
        guard isListening else { return }
        let smoothed = max(level, inputLevel * 0.65)
        if abs(smoothed - inputLevel) > 0.01 || smoothed == 0 {
            inputLevel = smoothed
        }
        if level > peakInputLevel { peakInputLevel = level }
    }

    // MARK: - Diagnostics test actions

    /// Starts listening and resets the peak meter; speak and watch
    /// inputLevel / peakInputLevel / partialTranscript in diagnostics.
    func testMicrophone() {
        peakInputLevel = 0
        startListening()
        state.addLog(speaker: "SYSTEM",
                     text: "Voice test: mic test started — bolo kuch, sir, level meter dekho.")
    }

    func testSpeaker() {
        runAudibleSelfTest()
    }

    /// Fires the wake-ack path without the mic (HUD/ack latency test).
    func simulateWake() {
        lastWakeAt = Date()
        onWakeDetected?()
        onRequestShowHUD?()
        keepHUDOpen(seconds: 20)
        if desiredListening {
            fireWakeAck()
        } else {
            acknowledge()
        }
    }

    // MARK: - Global hotkeys (Cmd+Option+J listen, Cmd+Option+M mute)

    private func registerHotKeys() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, event, userData -> OSStatus in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            if let event {
                _ = GetEventParameter(event,
                                      EventParamName(kEventParamDirectObject),
                                      EventParamType(typeEventHotKeyID),
                                      nil,
                                      MemoryLayout<EventHotKeyID>.size,
                                      nil,
                                      &hotKeyID)
            }
            let id = hotKeyID.id
            let engine = Unmanaged<VoiceEngine>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in
                if id == 2 {
                    engine.toggleMute()
                } else {
                    engine.toggleListening()
                }
            }
            return noErr
        }
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &hotKeyHandlerRef
        )
        guard installStatus == noErr else {
            state.addLog(speaker: "SYSTEM",
                         text: "Voice: hotkey handler install failed (\(installStatus)); use the HUD buttons.")
            return
        }
        // 'JRVS' signature; id 1 = listen toggle, id 2 = mute toggle.
        let keys: [(UInt32, UInt32, String)] = [
            (1, UInt32(kVK_ANSI_J), "Cmd+Option+J"),
            (2, UInt32(kVK_ANSI_M), "Cmd+Option+M")
        ]
        for (id, keyCode, name) in keys {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x4A52_5653), id: id)
            let registerStatus = RegisterEventHotKey(
                keyCode,
                UInt32(cmdKey | optionKey),
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            hotKeyRefs.append(ref)
            if registerStatus != noErr {
                state.addLog(speaker: "SYSTEM",
                             text: "Voice: \(name) could not be registered (\(registerStatus)) — another app may own it.")
            }
        }
    }

    // MARK: - System notifications (device change, sleep/wake)

    private func observeSystemNotifications() {
        let configToken = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: audioEngine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.desiredListening else { return }
                // Input device changed (AirPods, dock…): full restart so
                // the tap format matches the new device.
                self.teardownRecognition(full: true)
                self.scheduleRestart(reason: "audio device configuration changed")
            }
        }
        notificationTokens.append(configToken)

        let wakeToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.desiredListening else { return }
                self.teardownRecognition(full: true)
                self.scheduleRestart(reason: "Mac woke from sleep")
            }
        }
        notificationTokens.append(wakeToken)
    }
}
