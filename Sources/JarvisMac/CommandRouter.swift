// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import AppKit

// MARK: - CommandRouter
//
// Allowlist intent router: voice text can only reach the fixed intents
// below. There is no path from a transcript to an arbitrary shell command.
// Dangerous actions (shutdown / restart, cache clearing, deletion) go
// through AppState.pendingConfirmation and need a spoken or tapped
// yes/no. Deletions are never done by name from voice; the health module
// lists files and Jay confirms there (Trash-only on its side).
//
// Hinglish + English are both first-class: "Chrome kholo", "wifi band
// karo", "screenshot lo", "battery batao" all route the same as their
// English equivalents, and replies lean Hinglish when the command was.
//
// Typo/ASR tolerance: every command is canonicalised first
// (FuzzyFileFinder.canonicalCommand: blue tooth->bluetooth,
// iskaan/can->scan in context, dilit->delete, fail->file in context,
// download->downloads, myut->mute…), fuzzy intent scoring adds
// Levenshtein/phonetic token similarity, and file commands
// (delete/open/edit) resolve through FuzzyFileFinder — Jay never
// needs an exact filename; top candidates are presented numbered
// and he picks by number/voice, deletion Trash-only after confirm.
//
// v0.6.0 voice fix: exact-match routing alone missed Jay's natural
// phrasing ("Scan my MacBook for useless data", "clean my MacBook",
// fragmented "Can my MacBook… useless data") and fell into a repeated
// canned apology. A fuzzy keyword/synonym scoring engine (below) now
// catches Hinglish+English variants for health scan/clean, storage,
// battery, apps, news, script, weather, time and open-app; weak matches
// ask a clarifying yes/no with the closest guess, and true unknowns go
// to the brain/local LLM when available or a rotating clarifying
// question — never the same apology twice. Mute means TEXT-ONLY
// replies (listening stays on so "unmute" is heard); default is every
// reply typed in the conversation AND spoken.

@MainActor
final class CommandRouter {

    private let state: AppState
    weak var voice: VoiceEngine?

    /// Rotates unknown-command clarifications so the same line is never
    /// spoken twice in a row (v0.6.0: no repeated canned apology).
    private var unknownVariantIndex = 0
    private var lastUnknownReply = ""

    /// Numbered file candidates awaiting Jay's pick ("dusra wala",
    /// "2", or part of the name). Expires after 2 minutes; a fresh
    /// full command drops it and routes normally.
    private struct PendingFileSelection {
        var candidates: [FileCandidate]
        var action: FileAction
        var editorAppID: String?
        var hindi: Bool
        var expiresAt: Date
    }
    private var pendingFileSelection: PendingFileSelection?

    /// v0.9.8 random discussion session: topic + turn count while
    /// Jay is in fun back-and-forth mode (conspiracy, multiverse,
    /// astrology, any random topic). Hard commands escape it.
    private var randomDiscussion: (topic: String, turn: Int)?

    init(state: AppState) {
        self.state = state
        wirePhase4()
    }

    /// Phase 4 all-rounder wiring: Brain/Creative/Workflow/YouTube
    /// learning share the local LLM and the Muse route. Escalations
    /// type into Muse; Jay presses Enter unless auto-send is on.
    private func wirePhase4() {
        BrainEngine.shared.museHandoff = { [weak self] pack in
            self?.sendToClaude(pack, hindi: true)
        }
        CreativeStudioEngine.shared.brain = { prompt in
            try await LocalLLMManager.shared.chat(turns: [
                BrainChatTurn(role: "system", content: prompt.system),
                BrainChatTurn(role: "user", content: prompt.user)
            ])
        }
        CreativeStudioEngine.shared.onEscalateToClaude = { [weak self] pack in
            self?.sendToClaude(pack, hindi: true)
        }
        YouTubeLearningStore.shared.llm = { prompt in
            try await LocalLLMManager.shared.chat(turns: [
                BrainChatTurn(role: "user", content: prompt)
            ])
        }
        YouTubeLearningStore.shared.onEscalateToClaude = { [weak self] pack in
            self?.sendToClaude(pack, hindi: true)
        }
        WorkflowEngine.shared.weatherProvider = {
            let answer = await BrainEngine.shared.ask("Ulhasnagar aur Mumbai ka mausam batao")
            return [WorkflowBriefingLine(text: String(answer.text.prefix(500)),
                                         sourceLabel: "Open-Meteo live")]
        }
        WorkflowEngine.shared.newsProvider = {
            let answer = await LiveKnowledgeService.shared.newsBriefing()
            return [WorkflowBriefingLine(text: String(answer.text.prefix(900)),
                                         sourceLabel: "Live RSS, cited in Brain")]
        }
        WorkflowEngine.shared.aiProvider = {
            guard let line = await BrainEngine.shared.briefingAIline() else { return [] }
            return [WorkflowBriefingLine(text: line, sourceLabel: "Live tech/AI RSS")]
        }
        WorkflowEngine.shared.trendsProvider = {
            let answer = await LiveKnowledgeService.shared.trendingTopics()
            return [WorkflowBriefingLine(text: String(answer.text.prefix(600)),
                                         sourceLabel: "Global headline frequency, labelled")]
        }
    }

    // MARK: - Entry point

    func handle(transcript: String) {
        var original = stripWakePhrase(transcript)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else {
            say("Yes, sir? I am listening.")
            return
        }
        state.addLog(speaker: "JAY", text: original)
        AuditLog.append("COMMAND routed: \(original)")

        // Learning core: alias teaching ("mera editor matlab Final Cut")
        // is learned, not routed as an app command.
        if LearningStore.shared.parseAliasCommand(original) {
            LearningStore.shared.recordCommand(original, intent: "learn-alias", outcome: "learned")
            say(isHinglish(original.lowercased())
                ? "Seekh liya, sir. Yaad rahega."
                : "Learned, sir. I shall remember that.")
            return
        }
        // Learned aliases resolve before routing ("mera editor kholo"
        // becomes "Final Cut Pro kholo").
        original = LearningStore.shared.resolveAlias(in: original)
        // Canonical working copy: typos/ASR mis-hearings folded to
        // the words matchers expect (blue tooth, iskaan, dilit,
        // myut…). `original` stays untouched for display/app names.
        let cmd = FuzzyFileFinder.canonicalCommand(original)
        // v0.9.9 reply-language setting wins over auto detection.
        let hindi: Bool = {
            switch state.settings.replyLanguage {
            case "english": return false
            case "hindi": return true
            default: return isHinglish(cmd)
            }
        }()
        defer {
            LearningStore.shared.recordCommand(
                original,
                intent: classifyIntent(cmd),
                outcome: "routed"
            )
        }

        // v0.9.9 LANGUAGE CONTROL FIRST: "talk in English / Hindi me
        // bolo" is a control command, NEVER a search topic.
        let englishControl = ["talk in english", "speak in english",
            "english me bolo", "english mein bolo", "english me baat",
            "reply in english", "answer in english", "english please"]
        let hindiControl = ["talk in hindi", "speak in hindi",
            "hindi me bolo", "hindi mein bolo", "hindi me baat",
            "reply in hindi", "answer in hindi", "hinglish me bolo"]
        let autoControl = ["match my language", "meri language me bolo",
            "jis language me bolu", "auto language"]
        if englishControl.contains(where: { cmd.contains($0) }) {
            state.settings.replyLanguage = "english"; state.saveSettings()
            voice?.stopSpeaking()
            say("Of course, sir. I will reply in English from now on.")
            return
        }
        if hindiControl.contains(where: { cmd.contains($0) }) {
            state.settings.replyLanguage = "hindi"; state.saveSettings()
            voice?.stopSpeaking()
            say("Bilkul, sir. Ab se Hindi/Hinglish me hi jawab dunga.")
            return
        }
        if autoControl.contains(where: { cmd.contains($0) }) {
            state.settings.replyLanguage = "auto"; state.saveSettings()
            say(isHinglish(cmd) ? "Theek hai, sir — aap jis language me bolenge, main usi me jawab dunga."
                                : "Very well, sir — I will match whichever language you speak.")
            return
        }
        // v0.9.9 STOP/MUTE before pending confirmations and routing.
        if cmd == "stop" || cmd == "jarvis stop" || cmd == "ruko"
            || cmd == "chup" || cmd.hasSuffix(" stop")
            || cmd.contains("shut up") {
            voice?.stopSpeaking()
            return
        }
        if let earlyMute = voiceMuteIntent(cmd), earlyMute {
            voice?.setMuted(true)
            return
        }

        // A pending confirmation swallows the next utterance: yes/no only.
        // Exception: a SAFE pending is only a clarifying guess ("Mac scan
        // karu, sir?") — if Jay instead repeats a full command, drop the
        // guess and route the new command normally. Dangerous pendings
        // stay strict yes/no.
        if let pending = state.pendingConfirmation {
            if isYes(cmd) {
                confirmPending()
                return
            } else if isNo(cmd) {
                cancelPending()
                return
            } else if pending.risk == .safe {
                state.pendingConfirmation = nil
                state.assistantState = .idle
                state.addLog(speaker: "SYSTEM",
                             text: "Clarification guess dropped; routing new command instead: \(original)")
            } else {
                say(hindi ? "Sir, bas haan ya nahi boliye. Confirm karun?"
                          : "Sir, a simple yes or no, please. Shall I proceed?")
                return
            }
        }

        // Pending file-candidate pick ("dusra wala" / "2" / name).
        // Checked before mute so a bare number is never misrouted;
        // a fresh full command drops the list and routes normally.
        if let pending = pendingFileSelection {
            if Date() > pending.expiresAt {
                pendingFileSelection = nil
            } else if isNo(cmd) || cmd.contains("rehne do")
                        || cmd.contains("cancel") {
                pendingFileSelection = nil
                say(hindi ? "Theek hai, sir. List cancel — kuch nahi kiya."
                          : "Cancelled, sir. Nothing done.")
                return
            } else if let index = FuzzyFileFinder.selectionIndex(
                        canonical: cmd, candidates: pending.candidates) {
                pendingFileSelection = nil
                executeFileAction(pending.action,
                                  candidate: pending.candidates[index],
                                  editorAppID: pending.editorAppID,
                                  hindi: pending.hindi)
                return
            } else if looksLikeNewCommand(cmd) {
                pendingFileSelection = nil
                state.addLog(speaker: "SYSTEM",
                             text: "File candidate list dropped; routing new command: \(original)")
            } else {
                say(hindi
                    ? "Sir, number boliye — pehla, dusra, teesra — ya file ka naam. List upar hai."
                    : "Sir, say the number — first, second, third — or the file name. The list is above.")
                return
            }
        }

        // Mute / unmute FIRST (before volume/awaz intents): mute means
        // text-only replies, listening stays ON so "unmute" is heard.
        // Default is typed + spoken for every reply. The unmute
        // confirmation itself is spoken; the mute confirmation is typed
        // only, which is exactly the mode Jay asked for.
        if let muteIntent = voiceMuteIntent(cmd) {
            if muteIntent {
                // Spoken confirmation bypasses mute gate (v0.8.0).
                voice?.setMuted(true)
            } else {
                voice?.setMuted(false, announce: true)
            }
            return
        }

        // v0.9.3 STOP always: hard stop speech, stay listening.
        if cmd == "stop" || cmd == "jarvis stop" || cmd == "ruko"
            || cmd == "chup" || cmd.hasSuffix(" stop") {
            voice?.stopSpeaking()
            return
        }
        // v0.9.3 speech speed, before volume ("tez" ambiguity).
        if cmd.contains("tez bolo") || cmd.contains("speed badhao")
            || cmd.contains("faster") || cmd.contains("jaldi bolo")
            || cmd.contains("talking speed") && cmd.contains("increas") {
            voice?.adjustSpeechSpeed(faster: true)
            return
        }
        if cmd.contains("slow bolo") || cmd.contains("dheere bolo")
            || cmd.contains("dhire bolo") || cmd.contains("speed kam")
            || cmd.contains("slower") {
            voice?.adjustSpeechSpeed(faster: false)
            return
        }

        // Stop LISTENING (privacy) is separate from mute: only explicit
        // phrases. "chup" alone is mute (above), not mic-off.
        if cmd.contains("stop listening") || cmd.contains("sunna band")
            || cmd.contains("mic band") || cmd.contains("listening band")
            || cmd.contains("so jao jarvis") || cmd == "stop" {
            say(hindi ? "Theek hai, sir. Sunna band kar raha hoon."
                      : "Very well, sir. Stopping listening.")
            voice?.stopListening()
            return
        }

        // v0.9.6 SELF-KNOWLEDGE: what Jarvis knows / can do / teach,
        // full command list. Short spoken, full list shown on HUD.
        let selfKnowledge = ["what do you know", "tumhe kya aata",
            "tumhe kya kya aata", "aapko kya aata", "kya kya kar sakte",
            "kya kar sakte", "what can you do", "list commands",
            "commands batao", "commands ki list", "command list",
            "tumhari knowledge", "your knowledge", "kya kya sikha sakte",
            "what can you teach", "kya sikha sakte", "your capabilities",
            "tumhari capabilities", "what are your features",
            "tumhare features", "kya kya features", "how can you help",
            "meri madad kaise", "what all can you do", "sab kuch batao tum",
            "apne baare me batao", "tell me about yourself"]
        if selfKnowledge.contains(where: { cmd.contains($0) }) {
            state.hudMode = .command
            state.reply(commandListText(hindi: hindi), announce: false)
            say(hindi
                ? "Sir, main Mac control, search aur news, editing, acting, camera, script, photo, workflow aur general knowledge — sab me madad karta hoon, aur sikha bhi sakta hoon. Poori command list HUD par hai. Kisi ek topic pe poochho, detail dunga."
                : "Sir, I handle Mac control, search and news, editing, acting, camera, script, photo, workflow and general knowledge — and I can teach you too. The full command list is on the HUD. Ask about any one topic for detail.")
            return
        }

        // v0.9.9 ALL-APP STATUS/ACTIONS before generic app-open can
        // steal them ("open Chrome and play...", "download status").
        if cmd.contains("download status") || cmd.contains("download kitna")
            || cmd.contains("kitna download") || cmd.contains("upload status")
            || cmd.contains("upload kitna") || cmd.contains("kitna upload")
            || cmd.contains("drive upload") || cmd.contains("chrome download")
            || cmd.contains("safari download") || cmd.contains("file download ho") {
            state.hudMode = .command
            say(AppActions.transferStatus(hindi: hindi))
            return
        }
        if (cmd.contains("safari") || cmd.contains("chrome"))
            && (cmd.contains("page") || cmd.contains("article") || cmd.contains("blog"))
            && (cmd.contains("summary") || cmd.contains("kya hai")
                || cmd.contains("kya likha") || cmd.contains("loaded")
                || cmd.contains("load hua") || cmd.contains("batao")
                || cmd.contains("summarize") || cmd.contains("summarise")) {
            let browser = cmd.contains("safari") ? "safari" : "chrome"
            state.hudMode = .command
            say(hindi ? "Ek second, sir — page padh raha hoon."
                      : "One second, sir — reading the page.")
            Task { [weak self] in
                let reply = await AppActions.pageSummary(browser: browser, hindi: hindi)
                self?.say(reply)
            }
            return
        }
        if cmd.contains("youtube music") || cmd.contains("yt music") {
            var song = original
            for marker in ["youtube music par", "youtube music pe", "youtube music",
                           "yt music", "play karo", "chalao", "play", "song",
                           "gaana", "gana", "chrome kholo", "open chrome",
                           "chrome me", "chrome mein", "and", "aur"] {
                song = song.replacingOccurrences(of: marker, with: " ",
                                                 options: .caseInsensitive)
            }
            song = song.components(separatedBy: .whitespaces)
                .filter { !$0.isEmpty }.joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
            state.hudMode = .command
            say(AppActions.playYouTubeMusic(
                song: song.isEmpty ? "latest hindi songs" : song, hindi: hindi))
            return
        }
        if cmd.contains("terminal") && (cmd.contains("run") || cmd.contains("chalao")
            || cmd.contains("command")) {
            var command = original
            for marker in ["terminal me", "terminal mein", "terminal par",
                           "open terminal and", "terminal kholo aur",
                           "run command", "command chalao", "ye command",
                           "run karo", "chalao", "run"] {
                if let range = command.range(of: marker, options: .caseInsensitive) {
                    command = String(command[range.upperBound...])
                    break
                }
            }
            command = command.trimmingCharacters(
                in: CharacterSet(charactersIn: " :.!?"))
            for prefix in ["run command ", "command ", "run ", "chalao "] {
                if command.lowercased().hasPrefix(prefix) {
                    command = String(command.dropFirst(prefix.count))
                        .trimmingCharacters(in: CharacterSet(charactersIn: " :.!?"))
                }
            }
            guard !command.isEmpty else {
                say(hindi ? "Sir, Terminal khol diya — command boliye, chala dunga."
                          : "Sir, Terminal is open — dictate the command and I will run it.")
                _ = SystemControl.launchApp(named: "terminal")
                return
            }
            switch AppActions.terminalVerdict(command) {
            case .refuse:
                say(hindi ? "Sir, ye command destructive hai — main nahi chalaunga. Khud Terminal me dekh ke chalaiye."
                          : "Sir, that command is destructive — I will not run it. Please run it yourself in Terminal if you are sure.")
            case .safe:
                say(AppActions.runInTerminal(command))
            case .confirm:
                requestConfirmation(
                    title: "Run Terminal command",
                    detail: command,
                    prompt: hindi ? "Sir, Terminal me ye command chalaun: \(command) ? Haan ya nahi?"
                                  : "Sir, shall I run this in Terminal: \(command) ? Yes or no?",
                    risk: .moderate
                ) { [weak self] in
                    self?.say(AppActions.runInTerminal(command))
                }
            }
            return
        }

        // v0.9.6 CLOSE YOURSELF + CLOSE/OPEN APPS early, before any
        // studio/training/search handler can steal the phrase.
        if cmd.contains("close yourself") || cmd.contains("quit yourself")
            || cmd.contains("khud ko band") || cmd.contains("apne aap ko band")
            || cmd.contains("jarvis band karo") || cmd.contains("close jarvis")
            || cmd.contains("quit jarvis") || cmd.contains("jarvis close") {
            say(hindi ? "Theek hai, sir. Jarvis band ho raha hai. Phir milenge."
                      : "Very well, sir. Jarvis closing. Until next time.")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                NSApplication.shared.terminate(nil)
            }
            return
        }
        if let app = appName(from: original, cmd: cmd, quit: true),
           !["wifi", "bluetooth", "studios", "studio"].contains(app.lowercased()) {
            let resolved = SystemControl.resolvedAppName(named: app)
            if SystemControl.quitApp(named: app) {
                say(hindi ? "\(resolved) band kar diya, sir." : "\(resolved) closed, sir.")
            } else {
                say(hindi ? "Sir, \(resolved) chal hi nahi raha."
                          : "Sir, \(resolved) is not running.")
            }
            return
        }
        if !cmd.contains(" me kholo"), !cmd.contains(" mein kholo"),
           let app = appName(from: original, cmd: cmd, quit: false),
           SystemControl.appURL(named: app) != nil
            || SystemControl.isAppRunning(named: app) {
            let resolved = SystemControl.resolvedAppName(named: app)
            if SystemControl.launchApp(named: app) {
                say(opener(hindi: hindi) + (hindi ? " \(resolved) khol diya." : " Opening \(resolved)."))
            } else {
                say(hindi ? "Sir, \(resolved) khul nahi paya."
                          : "Sir, \(resolved) would not open.")
            }
            return
        }

        // v0.9.4 NO STUDIOS HIJACK EVER: Studios opens ONLY when
        // Jay explicitly asks. Every other command (search, verify,
        // research, learn, edit, photo, workflow) runs in the
        // background and reports back on the HUD - hands-free,
        // Jay never touches the MacBook mid-task.
        if cmd.contains("studios kholo") || cmd.contains("open studios")
            || cmd.contains("studio kholo") || cmd.contains("studios dikhao")
            || cmd.contains("studios open") {
            state.hudMode = .creativeStudio
            say(hindi ? "Studios khol diya, sir." : "Studios open, sir.")
            return
        }
        if cmd.contains("hud par wapas") || cmd.contains("back to hud")
            || cmd.contains("studios band") || cmd.contains("close studios") {
            state.hudMode = .command
            say(hindi ? "HUD par wapas aa gaya, sir." : "Back on the HUD, sir.")
            return
        }

        // v0.9.9 ONE MODE: Ultron removed. Asking for it explains, never switches.
        if cmd.contains("ultron") {
            say(hindi ? "Sir, Ultron mode hata diya hai — ab sirf Jarvis mode hai, storage bhi bacha."
                      : "Sir, Ultron mode has been removed — Jarvis mode only now, and the storage is reclaimed.")
            return
        }

        // Small talk.
        if cmd.contains("kaise ho") || cmd.contains("how are you") {
            say(hindi ? "Bilkul theek, sir. Aapke liye hazir hoon."
                      : "In excellent order, sir. At your service.")
            return
        }

        // Dangerous power actions first, before generic "band karo" (quit app).
        if cmd.contains("shutdown") || cmd.contains("shut down")
            || cmd.contains("band karo mac") || cmd.contains("mac band")
            || cmd.contains("mac ko band") || cmd.contains("laptop band") {
            requestConfirmation(
                title: "Shut down Mac",
                detail: "The Mac will shut down. Unsaved work in open apps may prompt or be lost.",
                prompt: hindi ? "Sir, Mac band kar dun? Haan boliye confirm karne ke liye, nahi cancel ke liye."
                              : "Sir, shall I shut down the Mac? Say yes to confirm, or no to cancel."
            ) { [weak self] in
                self?.say(SystemControl.shutdownMac())
            }
            return
        }
        if cmd.contains("restart") || cmd.contains("reboot") {
            requestConfirmation(
                title: "Restart Mac",
                detail: "The Mac will restart. Unsaved work in open apps may prompt or be lost.",
                prompt: hindi ? "Sir, Mac restart kar dun? Haan ya nahi?"
                              : "Sir, shall I restart the Mac? Yes or no?"
            ) { [weak self] in
                self?.say(SystemControl.restartMac())
            }
            return
        }
        // v0.9.5 SLEEP/LOCK ARE BASIC: automatic, no confirmation,
        // no Touch ID. Touch ID stays for delete/shutdown/restart/send.
        if hasWord(cmd, "sleep") || cmd.contains("mac ko sula") || cmd.contains("sula do mac")
            || cmd.contains("put my macbook to sleep") || cmd.contains("put the mac to sleep") {
            say(SystemControl.sleepMac())
            return
        }
        if cmd.contains("lock") {
            say(SystemControl.lockScreen())
            return
        }

        // Wi-Fi / Bluetooth before generic app quit ("wifi band karo").
        if cmd.contains("wifi") || cmd.contains("wi-fi") || cmd.contains("wi fi") {
            if let on = onOff(cmd) {
                say(SystemControl.setWiFi(on: on))
            } else {
                say(hindi ? "Sir, wifi on karun ya off?" : "Sir, Wi-Fi on or off?")
            }
            return
        }
        if cmd.contains("bluetooth") {
            if let on = onOff(cmd) {
                say(SystemControl.setBluetooth(on: on))
            } else {
                say(hindi ? "Sir, bluetooth on karun ya off?" : "Sir, Bluetooth on or off?")
            }
            return
        }

        // Volume / brightness. (Jarvis mute/unmute is handled above and
        // never touches system output volume — muting the Mac's output
        // here used to silence every later reply with no way to hear
        // the confirmation.)
        if cmd.contains("volume") || cmd.contains("awaz") || cmd.contains("awaaz") {
            if let number = firstNumber(in: cmd) {
                say(SystemControl.setVolume(percent: number))
            } else if cmd.contains("up") || cmd.contains("badhao") || cmd.contains("zyada")
                        || cmd.contains("tez") {
                say(SystemControl.adjustVolume(delta: 10))
            } else if cmd.contains("down") || cmd.contains("kam") || cmd.contains("dhire")
                        || cmd.contains("dheere") {
                say(SystemControl.adjustVolume(delta: -10))
            } else if let current = SystemControl.currentVolume() {
                say(hindi ? "Sir, volume abhi \(current) percent hai."
                          : "Volume is at \(current) percent, sir.")
            } else {
                say("Sir, I could not read the volume.")
            }
            return
        }
        if cmd.contains("brightness") || cmd.contains("roshni") {
            if cmd.contains("down") || cmd.contains("kam") || cmd.contains("ghatao") {
                say(SystemControl.adjustBrightness(delta: -25))
            } else {
                say(SystemControl.adjustBrightness(delta: 25))
            }
            return
        }

        // Screenshot.
        if cmd.contains("screenshot") || cmd.contains("screen shot") {
            say(SystemControl.takeScreenshot(folder: state.settings.screenshotFolder))
            return
        }

        // v0.9.0 pause/resume: "continue/aage bolo" resumes the
        // exact point where Jay interrupted, never restarts.
        let continuePhrases = ["continue", "aage bolo", "aage badho",
                               "wahi se", "phir se shuru karo wahi",
                               "bolte raho", "resume"]
        if continuePhrases.contains(where: { cmd.contains($0) }) {
            if voice?.resumeSpeaking() == true {
                return
            }
            say(hindi ? "Sir, kuch paused nahi hai. Boliye, kya karun?"
                      : "Nothing is paused, sir. What shall I do?")
            return
        }

        // v0.9.6 TEACH ANY TOPIC properly: one topic, short teach,
        // 5 questions one by one (TrainingEngine gate). Module
        // topics keep the built-in curriculum below.
        if !TrainingEngine.shared.isTeaching,
           let topic = genericTeachTopic(cmd: cmd, original: original) {
            state.hudMode = .command
            say(hindi ? "Sir, \(topic) seekhte hain — ek topic, phir sawaal. Material la raha hoon."
                      : "Sir, let us learn \(topic) — one topic, then questions. Fetching the material myself.")
            Task { [weak self] in
                let answer = await BrainEngine.shared.searchAnswer(
                    topic: topic, question: original, hindi: hindi)
                let reply = TrainingEngine.shared.startGenericTeaching(
                    topic: topic, content: answer.text, hindi: hindi)
                self?.say(reply)
            }
            return
        }

        // v0.9.0 training mode: lessons, quiz, Meisner partner.
        if let reply = TrainingEngine.shared.handleVoiceCommand(original) {
            say(reply)
            return
        }

        // v0.9.8 RANDOM DISCUSSION MODE: "random baat karte hain /
        // conspiracy discuss" starts fun back-and-forth on any
        // topic (conspiracy labelled unverified, claims vs
        // evidence). Hard commands escape; exit phrases end it.
        let discussionStart = ["random baat", "random discussion",
            "random shit", "conspiracy discuss", "conspiracy theory",
            "aise hi baat", "gappe", "bakwaas karte",
            "multiverse discuss", "universe discuss",
            "astrology discuss", "random topic"]
        if discussionStart.contains(where: { cmd.contains($0) }) {
            let topic: String
            if cmd.contains("conspiracy") || cmd.contains("flat earth")
                || cmd.contains("illuminati") || cmd.contains("area 51") {
                topic = "conspiracy theories"
            } else if cmd.contains("multiverse") {
                topic = "multiverse"
            } else if cmd.contains("universe") || cmd.contains("brahmand") {
                topic = "universe"
            } else if cmd.contains("astrology") || cmd.contains("jyotish")
                || cmd.contains("numerology") {
                topic = "astrology and numerology"
            } else if cmd.contains("finance") || cmd.contains("stock")
                || cmd.contains("mutual fund") {
                topic = "finance and markets"
            } else {
                topic = "random"
            }
            randomDiscussion = (topic: topic, turn: 0)
            state.hudMode = .command
            if topic == "random" {
                say(hindi
                    ? "Bilkul, sir — random baat karte hain. Topic chuno: conspiracy theories, multiverse, astrology, finance, space, ya jo mann kare. Main claim aur evidence alag rakhunga, maza pura hoga."
                    : "Absolutely, sir — random discussion it is. Pick a topic: conspiracy theories, the multiverse, astrology, finance, space, or anything you like. I will keep claims and evidence separate, and the fun intact.")
            } else {
                say(hindi
                    ? "Chalo sir, \(topic) pe random discussion shuru. Ek rule: claim aur evidence alag, unverified ko unverified bolenge. Tum apni pehli baat rakho — tumhe isme sabse ajeeb kya lagta hai?"
                    : "Let us begin, sir — random discussion on \(topic). One rule: claims and evidence stay separate, unverified stays labelled. You first — what strikes you as the strangest part?")
            }
            return
        }
        if var discussion = randomDiscussion {
            let exitPhrases = ["discussion band", "random band",
                "topic band", "normal mode", "baat band karo",
                "discussion khatam", "random khatam", "end discussion",
                "stop discussion"]
            if exitPhrases.contains(where: { cmd.contains($0) }) {
                randomDiscussion = nil
                say(hindi ? "Theek hai, sir. Random discussion band — normal mode."
                          : "Very well, sir. Random discussion closed — normal mode.")
                return
            }
            if cmd.contains("topic change") || cmd.contains("dusra topic")
                || cmd.contains("topic badlo") {
                discussion = (topic: "random", turn: 0)
                randomDiscussion = discussion
                say(hindi
                    ? "Topic badal diya, sir. Naya topic bolo — conspiracy, multiverse, astrology, finance, space, ya kuch bhi random."
                    : "Topic changed, sir. Name the new one — conspiracy, multiverse, astrology, finance, space, or anything random.")
                return
            }
            // Hard commands escape discussion and route normally.
            let hardMarkers = ["kholo", "open ", "sleep", "lock",
                "wifi", "bluetooth", "screenshot", "volume", "news",
                "khabrein", "mausam", "weather", "sikhao", "teach me",
                "script", "battery", "storage", "cache", "band karo"]
            if !hardMarkers.contains(where: { cmd.contains($0) }) {
                discussion.turn += 1
                randomDiscussion = discussion
                let topic = discussion.topic == "random"
                    ? original : discussion.topic
                if discussion.topic == "random" {
                    randomDiscussion = (topic: original,
                                        turn: discussion.turn)
                }
                state.hudMode = .command
                Task { [weak self] in
                    let answer = await BrainEngine.shared.discussionAnswer(
                        topic: topic, utterance: original,
                        hindi: hindi, turn: discussion.turn)
                    self?.say(String(answer.text.prefix(1200)))
                }
                return
            }
            randomDiscussion = nil
        }

        // Phase 5: conversational creative session (claims only while
        // active or on clear start phrases) and "ye wala" context
        // commands (front app / tab / Finder / clipboard / screen).
        if ConversationalCreativeEngine.shared.state.stage != .idle
            || cmd.contains("script banate") || cmd.contains("creative session")
            || cmd.contains("idea banate") || cmd.contains("idea discuss")
            || cmd.contains("discuss karte") || cmd.contains("script idea hai")
            || cmd.contains("ek idea hai") {
            Task { [weak self] in
                if let reply = await ConversationalCreativeEngine.shared.handleUtterance(original) {
                    self?.say(reply.text)
                }
            }
            return
        }
        let deictic = ["ye wala","yeh wala","ye wali","yeh wali","is video",
                       "is photo","is clip","this video","this photo",
                       "this clip","this one","ye video","ye photo",
                       "ye clip","screen par","saamne wala","saamne wali"]
        if deictic.contains(where: { cmd.contains($0) }) {
            say(hindi ? "Dekh raha hoon, sir — saamne kya hai."
                      : "Looking at what is in front of us, sir.")
            Task { [weak self] in
                if let reply = await ContextEngine.shared.handleVoiceCommand(original) {
                    self?.say(reply)
                } else {
                    self?.say("Sir, ye wala samajh nahi aaya — video/photo saamne kholke phir boliye.")
                }
            }
            return
        }

        // Phase 4: all-rounder brain, creative studio, workflow,
        // YouTube learning. Handlers return nil when not theirs.
        if case .none = YouTubeLearningStore.voiceIntent(from: original) {
            // not a YouTube-learning command; fall through
        } else {
            state.hudMode = .command  // v0.9.4 background, HUD result
            say(hindi ? "Ek minute, sir. Video seekh raha hoon." : "One moment, sir. Studying that video.")
            Task { [weak self] in
                let reply = await YouTubeLearningStore.shared.handleVoiceCommand(original)
                self?.say(reply)
            }
            return
        }
        if let reply = CreativeStudioEngine.shared.handleVoiceCommand(original) {
            state.hudMode = .command  // v0.9.4 background, HUD result
            say(reply)
            return
        }
        if let reply = WorkflowEngine.shared.handleVoiceCommand(original) {
            state.hudMode = .command  // v0.9.4 background, HUD result
            say(reply)
            return
        }
        // v0.9.7 LITERALLY-EVERYTHING KNOWLEDGE: AI progressions,
        // space, earth, riots, business, medical/first aid, roadmap.
        if BrainEngine.isKnowledgeDomain(original) {
            state.hudMode = .command
            say(hindi ? "Ek second, sir — basic jawab aur zaroorat padi to latest search karke la raha hoon."
                      : "One second, sir — basic answer first, and I will search the latest myself if needed.")
            Task { [weak self] in
                let answer = await BrainEngine.shared.knowledgeAnswer(
                    question: original, hindi: hindi)
                self?.say(String(answer.text.prefix(1200)))
            }
            return
        }

        // v0.9.5 CAPABILITY QUESTIONS: "how equipped are you in
        // editing / how much editing do you know" -> honest answer.
        if let reply = capabilityAnswer(cmd: cmd, hindi: hindi) {
            say(reply)
            return
        }

        // v0.9.5 RANDOM SEARCH + AUTO BROWSER: any topic search
        // Jarvis does ITSELF (Brain web/RSS fetch, browser opened
        // automatically only if fetch comes back empty) and reports
        // on the HUD. Never "open Chrome first / say tell me news".
        // Asset/music/YouTube searches keep their scout path below.
        if let topic = BrainEngine.searchTopic(from: original),
           !cmd.contains("sfx"), !cmd.contains("music"),
           !cmd.contains("sound"), !cmd.contains("youtube") {
            state.hudMode = .command
            say(hindi ? "Sir, \(topic) par khud search karke la raha hoon."
                      : "Searching for \(topic) myself, sir. One moment.")
            Task { [weak self] in
                let answer = await BrainEngine.shared.searchAnswer(
                    topic: topic, question: original, hindi: hindi)
                guard let self else { return }
                if answer.citations.isEmpty {
                    // Fetch empty -> open the browser search MYSELF.
                    var components = URLComponents(
                        string: "https://www.google.com/search")!
                    components.queryItems = [
                        URLQueryItem(name: "q", value: topic)]
                    if let url = components.url {
                        _ = SystemControl.openURL(url, inChrome: true)
                    }
                    self.say(String(answer.text.prefix(600)) + (hindi
                        ? " Maine browser me search khol bhi diya hai, sir."
                        : " I have also opened the search in the browser for you, sir."))
                } else {
                    self.say(String(answer.text.prefix(900)))
                }
            }
            return
        }

        if cmd.contains("khabrein") || cmd.contains("news")
            || cmd.contains("mausam") || cmd.contains("weather")
            || cmd.contains("trending") || cmd.contains("brain se")
            || cmd.hasPrefix("brain ") {
            // v0.9.3 NEWS STAYS ON HUD: never open Studios/centre,
            // briefing spoken here, interruptible by "stop".
            state.hudMode = .command
            say(hindi ? "Duniya bhar se taaza khabar la raha hoon, sir."
                      : "Fetching the latest from around the world, sir.")
            Task { [weak self] in
                if let reply = await BrainEngine.shared.handleVoiceCommand(original) {
                    self?.say(reply)
                }
            }
            return
        }

        // Fuzzy file finder (delete/open/edit a file by partial
        // name, type word, folder, recency — never exact filename).
        // Strict parse, so app/creative/health intents are not
        // stolen; placed before delegation so "downloads me
        // imagicaa video final cut me edit karo" finds the file
        // first, then delegates to the named editor.
        if let fileQuery = FuzzyFileFinder.parse(canonical: cmd) {
            handleFileQuery(fileQuery, hindi: hindi)
            return
        }

        // Phase 5.1: app delegation — explicit editor/Photos/app phrases
        // execute in Jay's Mac apps, not inside Jarvis.
        if let reply = AppDelegationRouter.shared.handleVoiceCommand(
            original, settings: state.settings) {
            say(reply)
            return
        }

        // Phase 3: browser/app access, licensed asset scout + cleanup,
        // photo studio. These handlers return nil for non-matching
        // intents so generic routing below still applies.
        if let reply = BrowserAssetVoice.handle(transcript: original) {
            if cmd.contains("sfx") || cmd.contains("music") || cmd.contains("asset")
                || cmd.contains("youtube") || cmd.contains("space saaf")
                || cmd.contains("final hai") {
                state.hudMode = .command  // v0.9.4 background, HUD result
            }
            say(reply)
            return
        }
        if let reply = PhotoStudioEngine.shared.handleVoiceCommand(original) {
            state.hudMode = .command  // v0.9.4 background, HUD result
            say(reply)
            return
        }

        // YouTube doubt answers / quiz (after fixed intents, before
        // generic fallback, so answers are saved into notes).
        if let reply = YouTubeLearningStore.shared.handleDoubtUtterance(original) {
            say(reply)
            return
        }

        // Phase 2: learning, edit studio, setup centre.
        if handlePhase2Intent(cmd: cmd, hindi: hindi) { return }

        // Simulator (before generic open/type).
        if let text = remainder(of: original, afterMarkers: [
            "simulator command ", "simulator ko bolo ", "simulator mein ",
            "simulator me ", "simulator pe ", "simulator par "
        ]) {
            typeIntoSimulator(text, hindi: hindi)
            return
        }
        if cmd.contains("simulator")
            && (cmd.contains("kholo") || cmd.contains("open") || cmd.contains("chalu")) {
            openSimulator(hindi: hindi)
            return
        }

        // Muse handoff.
        if let task = remainder(of: original, afterMarkers: [
            "Muse ko bolo ", "Muse ko bol do ", "Muse ko kaho ",
            "Muse se pucho ", "Muse se poochho ", "ask Muse ", "tell Muse "
        ]) {
            sendToClaude(task, hindi: hindi)
            return
        }

        // Dictation into the focused field.
        if let text = remainder(of: original, afterMarkers: [
            "dictate karo ", "dictate ", "type karo ", "type ", "likho ", "likh do "
        ]) {
            guard !text.isEmpty else {
                say(hindi ? "Sir, kya likhun?" : "Sir, what shall I type?")
                return
            }
            SystemControl.typeText(text)
            state.addLog(speaker: "SYSTEM",
                         text: "Typed \(text.count) characters into the frontmost app (needs Accessibility permission and a focused text field).")
            say(hindi ? "Likh diya, sir." : "Typed, sir.")
            return
        }

        // Deletion: file deletes were handled by the fuzzy finder
        // above (candidates + pick + confirm + Trash only). What
        // reaches here is a health-clean request ("delete useless
        // data / kachra hatao"): scan read-only, confirm from list.
        if cmd.contains("delete") || cmd.contains("remove") {
            let scores = fuzzyScores(cmd)
            if (scores[.healthScan] ?? 0) >= 3 || (scores[.healthClean] ?? 0) >= 3 {
                startHealthScan(hindi: hindi, cleanRequested: true)
                return
            }
            // Last resort: still never demand an exact filename —
            // offer the most recent files across the three folders.
            handleFileQuery(FileQuery(action: .delete, folder: nil,
                                      keywords: [], typeWord: nil,
                                      wantsLatest: true, wantsOldest: false,
                                      wantsBiggest: false, editorAppID: nil,
                                      mentionsFileOrFolder: true),
                            hindi: hindi)
            return
        }

        // Health / system information.
        if handleHealthIntent(cmd: cmd, hindi: hindi) { return }

        // Time / date.
        if cmd.contains("kitne baje") || hasWord(cmd, "time") || cmd.contains("samay") {
            speakTime(hindi: hindi)
            return
        }
        if hasWord(cmd, "date") || cmd.contains("tarikh") || cmd.contains("aaj ka din") {
            speakDate(hindi: hindi)
            return
        }

        // Open / switch / quit apps.
        if let app = appName(from: original, cmd: cmd, quit: true) {
            if SystemControl.quitApp(named: app) {
                say(hindi ? "\(app) band kar diya, sir." : "\(app) closed, sir.")
            } else {
                say(hindi ? "Sir, \(app) chal hi nahi raha, ya band nahi ho paya."
                          : "Sir, \(app) is not running, or would not quit.")
            }
            return
        }
        if let app = appName(from: original, cmd: cmd, quit: false) {
            if SystemControl.launchApp(named: app) {
                say(opener(hindi: hindi) + " Opening \(app).")
            } else {
                say(hindi
                    ? "Sir, \(app) naam ka app nahi mila. Naam check karke phir boliye."
                    : "Sir, I could not find an app called \(app). Please check the name.")
            }
            return
        }

        // Fuzzy intent engine: keyword/synonym scoring for natural
        // Hinglish+English phrasing the exact matchers above missed
        // ("scan my MacBook for useless data", "clean my MacBook",
        // "khabar sunao", "safari chalao"…). Strong match executes,
        // weak match asks a clarifying yes/no with the closest guess.
        if handleFuzzyIntent(original: original, cmd: cmd, hindi: hindi) {
            return
        }

        // Unknown: brain/local-LLM fallback when available, otherwise a
        // rotating clarifying question. Never guess-execute, and never
        // repeat the same canned apology (v0.6.0).
        handleUnknown(original: original, cmd: cmd, hindi: hindi)
    }

    // MARK: - Fuzzy file commands

    /// True when an utterance during a pending candidate pick is a
    /// fresh command rather than a pick, so the list is dropped.
    private func looksLikeNewCommand(_ cmd: String) -> Bool {
        let verbs: Set<String> = [
            "kholo", "open", "delete", "scan", "clean", "saaf", "batao",
            "chalao", "band", "mute", "unmute", "screenshot", "likho",
            "sunao", "dikhao", "edit", "battery", "storage", "news",
            "khabrein", "mausam", "weather", "help", "volume", "wifi",
            "bluetooth", "shutdown", "restart", "sleep", "lock"
        ]
        let tokens = Set(cmd.split(separator: " ").map(String.init))
        return !tokens.intersection(verbs).isEmpty
    }

    /// Searches, presents top <=5 candidates numbered (typed +
    /// spoken), and parks them for Jay's pick. A single strong
    /// match still goes through pick/confirm for delete; open/edit
    /// with one candidate executes immediately.
    private func handleFileQuery(_ query: FileQuery, hindi: Bool) {
        // "Downloads folder kholo" with no file hint = open folder.
        if query.action == .open, query.keywords.isEmpty,
           query.typeWord == nil, let folder = query.folder,
           let folderURL = folder.url {
            NSWorkspace.shared.open(folderURL)
            say(hindi ? "\(folder.label) folder khol diya, sir."
                      : "Opened the \(folder.label) folder, sir.")
            return
        }
        let candidates = FuzzyFileFinder.search(query)
        let whereText = query.folder?.label ?? "Downloads, Desktop, Documents"
        guard !candidates.isEmpty else {
            say(hindi
                ? "Sir, \(whereText) me kuch mila hi nahi. Folder khaali lag raha hai — doosra folder bolke try kijiye."
                : "Sir, nothing found in \(whereText). Try naming another folder.")
            return
        }
        if candidates.count == 1, query.action != .delete {
            executeFileAction(query.action, candidate: candidates[0],
                              editorAppID: query.editorAppID, hindi: hindi)
            return
        }
        pendingFileSelection = PendingFileSelection(
            candidates: candidates, action: query.action,
            editorAppID: query.editorAppID, hindi: hindi,
            expiresAt: Date().addingTimeInterval(120))
        let actionWord: String
        switch query.action {
        case .delete: actionWord = hindi ? "delete" : "delete"
        case .open: actionWord = hindi ? "kholna" : "open"
        case .edit: actionWord = hindi ? "edit" : "edit"
        }
        let weakMatch = !query.keywords.isEmpty
            && (candidates.first?.score ?? 0) < 15
        let intro = hindi
            ? (weakMatch
                ? "Sir, exact naam nahi mila, par ye closest hain \(whereText) me. Kaunsi file \(actionWord) karu? Number boliye:"
                : "Sir, \(whereText) me ye mili. Kaunsi file \(actionWord) karu? Number boliye — pehla, dusra, ya naam:")
            : (weakMatch
                ? "Sir, no exact name match, but these are closest in \(whereText). Which one shall I \(actionWord)? Say the number:"
                : "Sir, found these in \(whereText). Which one shall I \(actionWord)? Say the number — first, second — or the name:")
        let list = candidates.enumerated()
            .map { "\($0.offset + 1). \($0.element.spokenDescription)" }
            .joined(separator: "\n")
        say(intro + "\n" + list)
    }

    /// Executes Jay's pick. Delete always confirms first (spoken
    /// yes/no) and moves to Trash only — never permanent. Open uses
    /// NSWorkspace; edit delegates to the editor app for video/photo
    /// (named editor wins), else opens with the default app.
    private func executeFileAction(_ action: FileAction,
                                   candidate: FileCandidate,
                                   editorAppID: String?,
                                   hindi: Bool) {
        switch action {
        case .delete:
            requestConfirmation(
                title: "Move to Trash: \(candidate.name)",
                detail: "\(candidate.spokenDescription) will move to the Trash (not permanent deletion).",
                prompt: hindi
                    ? "Sir, \(candidate.name) Trash me bhej dun? Haan ya nahi?"
                    : "Sir, move \(candidate.name) to the Trash? Yes or no?",
                alwaysConfirm: true,
                risk: .moderate
            ) { [weak self] in
                var trashedURL: NSURL?
                do {
                    try FileManager.default.trashItem(
                        at: candidate.url, resultingItemURL: &trashedURL)
                    self?.say(hindi
                        ? "Ho gaya, sir. \(candidate.name) Trash me bhej di. Galti ho to Trash se wapas mil jayegi."
                        : "Done, sir. \(candidate.name) is in the Trash — recoverable from there if needed.")
                } catch {
                    self?.say(hindi
                        ? "Sir, \(candidate.name) Trash me nahi ja payi: \(error.localizedDescription)"
                        : "Sir, could not move \(candidate.name) to the Trash: \(error.localizedDescription)")
                }
            }
        case .open:
            if NSWorkspace.shared.open(candidate.url) {
                say(hindi ? "\(candidate.name) khol diya, sir."
                          : "Opened \(candidate.name), sir.")
            } else {
                say(hindi
                    ? "Sir, \(candidate.name) khul nahi payi. Finder me dikha dun?"
                    : "Sir, \(candidate.name) would not open.")
            }
        case .edit:
            let ext = candidate.url.pathExtension.lowercased()
            let videoExts: Set<String> = ["mov", "mp4", "mkv", "avi",
                                          "webm", "m4v"]
            let photoExts: Set<String> = ["jpg", "jpeg", "png", "heic",
                                          "webp", "gif", "tiff"]
            if videoExts.contains(ext) || editorAppID != nil {
                let reply = AppDelegationRouter.shared.open(
                    category: .videoEdit, files: [candidate.url],
                    explicitAppID: editorAppID, settings: state.settings)
                say("\(candidate.name): \(reply)")
            } else if photoExts.contains(ext) {
                let reply = AppDelegationRouter.shared.open(
                    category: .photoEdit, files: [candidate.url],
                    explicitAppID: nil, settings: state.settings)
                say("\(candidate.name): \(reply)")
            } else if NSWorkspace.shared.open(candidate.url) {
                say(hindi
                    ? "\(candidate.name) edit ke liye khol diya, sir."
                    : "Opened \(candidate.name) for editing, sir.")
            } else {
                say(hindi ? "Sir, \(candidate.name) khul nahi payi."
                          : "Sir, \(candidate.name) would not open.")
            }
        }
    }

    private func speakTime(hindi: Bool) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en-IN")
        formatter.dateFormat = "h:mm a"
        say(hindi ? "Sir, abhi \(formatter.string(from: Date())) baje hain."
                  : "It is \(formatter.string(from: Date())), sir.")
    }

    private func speakDate(hindi: Bool) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en-IN")
        formatter.dateFormat = "EEEE, d MMMM yyyy"
        say(hindi ? "Sir, aaj \(formatter.string(from: Date())) hai."
                  : "Today is \(formatter.string(from: Date())), sir.")
    }

    // MARK: - Fuzzy intent engine (v0.6.0)
    //
    // Keyword/synonym scoring, Hinglish + English. This table is mirrored
    // by the Python simulation used to tune it (Jay's exact phrases,
    // merged fragments and negatives all pass there); keep them in sync.
    // Single words match whole tokens, phrases match as substrings of the
    // normalized command. Strong match executes the SAME allowlisted
    // actions as the exact matchers; weak match only asks a clarifying
    // yes/no with the closest guess; destructive clean still goes
    // through the confirmation-gated cache flow, scan is read-only.

    private enum FuzzyIntent: String, CaseIterable {
        case healthScan, healthClean, battery, storage, news, weather
        case script, time, date, openApp, runningApps, screenshot
    }

    private static let fuzzyKeywordTable: [FuzzyIntent: [(String, Int)]] = [
        .healthScan: [("scan", 3), ("scanning", 3), ("checkup", 3),
                      ("check up", 3), ("health check", 3), ("useless", 3),
                      ("kachra", 3), ("kachara", 3), ("junk", 3),
                      ("faltu", 3), ("garbage", 3), ("bekaar", 2),
                      ("bekar", 2), ("unnecessary", 2), ("data", 2),
                      ("files", 1), ("file", 1), ("macbook", 1), ("mac", 1),
                      ("laptop", 1), ("system", 1), ("space", 1),
                      ("disk", 2), ("storage", 1), ("check karo", 2),
                      ("check kar", 2), ("dekho", 1), ("jaanch", 3),
                      ("janach", 3), ("diagnose", 2), ("problem", 1)],
        .healthClean: [("clean", 3), ("cleanup", 3), ("clean up", 3),
                       ("saaf", 3), ("safai", 3), ("clear karo", 2),
                       ("clear kar", 2), ("khali karo", 2),
                       ("khali kar", 2), ("space banao", 2), ("kachra", 2),
                       ("delete", 1), ("hatao", 1),
                       ("useless", 2), ("junk", 2), ("faltu", 2),
                       ("cache", 2), ("macbook", 1), ("mac", 1),
                       ("laptop", 1), ("data", 1), ("storage", 1),
                       ("space", 1), ("files", 1)],
        .battery: [("battery", 3), ("charge", 2), ("charging", 2),
                   ("charger", 1), ("percent bacha", 2),
                   ("kitni bachi", 2), ("kitna bacha", 1)],
        .storage: [("storage", 3), ("disk space", 3), ("space kitna", 3),
                   ("kitna space", 3), ("kitni space", 3),
                   ("free space", 3), ("gb free", 2), ("space bacha", 2),
                   ("storage bacha", 3), ("kitna bacha", 1), ("disk", 1),
                   ("space", 1)],
        .news: [("news", 3), ("khabrein", 3), ("khabar", 3),
                ("headlines", 3), ("headline", 3), ("taaza khabar", 3),
                ("aaj ki khabar", 3), ("samachar", 3)],
        .weather: [("weather", 3), ("mausam", 3), ("baarish", 2),
                   ("barish", 2), ("temperature", 2), ("garmi", 1),
                   ("thand", 1), ("rain", 2)],
        .script: [("script", 3), ("skit", 3), ("screenplay", 3),
                  ("reel idea", 3), ("idea", 2), ("caption", 2),
                  ("rap", 2), ("shayari", 2), ("kahani", 2),
                  ("scene", 1), ("dialogue", 2), ("dialogues", 2)],
        .time: [("time", 3), ("kitne baje", 3), ("baje hain", 2),
                ("samay", 3), ("ghadi", 2), ("clock", 2)],
        .date: [("date", 3), ("tarikh", 3), ("tareekh", 3),
                ("aaj ka din", 3), ("kaun sa din", 2), ("konsa din", 2)],
        .openApp: [("kholo", 3), ("khol do", 3), ("open", 3),
                   ("chalao", 3), ("chala do", 3), ("launch", 3),
                   ("start karo", 2), ("chalu karo", 2),
                   ("switch to", 2), ("app", 1)],
        .runningApps: [("running apps", 3), ("kaun se apps", 3),
                       ("konse apps", 3), ("apps chal rahe", 3),
                       ("app chal rahe", 3), ("kya chal raha hai", 2),
                       ("open apps", 2), ("apps batao", 2)],
        .screenshot: [("screenshot", 3), ("screen shot", 3),
                      ("screen capture", 3), ("photo lo screen", 2)]
    ]

    /// Normalized tokens for scoring: lowercase, punctuation dropped,
    /// "mac book" folded to "macbook".
    private func fuzzyTokens(_ cmd: String) -> (normalized: String, tokens: Set<String>) {
        var normalized = cmd.lowercased()
            .replacingOccurrences(of: "mac book", with: "macbook")
        normalized = String(normalized.map { character in
            (character.isLetter || character.isNumber || character == " ")
                ? character : " "
        })
        let words = normalized.split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        return (words.joined(separator: " "), Set(words))
    }

    private func fuzzyScores(_ cmd: String) -> [FuzzyIntent: Int] {
        let (normalized, rawTokens) = fuzzyTokens(cmd)
        var tokens = rawTokens
        // ASR mis-hearing Jay hit live: "Can my MacBook…" for
        // "Scan my MacBook…" — "can" next to a Mac/data word counts
        // as a weak "scan".
        if tokens.contains("can"),
           !tokens.intersection(["macbook", "mac", "laptop", "data", "storage"]).isEmpty {
            tokens.insert("scan")
        }
        var scores: [FuzzyIntent: Int] = [:]
        for intent in FuzzyIntent.allCases {
            var score = 0
            for (keyword, weight) in Self.fuzzyKeywordTable[intent] ?? [] {
                if keyword.contains(" ") {
                    if normalized.contains(keyword) { score += weight }
                } else if tokens.contains(keyword) {
                    score += weight
                } else if keyword.count >= 5 {
                    // Typo/ASR tolerance: a token within edit
                    // distance 1-2 or phonetically equal counts at
                    // reduced weight ("clen"->clean, "bateri" is
                    // canonicalised earlier, "skript"->script).
                    var bestSimilarity = 0.0
                    for token in tokens where token.count >= 4 {
                        bestSimilarity = max(
                            bestSimilarity,
                            FuzzyFileFinder.tokenSimilarity(token, keyword))
                    }
                    if bestSimilarity >= 0.65 {
                        score += max(1, Int((Double(weight)
                            * bestSimilarity).rounded()))
                    }
                }
            }
            scores[intent] = score
        }
        // Creative context ("script mein macbook saaf karne ka scene")
        // is writing, not cleaning; "clean mode" is a persona, not a mop.
        let creativeContext: Set<String> = ["script", "skit", "scene",
                                            "reel", "idea", "caption",
                                            "dialogue", "dialogues", "kahani"]
        if !tokens.intersection(creativeContext).isEmpty {
            scores[.healthScan] = max(0, (scores[.healthScan] ?? 0) - 4)
            scores[.healthClean] = max(0, (scores[.healthClean] ?? 0) - 4)
        }
        if tokens.contains("mode") {
            scores[.healthClean] = 0
        }
        // Storage-info phrasing ("storage kitna bacha hai") is a query,
        // not a clean/scan, unless clean/scan words are also present.
        if (scores[.storage] ?? 0) >= 3,
           tokens.intersection(["clean", "saaf", "scan", "useless",
                                "kachra", "junk", "faltu"]).isEmpty {
            scores[.healthScan] = min(scores[.healthScan] ?? 0, 2)
            scores[.healthClean] = min(scores[.healthClean] ?? 0, 2)
        }
        // v0.8.0 NO SCAN SPAM: health/battery/storage ONLY on an
        // explicit word. Weak context words (data, laptop, check
        // karo, space) alone must never start a scan or a
        // battery/storage report after an unrelated command.
        let explicitScan: Set<String> = ["scan", "scanning", "checkup",
            "useless", "kachra", "kachara", "junk", "faltu", "garbage",
            "jaanch", "janach", "diagnose"]
        if tokens.intersection(explicitScan).isEmpty
            && !normalized.contains("health check")
            && !normalized.contains("check up") {
            scores[.healthScan] = 0
        }
        let explicitClean: Set<String> = ["clean", "cleanup", "saaf",
            "safai", "cache"]
        if tokens.intersection(explicitClean).isEmpty
            && !normalized.contains("clean up") {
            scores[.healthClean] = 0
        }
        if !tokens.contains("battery") && !normalized.contains("percent bacha") {
            scores[.battery] = 0
        }
        if tokens.intersection(["storage", "disk"]).isEmpty
            && !normalized.contains("free space")
            && !normalized.contains("space kitna")
            && !normalized.contains("kitna space") {
            scores[.storage] = 0
        }
        return scores
    }

    /// Returns true when the fuzzy engine executed or asked a clarifying
    /// yes/no. Thresholds (tuned in simulation): execute at score >= 4
    /// with a margin, or a lone strong keyword (3, margin >= 2); ask
    /// with the closest guess at score >= 2.
    private func handleFuzzyIntent(original: String, cmd: String,
                                   hindi: Bool) -> Bool {
        let scores = fuzzyScores(cmd)
        let ranked = FuzzyIntent.allCases
            .map { ($0, scores[$0] ?? 0) }
            .sorted { $0.1 > $1.1 }
        guard let best = ranked.first, best.1 >= 1 else { return false }
        let second = ranked.count > 1 ? ranked[1].1 : 0
        // A lone weak signal still earns a best-guess clarification
        // (never a canned apology); ties fall through to unknown.
        if best.1 == 1, second >= 1 { return false }
        let strong = (best.1 >= 4 && (best.1 - second >= 1 || best.1 >= 6))
            || (best.1 == 3 && best.1 - second >= 2)
        state.addLog(speaker: "SYSTEM",
                     text: "Fuzzy intent: \(best.0.rawValue) score \(best.1) "
                        + "(second \(second)) for \"\(original)\" — "
                        + (strong ? "executing" : "asking clarification"))
        if strong {
            executeFuzzy(best.0, original: original, cmd: cmd, hindi: hindi)
        } else {
            let guess = fuzzyGuessLabel(best.0, hindi: hindi)
            requestConfirmation(
                title: "Clarify command",
                detail: "Closest guess for \"\(original)\": \(best.0.rawValue). "
                    + "Nothing runs unless Jay says yes; a fresh full command "
                    + "drops the guess and routes normally.",
                prompt: hindi ? "\(guess), sir? Haan ya nahi?"
                              : "\(guess), sir? Yes or no?",
                alwaysConfirm: true,
                risk: .safe
            ) { [weak self] in
                self?.executeFuzzy(best.0, original: original, cmd: cmd,
                                   hindi: hindi)
            }
        }
        return true
    }

    private func fuzzyGuessLabel(_ intent: FuzzyIntent, hindi: Bool) -> String {
        switch intent {
        case .healthScan:
            return hindi ? "Mac scan karu" : "Shall I scan the Mac"
        case .healthClean:
            return hindi ? "Mac clean karne se pehle scan karke confirm karu"
                         : "Shall I scan first and confirm before cleaning the Mac"
        case .battery:
            return hindi ? "Battery batau" : "Shall I check the battery"
        case .storage:
            return hindi ? "Storage batau" : "Shall I check the storage"
        case .news:
            return hindi ? "Khabrein sunau" : "Shall I fetch the news"
        case .weather:
            return hindi ? "Mausam batau" : "Shall I check the weather"
        case .script:
            return hindi ? "Script banate hain, shuru karu"
                         : "Shall we start a script"
        case .time:
            return hindi ? "Time batau" : "Shall I tell the time"
        case .date:
            return hindi ? "Aaj ki date batau" : "Shall I tell today's date"
        case .openApp:
            return hindi ? "Koi app kholu" : "Shall I open an app"
        case .runningApps:
            return hindi ? "Chal rahe apps batau"
                         : "Shall I list the running apps"
        case .screenshot:
            return hindi ? "Screenshot lu" : "Shall I take a screenshot"
        }
    }

    /// Executes a fuzzy-matched intent through the same allowlisted
    /// paths as exact routing. Clean stays confirmation-gated; scan is
    /// read-only.
    private func executeFuzzy(_ intent: FuzzyIntent, original: String,
                              cmd: String, hindi: Bool) {
        switch intent {
        case .healthScan:
            startHealthScan(hindi: hindi, cleanRequested: false)
        case .healthClean:
            // Scan + list + spoken confirmation before anything moves
            // to Trash (existing health flow).
            startCacheClean(hindi: hindi)
        case .battery:
            _ = handleHealthIntent(cmd: "battery", hindi: hindi)
        case .storage:
            _ = handleHealthIntent(cmd: "storage", hindi: hindi)
        case .news, .weather:
            askBrain(original, hindi: hindi)
        case .script:
            state.hudMode = .command  // v0.9.4 background, HUD result
            Task { [weak self] in
                if let reply = await ConversationalCreativeEngine.shared
                    .handleUtterance(original) {
                    self?.say(reply.text)
                } else if let self {
                    self.say(ConversationalCreativeEngine.shared
                        .startSession().text)
                }
            }
        case .time:
            speakTime(hindi: hindi)
        case .date:
            speakDate(hindi: hindi)
        case .openApp:
            if let app = appName(from: original, cmd: cmd, quit: false) {
                if SystemControl.launchApp(named: app) {
                    say(opener(hindi: hindi) + " Opening \(app).")
                } else {
                    say(hindi
                        ? "Sir, \(app) naam ka app nahi mila. Naam check karke phir boliye."
                        : "Sir, I could not find an app called \(app). Please check the name.")
                }
            } else {
                say(hindi ? "Kaun sa app kholu, sir? Naam boliye."
                          : "Which app shall I open, sir?")
            }
        case .runningApps:
            let names = Array(Set(NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular }
                .compactMap { $0.localizedName })).sorted()
            if names.isEmpty {
                say(hindi ? "Sir, koi app chal raha nahi dikh raha."
                          : "No apps appear to be running, sir.")
            } else {
                let preview = names.prefix(8).joined(separator: ", ")
                say(hindi
                    ? "Sir, \(names.count) apps chal rahe hain: \(preview)."
                    : "\(names.count) apps running, sir: \(preview).")
            }
        case .screenshot:
            say(SystemControl.takeScreenshot(folder: state.settings.screenshotFolder))
        }
    }

    /// Brain/local-LLM path shared by news/weather fuzzy matches and
    /// unknown questions. Speaks an ack first, then the answer.
    private func askBrain(_ original: String, hindi: Bool) {
        state.hudMode = .command  // v0.9.3 stay on HUD
        say(hindi ? "Ek minute, sir. Khud dekh ke batata hoon."
                  : "One moment, sir. Checking that myself.")
        Task { [weak self] in
            let answer = await BrainEngine.shared.ask(original)
            self?.say(String(answer.text.prefix(900)))
        }
    }

    /// True when the local brain can actually answer (model on disk /
    /// server running), so unknowns don't get a repeated
    /// "model not downloaded" speech.
    private func brainAvailable() -> Bool {
        LocalLLMManager.shared.refreshStatus()
        let status = LocalLLMManager.shared.status
        return status == .running || status == .ready
    }

    /// Unknown command: question-like or brain-available utterances go
    /// to the brain; everything else gets a rotating clarifying
    /// question that echoes what was heard. The same line is never
    /// repeated consecutively.
    private func handleUnknown(original: String, cmd: String, hindi: Bool) {
        state.addLog(speaker: "SYSTEM",
                     text: "Unrecognised command: \(original)")
        let questionMarkers = ["kyun", "kyu", "kaise", "kya hai", "kya hota",
                               "what", "why", "how", "explain", "samjhao",
                               "matlab", "meaning"]
        let isQuestion = questionMarkers.contains { cmd.contains($0) }
        let wordCount = cmd.split(whereSeparator: { $0.isWhitespace }).count
        // v0.9.5: search/question unknowns go to Brain search
        // itself (live web/RSS), never help text. Brain availability
        // of the LOCAL model no longer gates live search.
        if isQuestion || wordCount >= 3
            || BrainEngine.searchTopic(from: original) != nil {
            askBrain(original, hindi: hindi)
            return
        }
        // v0.9.1: short, no scan/battery suggestion ever.
        let variants: [String]
        if hindi {
            variants = [
                "Samjha nahi, sir. Ek baar aur boliye.",
                "Sir, ye pakad nahi paya. Thoda aur saaf boliye."
            ]
        } else {
            variants = [
                "Did not catch that, sir. Once more, please.",
                "Unclear, sir. Please say that again."
            ]
        }
        var reply = variants[unknownVariantIndex % variants.count]
        unknownVariantIndex += 1
        if reply == lastUnknownReply {
            reply = variants[unknownVariantIndex % variants.count]
            unknownVariantIndex += 1
        }
        lastUnknownReply = reply
        say(reply)
    }

    /// Mute/unmute intent, checked before every generic intent.
    /// Returns true = mute (text-only), false = unmute (voice + text),
    /// nil = not a mute command. Mirrored in the Python simulation.
    private func voiceMuteIntent(_ cmd: String) -> Bool? {
        let (normalized, tokens) = fuzzyTokens(cmd)
        let unmutePhrases = ["unmute", "bolna shuru", "bolna chalu",
                             "bolna start", "awaaz on", "awaz on",
                             "voice on", "mute hatao", "chup mat raho",
                             "bol sakte ho", "awaaz chalu", "awaz chalu"]
        if unmutePhrases.contains(where: { normalized.contains($0) })
            || normalized == "bolo" || normalized == "bolo jarvis"
            || normalized == "jarvis bolo" {
            return false
        }
        // Negation: "mute mat karo" is not a mute request.
        if tokens.contains("mat") || tokens.contains("nahi") {
            return nil
        }
        let mutePhrases = ["mute ho jao", "mute karo", "mute kar do",
                           "chup karo", "chup ho jao", "chup ho ja",
                           "chup raho", "bolna band", "awaaz band",
                           "awaz band", "voice off", "awaaz off",
                           "awaz off", "voice band"]
        if mutePhrases.contains(where: { normalized.contains($0) })
            || normalized == "mute" || normalized == "chup"
            || tokens.contains("mute") {
            return true
        }
        // Mis-heard mute ("myut" is canonicalised; catch near misses
        // like "mut"/"mutes" only next to a command verb, so random
        // speech never silences Jarvis).
        let commandVerbs: Set<String> = ["karo", "kar", "ho", "jao",
                                         "raho", "please"]
        if !tokens.intersection(commandVerbs).isEmpty,
           tokens.contains(where: {
               FuzzyFileFinder.levenshtein($0, "mute") <= 1 && $0 != "mute"
           }) {
            return true
        }
        return nil
    }

    // MARK: - Confirmation

    func confirmPending() {
        guard let pending = state.pendingConfirmation else {
            say("Nothing is awaiting confirmation, sir.")
            return
        }
        state.pendingConfirmation = nil
        state.assistantState = .idle
        state.addLog(speaker: "SYSTEM", text: "Confirmed: \(pending.title)")
        if pending.risk == .dangerous {
            // Interim voiceprint safeguard: dangerous actions also need
            // Touch ID / device password until speaker verification is wired.
            say("Touch ID se confirm kijiye, sir.")
            StepUpAuth.authenticate(reason: "Confirm: \(pending.title)") { [weak self] ok in
                guard let self else { return }
                if ok {
                    self.state.addLog(speaker: "SYSTEM",
                                      text: "Step-up auth passed: \(pending.title)")
                    pending.action()
                } else {
                    self.state.addLog(speaker: "SYSTEM",
                                      text: "Step-up auth failed/cancelled: \(pending.title)")
                    self.say("Authentication nahi hua, sir. Kuch nahi kiya.")
                }
            }
        } else {
            pending.action()
        }
    }

    func cancelPending() {
        guard let pending = state.pendingConfirmation else {
            say("Nothing is awaiting confirmation, sir.")
            return
        }
        state.pendingConfirmation = nil
        state.assistantState = .idle
        state.addLog(speaker: "SYSTEM", text: "Cancelled: \(pending.title)")
        say("Cancelled, sir. Nothing done.")
    }

    private func requestConfirmation(title: String,
                                     detail: String,
                                     prompt: String,
                                     alwaysConfirm: Bool = false,
                                     risk: CommandRisk = .dangerous,
                                     action: @escaping () -> Void) {
        if !alwaysConfirm && !state.settings.confirmDangerous {
            // Jay explicitly disabled confirmation in Settings; still audit it.
            state.addLog(speaker: "SYSTEM",
                         text: "Dangerous action run without confirmation (confirmDangerous is off): \(title)")
            action()
            return
        }
        state.pendingConfirmation = PendingConfirmation(title: title,
                                                        detail: detail,
                                                        risk: risk,
                                                        action: action)
        state.assistantState = .confirming
        say(prompt)
    }

    // MARK: - Health intents

    /// Returns true when the command was a health/system query.
    private func handleHealthIntent(cmd: String, hindi: Bool) -> Bool {
        if cmd.contains("duplicate") || cmd.contains("do copy") || cmd.contains("same file") {
            let dups = HealthModule.duplicates(state: state)
            if dups.isEmpty {
                say(hindi ? "Sir, pehle bade files scan kijiye, phir duplicates milenge."
                          : "No duplicate candidates yet, sir. Ask for largest files first.")
            } else {
                let total = dups.reduce(Int64(0)) { $0 + $1.sizeBytes }
                say("Sir, \(dups.count) duplicate candidates mile, kul \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)). List screen par hai; delete karne se pehle aap confirm karenge.")
            }
            return true
        }
        if cmd.contains("weekly report") || cmd.contains("health report")
            || cmd.contains("report banao") {
            if let url = HealthModule.weeklyReport(state: state) {
                say("Health report ready hai, sir: \(url.path)")
            } else {
                say("Report nahi ban payi, sir. Log check kijiye.")
            }
            return true
        }
        if cmd.contains("battery") {
            let info = HealthModule.battery()
            if info.percent == nil {
                say("Sir, I could not read the battery. \(info.summary)")
            } else {
                say(hindi ? "Sir, battery \(info.summary) hai."
                          : "Battery: \(info.summary), sir.")
            }
            return true
        }
        if cmd.contains("cache") {
            // v0.9.1: a QUESTION about cache = size report ONLY.
            // Deletion flow ONLY on explicit clear/delete words.
            let clearWords = ["clear", "delete", "saaf", "hatao",
                              "remove", "khali", "udao", "clean"]
            if clearWords.contains(where: { cmd.contains($0) }) {
                startCacheClean(hindi: hindi)
            } else {
                reportCacheSize(hindi: hindi)
            }
            return true
        }
        if cmd.contains("largest") || cmd.contains("bade files") || cmd.contains("badi files")
            || cmd.contains("sabse bade") || cmd.contains("big files") {
            say(hindi ? "Sabse badi files dhoondh raha hoon, sir. List HUD par aayegi."
                      : "Scanning for your largest files, sir. The list will appear on the HUD.")
            HealthModule.largestFiles(state: state)
            return true
        }
        if cmd.contains("purani files") || cmd.contains("purane files")
            || cmd.contains("stale") || cmd.contains("unused files") {
            say(hindi ? "Purani files dhoondh raha hoon, sir. List HUD par aayegi."
                      : "Scanning for stale files, sir. The list will appear on the HUD.")
            HealthModule.staleFiles(state: state)
            return true
        }
        if cmd.contains("storage") || cmd.contains("disk space")
            || cmd.contains("space kitna") || cmd.contains("kitna space") {
            let info = HealthModule.storage()
            let free = String(format: "%.1f", info.freeGB)
            let total = String(format: "%.1f", info.totalGB)
            let used = String(format: "%.0f", info.usedPercent)
            say(hindi
                ? "Sir, \(total) GB me se \(free) GB khaali hai, \(used) percent bhara hai."
                : "Storage, sir: \(free) GB free of \(total) GB, \(used) percent used.")
            return true
        }
        if cmd.contains("performance") || cmd.contains("slow kyun") || cmd.contains("slow kyu")
            || cmd.contains("mac slow") || cmd.contains("slow hai") {
            HealthModule.refresh(state: state)
            let health = state.health
            var parts: [String] = []
            if let top = health.topProcesses.first {
                parts.append("heaviest process is \(top.name) at \(String(format: "%.0f", top.cpuPercent)) percent CPU")
            }
            if let suggestion = health.suggestions.first {
                parts.append(suggestion)
            }
            let detail = parts.isEmpty
                ? "refreshing the full picture on the HUD now"
                : parts.joined(separator: "; ")
            say(hindi ? "Sir, check kar raha hoon — \(detail)."
                      : "Checking, sir — \(detail). Full report on the HUD.")
            return true
        }
        if cmd.contains("health") {
            HealthModule.refresh(state: state)
            let battery = HealthModule.battery()
            let storage = HealthModule.storage()
            say("Health report, sir. Battery \(battery.summary). "
                + "\(String(format: "%.1f", storage.freeGB)) GB free of "
                + "\(String(format: "%.1f", storage.totalGB)) GB. "
                + "Full details on the HUD.")
            return true
        }
        return false
    }


    /// Existing confirmation-gated clean flow: scan caches read-only,
    /// list them, and only move to Trash after Jay's spoken/tapped yes
    /// (alwaysConfirm, Trash-only, never permanent). Fuzzy "clean my
    /// MacBook / kachra saaf karo" lands here too — a clean request
    /// never deletes anything without this confirmation.
    /// v0.9.1: cache size question — report only, never propose
    /// deletion, never confirmation/Touch ID.
    private func reportCacheSize(hindi: Bool) {
        say(hindi ? "Cache size check kar raha hoon, sir."
                  : "Checking cache size, sir.")
        Task { [weak self] in
            let items = await Task.detached(priority: .utility) {
                HealthModule.cacheItems()
            }.value
            guard let self else { return }
            let bytes = items.reduce(Int64(0)) { $0 + $1.sizeBytes }
            let size = ByteCountFormatter.string(
                fromByteCount: bytes, countStyle: .file)
            self.say(hindi
                ? "Sir, cache total \(size) hai, \(items.count) folders me."
                : "Cache totals \(size) across \(items.count) folders, sir.")
        }
    }

    private func startCacheClean(hindi: Bool) {
        // HealthModule.clearCaches only scans and hands back the safe
        // list; nothing is deleted until Jay confirms here, and then
        // trashItems moves items to the Trash (never permanent).
        say(hindi ? "Caches check kar raha hoon, sir. List taiyaar karke confirm karunga."
                  : "Scanning caches, sir. I will confirm the list with you before touching anything.")
        HealthModule.clearCaches(state: state) { [weak self] items in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard !items.isEmpty else {
                    self.say(hindi ? "Sir, clear karne layak bada cache nahi mila."
                                   : "Sir, no clearable cache of any size was found.")
                    return
                }
                let bytes = items.reduce(Int64(0)) { $0 + $1.sizeBytes }
                let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                let preview = items.prefix(5).map { "\($0.name) (\($0.displaySize))" }
                    .joined(separator: ", ")
                self.requestConfirmation(
                    title: "Clear \(items.count) cache items (\(size))",
                    detail: "These move to the Trash, not permanent deletion. Space frees when the Trash is emptied. Close editors first. Items: \(preview)",
                    prompt: hindi
                        ? "Sir, \(items.count) cache items mile, total \(size). Trash me bhej dun? Haan ya nahi?"
                        : "Sir, \(items.count) cache items found, totalling \(size). Shall I move them to the Trash? Yes or no?",
                    alwaysConfirm: true,
                    // v0.9.6 cache clear: confirm phrase ONLY,
                    // never Touch ID (Jay explicit).
                    risk: .safe
                ) { [weak self] in
                    let result = HealthModule.trashItems(items)
                    if result.failed.isEmpty {
                        self?.say("Done, sir. \(result.moved) cache items moved to the Trash.")
                    } else {
                        self?.say("Sir, \(result.moved) items moved to the Trash; \(result.failed.count) could not be moved. Details are in the log.")
                    }
                }
                // The scan finished after push-to-talk ended; reopen the
                // mic so the yes/no can be spoken (HUD buttons also work).
                if let voice = self.voice, !voice.isListening {
                    voice.startListening()
                }
            }
        }
    }

    /// Read-only health scan for "scan my MacBook for useless data" and
    /// friends: refresh health (battery/storage/cache suggestions) and
    /// list the largest files on the HUD. Nothing is deleted; cleaning
    /// goes through startCacheClean's confirmation.
    private func startHealthScan(hindi: Bool, cleanRequested: Bool) {
        say(hindi
            ? (cleanRequested
                ? "Mac scan kar raha hoon, sir — faltu data ki list bana raha hoon. Kuch delete nahi hoga bina aapke confirm kiye."
                : "Mac scan kar raha hoon, sir — storage, battery aur faltu data check karke list HUD par dunga.")
            : (cleanRequested
                ? "Scanning your Mac, sir — listing the useless data first. Nothing will be deleted without your confirmation."
                : "Scanning your Mac, sir — checking storage, battery and useless data. The list will appear on the HUD."))
        HealthModule.refresh(state: state)
        HealthModule.largestFiles(state: state)
    }

    // MARK: - Phase 2 intents (learning / edit / setup)

    private func handlePhase2Intent(cmd: String, hindi: Bool) -> Bool {
        // Learning dashboard + memory summary.
        if cmd.contains("kya seekha") || cmd.contains("what have you learned")
            || cmd.contains("learning dikhao") || cmd.contains("memory dikhao") {
            state.hudMode = .command  // v0.9.4 background, HUD result
            let store = LearningStore.shared
            let proposals = store.minePatterns()
            say(hindi
                ? "Sir, ab tak \(store.memories.count) cheezein seekhi hain, \(store.aliases.count) aliases yaad hain, aur \(store.proposals.filter { !$0.approved }.count + proposals.count) automation proposals aapke approval ke liye hain. Details HUD par hain."
                : "Sir, I have learned \(store.memories.count) things and \(store.aliases.count) aliases, with automation proposals awaiting your approval. Details on the HUD.")
            return true
        }
        if cmd.contains("automation") && (cmd.contains("proposal") || cmd.contains("suggest")
            || cmd.contains("batao") || cmd.contains("dikhao")) {
            state.hudMode = .command  // v0.9.4 background, HUD result
            _ = LearningStore.shared.minePatterns()
            let pending = LearningStore.shared.proposals.filter { !$0.approved }
            if let first = pending.first {
                say("Sir, ek proposal hai: \(first.detail) Approve karna ho to bas boliye approve karo.")
            } else {
                say(hindi ? "Sir, abhi koi automation proposal nahi hai. Kuch din commands use kijiye, pattern dikhega to bataunga."
                          : "No automation proposals yet, sir. Use me for a few days and I shall spot the patterns.")
            }
            return true
        }
        if cmd.contains("seekhna band") || cmd.contains("stop learning")
            || cmd.contains("observation band") {
            LearningStore.shared.observationEnabled = false
            say(hindi ? "Theek hai, sir. Observation band kar diya. Purani memory delete karni ho to bol dijiye."
                      : "Observation off, sir. Tell me if you want old memory deleted.")
            return true
        }
        if cmd.contains("seekhna chalu") || cmd.contains("start learning")
            || cmd.contains("observation chalu") {
            LearningStore.shared.observationEnabled = true
            say(hindi ? "Observation chalu, sir. Sirf app patterns dekhunga, content kabhi nahi."
                      : "Observation on, sir. App patterns only, never content.")
            return true
        }

        // Edit feedback learning loop.
        if cmd.contains("edit") && (cmd.contains("pasand nahi") || cmd.contains("achha nahi")
            || cmd.contains("bura laga") || cmd.contains("not good")) {
            let profile = state.settings.lastEditProfileName
            if !profile.isEmpty {
                EditEngine.shared.recordRating(profileName: profile, liked: false, note: cmd)
                LearningStore.shared.recordEditFeedback(profileName: profile, note: cmd, liked: false)
            }
            say(hindi ? "Samajh gaya, sir. Agli baar style adjust karunga."
                      : "Understood, sir. I shall adjust the style next time.")
            return true
        }
        if cmd.contains("edit") && (cmd.contains("pasand aaya") || cmd.contains("achha laga")
            || cmd.contains("badhiya") || cmd.contains("great")) {
            let profile = state.settings.lastEditProfileName
            if !profile.isEmpty {
                EditEngine.shared.recordRating(profileName: profile, liked: true, note: cmd)
                LearningStore.shared.recordEditFeedback(profileName: profile, note: cmd, liked: true)
            }
            say(hindi ? "Shukriya, sir. Ye style yaad rakh liya."
                      : "Thank you, sir. Style noted.")
            return true
        }

        // Edit studio.
        if cmd.contains("reference seekho") || cmd.contains("reference video")
            || cmd.contains("edit studio") || cmd.contains("style seekho") {
            state.hudMode = .editStudio
            // Explicit "edit studio" phrase only opens it; reference
            // learning by voice stays on HUD and runs hands-free.
            if !cmd.contains("edit studio") { state.hudMode = .command }
            say(hindi
                ? "Samajh gaya, sir. Reference ka style seekh raha hoon - cuts, pacing, volume, colour. Competitor ka audio ya assets copy nahi honge, sirf style. Result HUD par dunga."
                : "Understood, sir. Studying the reference style - cuts, pacing, volume, colour. Style only, never their audio or assets. Result on the HUD.")
            return true
        }
        if cmd.contains("is clip ko") && cmd.contains("edit")
            || cmd.contains("clip edit karo") || cmd.contains("video edit karo") {
            state.hudMode = .command  // v0.9.4 background, HUD result
            if EditEngine.shared.profiles.isEmpty {
                say(hindi ? "Sir, pehle ek reference style seekhna hoga. Reference kholke boliye ye wali video seekho, main khud seekh lunga."
                          : "Sir, I need a reference style first. Open the reference and say ye wali video seekho, I will learn it myself.")
            } else {
                say(hindi ? "Theek hai, sir. Main khud plan bana kar timeline editor app me khol dunga, aapko kuch touch nahi karna. Result HUD par milega."
                          : "On it, sir. I will build the plan and open the timeline in your editor app myself, nothing for you to touch. Result on the HUD.")
            }
            return true
        }
        if cmd.contains("final cut me kholo") || cmd.contains("final cut mein kholo")
            || cmd.contains("open in final cut") {
            if let plan = EditEngine.shared.lastPlan {
                state.hudMode = .command  // v0.9.4 background, HUD result
                say("Sir, plan ready hai. Main khud timeline Final Cut me khol raha hoon, aapko kuch dabana nahi hai, export bhi wahi hoga. Plan: \(plan.summary)")
            } else {
                say(AppDelegationRouter.shared.open(
                    category: .videoEdit, explicitAppID: "finalcut",
                    settings: state.settings))
            }
            return true
        }

        // Setup centre / downloads.
        if cmd.contains("setup kholo") || cmd.contains("setup centre")
            || cmd.contains("setup center") || cmd.contains("downloads dikhao")
            || cmd.contains("kya downloads karna hai") {  // canonical: download->downloads
            state.hudMode = .setup
            DownloadManager.shared.refreshStates()
            say(hindi
                ? "Setup Centre khol diya, sir. Jo modules chahiye — voice, ffmpeg, models — sab yahin se download honge, ek baar, phir offline chalega."
                : "Setup Centre open, sir. Voice, ffmpeg and models download from here once, then everything works offline.")
            return true
        }
        return false
    }

    /// Coarse intent label for the learning core's pattern mining.
    private func classifyIntent(_ cmd: String) -> String {
        if cmd.contains("simulator") { return "simulator" }
        if cmd.contains("Muse ko") || cmd.contains("ask Muse") { return "claude-relay" }
        if cmd.contains("reference") || cmd.contains("edit") { return "edit" }
        let healthWords: [String] = ["battery", "storage", "cache", "health",
            "bade files", "scan", "clean", "useless", "kachra", "saaf"]
        if healthWords.contains(where: { cmd.contains($0) }) { return "health" }
        if cmd.contains("khabar") || cmd.contains("news")
            || cmd.contains("mausam") || cmd.contains("weather") { return "brain" }
        if cmd.contains("script") || cmd.contains("skit") { return "creative" }
        if cmd.contains("delete") || cmd.contains("downloads")
            || cmd.contains("desktop") || cmd.contains("documents") {
            return "files"
        }
        if cmd.contains("mute") || cmd.contains("chup")
            || cmd.contains("unmute") { return "voice-mute" }
        if cmd.contains("wifi") || cmd.contains("bluetooth") || cmd.contains("volume")
            || cmd.contains("screenshot") || cmd.contains("brightness") { return "system" }
        if cmd.contains("kholo") || cmd.contains("open") || cmd.contains("band karo") {
            return "apps"
        }
        if cmd.contains("likho") || cmd.contains("type") || cmd.contains("dictate") {
            return "dictation"
        }
        if cmd.contains("shutdown") || cmd.contains("sleep") || cmd.contains("restart") {
            return "power"
        }
        return "other"
    }

    // MARK: - Simulator / Muse

    private func openSimulator(hindi: Bool) {
        let urlString = state.settings.simulatorURL
            .trimmingCharacters(in: .whitespaces)
        guard !urlString.isEmpty else {
            say(hindi
                ? "Sir, simulator ka URL Settings me set nahi hai. Pehle wahan daal dijiye."
                : "Sir, the simulator URL is not set in Settings yet. Please add it there first.")
            return
        }
        if SystemControl.openURLString(urlString, inChrome: true) {
            say(opener(hindi: hindi) + " Opening the simulator in Chrome.")
        } else {
            say("Sir, that simulator URL does not look valid: \(urlString)")
        }
    }

    /// Types into the simulator's command box. Honest limits: without a
    /// browser extension we cannot inspect the page, so this focuses Chrome,
    /// waits briefly, types, and presses Enter. It assumes the simulator
    /// page is already open with its command box focused (or autofocused);
    /// if focus is elsewhere the text goes there instead.
    private func typeIntoSimulator(_ text: String, hindi: Bool) {
        guard !text.isEmpty else {
            say(hindi ? "Sir, simulator me kya command dun?" : "Sir, what command for the simulator?")
            return
        }
        _ = SystemControl.launchApp(named: "chrome")
        say(hindi ? "Simulator me command bhej raha hoon, sir."
                  : "Sending that to the simulator, sir.")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            SystemControl.typeText(text)
            SystemControl.pressEnter()
        }
        state.addLog(speaker: "SYSTEM",
                     text: "Simulator command typed (assumes Chrome focused with the simulator command box active): \(text)")
    }

    /// Opens Muse and types the task. Auto-sends ONLY when Jay enabled
    /// autoSendToClaude in Settings; by default he presses Enter himself,
    /// so nothing is ever sent on a misheard transcript.
    private func sendToClaude(_ task: String, hindi: Bool) {
        guard !task.isEmpty else {
            say(hindi ? "Sir, Muse ko kya bolun?" : "Sir, what shall I ask Muse?")
            return
        }
        let urlString = state.settings.claudeURL.trimmingCharacters(in: .whitespaces)
        let autoSend = state.settings.autoSendToClaude
        guard SystemControl.openURLString(urlString, inChrome: true) else {
            say("Sir, the Muse URL in Settings does not look valid: \(urlString)")
            return
        }
        say(autoSend
            ? (hindi ? "Muse ko bhej raha hoon, sir." : "Sending that to Muse, sir.")
            : (hindi ? "Muse me likh raha hoon, sir. Ready ho to Enter daba dijiye."
                     : "Typing that into Muse, sir. Press Enter when ready."))
        // Give the page time to load and focus its composer.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            SystemControl.typeText(task)
            if autoSend {
                SystemControl.pressEnter()
            }
        }
        state.addLog(speaker: "SYSTEM",
                     text: "Muse task \(autoSend ? "sent" : "typed, awaiting Jay's Enter"): \(task)")
    }

    // MARK: - Theme / help / phrasing

    /// v0.9.6 full capability + command list shown on HUD.
    private func commandListText(hindi: Bool) -> String {
        if hindi {
            return """
            Sir, ye sab main kar sakta hoon:
            MAC: "Chrome/Terminal/Final Cut kholo", "Terminal band karo", "Jarvis khud ko band karo", sleep, lock, wifi/bluetooth on-off, volume, brightness, screenshot, dictation type karo.
            SEARCH/KNOWLEDGE: koi bhi topic search karo, latest news, mausam, "X ke baare me batao", general sawal — advanced ho to khud search karke sources ke saath.
            HAR DOMAIN: finance/banking/stock/mutual fund (education, advice nahi), NGO, technology, engineering, space, astrology/numerology (belief/entertainment label), conspiracy (unverified label, claim vs evidence), multiverse — basic turant, latest khud search.
            RANDOM DISCUSSION: "random baat karte hain", "conspiracy discuss karo" — back-and-forth baat, "topic change" / "discussion band" se control.
            SEEKHO/SIKHAO: "aaj ka lesson", "editing/acting/camera/script sikhao", "mujhe <koi bhi topic> sikhao" — ek topic, phir 5 sawaal ek-ek karke, sahi jawab par hi aage.
            CREATIVE: idea/script discuss karo, script banao, caption banao, training progress.
            EDIT/PHOTO: reference seekho, ye wali video seekho, clip edit plan Final Cut/DaVinci me, photo style copy.
            HEALTH (sirf jab pucho): battery, storage, cache size, cache clear (sirf haan confirm, Touch ID nahi), badi files.
            WORKFLOW: calendar, reminders, briefing, tasks.
            VOICE: stop/ruko, mute/unmute, continue, tez/slow bolo, bas itna hi (session band).
            Safety: Touch ID sirf file delete, shutdown, restart, send par.
            """
        }
        return """
        Sir, here is everything I can do:
        MAC: "open Chrome/Terminal/Final Cut", "close Terminal", "Jarvis close yourself", sleep, lock, Wi-Fi/Bluetooth on-off, volume, brightness, screenshot, dictate/type.
        SEARCH/KNOWLEDGE: search any topic, latest news, weather, "tell me about X", general questions — advanced topics I search myself and answer with sources.
        EVERY DOMAIN: finance/banking/stocks/mutual funds (education, not advice), NGO, technology, engineering, space, astrology/numerology (belief/entertainment label), conspiracy (unverified label, claims vs evidence), multiverse — basics instantly, latest self-searched.
        RANDOM DISCUSSION: "random discussion", "discuss conspiracy theories" — back-and-forth chat, "topic change" / "end discussion" to control.
        LEARN/TEACH: "today's lesson", "teach me editing/acting/camera/script", "teach me <any topic>" — one topic, then 5 questions one by one, advancing only when you answer right.
        CREATIVE: discuss an idea/script, write a script, captions, training progress.
        EDIT/PHOTO: learn a reference, learn this video, edit plan opened in Final Cut/DaVinci, copy a photo style.
        HEALTH (only when asked): battery, storage, cache size, clear cache (yes-confirm only, no Touch ID), largest files.
        WORKFLOW: calendar, reminders, briefing, tasks.
        VOICE: stop, mute/unmute, continue, faster/slower, that's it (ends session).
        Safety: Touch ID only for file delete, shutdown, restart, send.
        """
    }

    /// Topic from "mujhe X sikhao / teach me X", nil for built-in
    /// module topics (curriculum handles those) or non-teach phrases.
    private func genericTeachTopic(cmd: String, original: String) -> String? {
        let moduleWords = ["editing", "acting", "camera", "script",
                           "colour", "color", "grading", "cut", "emotion",
                           "navarasa", "creator", "hook", "retention",
                           "save the cat", "meisner", "repetition", "lesson"]
        if moduleWords.contains(where: { cmd.contains($0) }) { return nil }
        for marker in ["teach me ", "mujhe sikhao ", "sikhao mujhe "] {
            if let range = cmd.range(of: marker) {
                let topic = String(original[range.upperBound...])
                    .trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
                if topic.count >= 3 { return topic }
            }
        }
        if cmd.hasSuffix(" sikhao") || cmd.hasSuffix(" sikha do") {
            var topic = original
            for suffix in [" sikhao", " sikha do", " mujhe", "mujhe "] {
                topic = topic.replacingOccurrences(
                    of: suffix, with: "", options: .caseInsensitive)
            }
            topic = topic.trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
            if topic.count >= 3 { return topic }
        }
        return nil
    }

    private func helpText(hindi: Bool) -> String {
        if hindi {
            return "Sir, main apps khol aur band kar sakta hoon, wifi, volume aur screenshot sambhal sakta hoon, battery, storage aur health bata sakta hoon, dictation type kar sakta hoon, aur Muse ya simulator ko command bhej sakta hoon. Main seekhta bhi hoon — 'kya seekha' boliye — aur reference video se edit style seekh kar plan bana sakta hoon aur timeline Final Cut/DaVinci me, photo Photos/editor me khol sakta hoon — edit/export wahi apps me hoga, Chrome me licensed SFX aur music khud dhundh kar download kar sakta hoon, aur final approve karne par faltu downloads saaf kar deta hoon. Sleep/lock turant ho jayega; shutdown aur delete pehle confirm aur Touch ID mangega."
        }
        return "Sir, I can open and close apps, handle Wi-Fi, volume, brightness and screenshots, report battery, storage, largest files and overall health, type dictation, relay tasks to Muse or your simulator, learn your patterns and aliases, study a reference video, plan the edit, and open the timeline in Final Cut/DaVinci and photos in Photos/your editor — editing and export happen in those apps, fetch licensed SFX and music by myself in Chrome, and clean up unneeded downloads once you approve the final. Sleep and lock happen instantly; shutdown, restart and deletions ask for confirmation and Touch ID first."
    }

    private func opener(hindi: Bool) -> String {
        hindi ? "Bilkul, sir." : "Certainly, sir."
    }

    /// Single spoken-reply path: voice.speak logs via state.reply; without
    /// a voice attached we still log so the HUD stays truthful.
    private func say(_ text: String) {
        if let voice {
            voice.speak(text)
        } else {
            state.reply(text)
        }
    }

    // MARK: - Parsing helpers

    private func stripWakePhrase(_ transcript: String) -> String {
        var text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let wake = state.settings.wakePhrase.trimmingCharacters(in: .whitespaces)
        for prefix in ["hey \(wake)", "ok \(wake)", wake, "hey jarvis", "jarvis"] {
            if text.lowercased().hasPrefix(prefix.lowercased()) {
                let rest = String(text.dropFirst(prefix.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?"))
                // "Jarvis mode" is a theme command, not wake + "mode".
                if rest.lowercased().hasPrefix("mode") || rest.lowercased().hasPrefix("theme") {
                    return text
                }
                text = rest
                break
            }
        }
        return text
    }

    /// v0.9.5 LANGUAGE MATCH: token-based, shared with Brain so
    /// spoken + written reply language always matches Jay's.
    private func isHinglish(_ cmd: String) -> Bool {
        BrainEngine.isHinglish(cmd)
    }

    /// v0.9.5 capability questions, answered honestly per topic.
    private func capabilityAnswer(cmd: String, hindi: Bool) -> String? {
        let asksCapability = cmd.contains("how equipped")
            || cmd.contains("how much") && (cmd.contains("know") || cmd.contains("editing"))
            || cmd.contains("how good are you") || cmd.contains("how well do you know")
            || cmd.contains("kitna aata") || cmd.contains("kitni aati")
            || cmd.contains("kitna jaante") || cmd.contains("kitna jante")
            || cmd.contains("tumhe kitna") || cmd.contains("aapko kitna")
            || cmd.contains("what do you know about")
            || cmd.contains("do you know about") || cmd.contains("knowledge of")
            || cmd.contains("knowledge about") || cmd.contains("ke baare me kya jaante")
            || cmd.contains("ke bare me kya jante")
            || cmd.contains("your expertise") || cmd.contains("expertise in")
        guard asksCapability else { return nil }
        let topic: String
        let detailEN: String
        let detailHI: String
        if cmd.contains("edit") || cmd.contains("colour") || cmd.contains("color")
            || cmd.contains("grading") || cmd.contains("cut") {
            topic = "editing"
            detailEN = "I know the craft well enough to plan and teach it: cut types (J/L, match, smash, jump), pacing and retention structure, Murch's Rule of Six, colour correction vs grading, HSL, LUTs and scopes. I can study a reference video, build the edit plan and open the timeline in Final Cut or DaVinci — the actual cutting and export happen in those apps, by design. What I cannot do is watch your timeline frame by frame like a human editor, so your eye stays the final judge."
            detailHI = "Editing ka craft mujhe achhe se aata hai — plan aur sikhane ke liye: cut types (J/L, match, smash, jump), pacing aur retention structure, Murch ka Rule of Six, colour correction vs grading, HSL, LUTs aur scopes. Reference video study karke edit plan bana sakta hoon aur timeline Final Cut ya DaVinci me khol sakta hoon — asal cutting aur export wahi apps me hota hai. Frame-by-frame human editor ki tarah timeline dekhna mere bas ka nahi, final judge aapki aankh hi rahegi."
        } else if cmd.contains("acting") || cmd.contains("actor")
            || cmd.contains("emotion") {
            topic = "acting"
            detailEN = "I can teach and rehearse acting with you: Navarasa and Ekman's basic emotions, Stanislavski, Meisner repetition (I can be your voice partner), Adler, Hagen and Chekhov, plus camera acting and comedy timing. I cannot see your face or body, so physical feedback still needs a human eye or your own recording review."
            detailHI = "Acting main aapko sikha aur rehearse kara sakta hoon: Navarasa aur Ekman ke basic emotions, Stanislavski, Meisner repetition (main voice partner ban sakta hoon), Adler, Hagen, Chekhov, saath me camera acting aur comedy timing. Aapka face ya body main dekh nahi sakta, isliye physical feedback ke liye human eye ya apni recording review chahiye hogi."
        } else if cmd.contains("camera") || cmd.contains("shot")
            || cmd.contains("angle") {
            topic = "camera"
            detailEN = "I know shot sizes, angles, movement, the 180-degree rule, coverage and basic lighting, and I can plan a shoot-day shot list with you. I cannot operate the camera itself."
            detailHI = "Shot sizes, angles, movement, 180-degree rule, coverage aur basic lighting mujhe aata hai, aur shoot-day ki shot list aapke saath plan kar sakta hoon. Camera khud operate nahi kar sakta."
        } else if cmd.contains("script") || cmd.contains("writing")
            || cmd.contains("story") {
            topic = "scriptwriting"
            detailEN = "Scriptwriting is a core strength: premise, want versus need, Save the Cat's fifteen beats scaled down to reels, comedy structure, mirrors and callbacks, and subtext. I write in your Hinglish voice and time scripts to length."
            detailHI = "Scriptwriting meri core strength hai: premise, want versus need, Save the Cat ke fifteen beats reel size me, comedy structure, mirrors aur callbacks, aur subtext. Aapki Hinglish awaaz me likhta hoon aur script ko length par time karta hoon."
        } else {
            topic = "general"
            detailEN = "Basic knowledge I carry across topics — editing, acting, camera, script, photo, business, science, history, technology and general life. For advanced or current detail I search the web myself and answer with sources. I will say plainly where my limits are instead of bluffing."
            detailHI = "Basic knowledge har topic ka hai — editing, acting, camera, script, photo, business, science, history, technology aur general life. Advanced ya latest detail ke liye main khud web search karke sources ke saath jawab deta hoon. Jahan limit hai wahan saaf bolunga, bluff nahi karunga."
        }
        _ = topic
        return hindi ? "Sir, \(detailHI)" : "Sir, \(detailEN)"
    }

    private func hasWord(_ cmd: String, _ word: String) -> Bool {
        cmd.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .contains { $0 == word }
    }

    private func isYes(_ cmd: String) -> Bool {
        ["yes", "haan", "ha", "haa", "han", "confirm", "ok", "okay",
         "sure", "yep", "kardo", "bilkul"]
            .contains { hasWord(cmd, $0) }
            || cmd.contains("kar do") || cmd.contains("theek hai")
            || cmd.contains("thik hai")
    }

    private func isNo(_ cmd: String) -> Bool {
        ["no", "nahi", "nahin", "nai", "cancel", "stop"]
            .contains { hasWord(cmd, $0) }
            || cmd.contains("mat karo") || cmd.contains("ruk jao")
            || cmd.contains("rehne do")
    }

    /// true = on, false = off, nil = unspecified. Off-words win ties
    /// ("wifi band karo" must never read as on).
    private func onOff(_ cmd: String) -> Bool? {
        if hasWord(cmd, "off") || cmd.contains("band") || hasWord(cmd, "stop")
            || cmd.contains("of karo") || cmd.contains("off karo") {
            return false
        }
        if hasWord(cmd, "on") || cmd.contains("chalu") || hasWord(cmd, "start") {
            return true
        }
        return nil
    }

    private func firstNumber(in cmd: String) -> Int? {
        var digits = ""
        for character in cmd {
            if character.isNumber {
                digits.append(character)
            } else if !digits.isEmpty {
                break
            }
        }
        return digits.isEmpty ? nil : Int(digits)
    }

    /// Returns the original-case text after the first matching marker
    /// (markers are matched case-insensitively), or nil.
    private func remainder(of original: String, afterMarkers markers: [String]) -> String? {
        let lower = original.lowercased()
        for marker in markers {
            if lower.hasPrefix(marker) {
                return String(original.dropFirst(marker.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let range = lower.range(of: marker) {
                // e.g. "please type hello" — accept mid-sentence markers,
                // but only at a word boundary so "prototype banana" does
                // not match the "type " dictate marker.
                let atBoundary = range.lowerBound == lower.startIndex
                    || lower[lower.index(before: range.lowerBound)] == " "
                guard atBoundary else { continue }
                let tail = String(original[range.upperBound...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !tail.isEmpty { return tail }
            }
        }
        return nil
    }

    /// Extracts an app name for open/quit intents, or nil if this is not
    /// an app command. Handles "Chrome kholo" and "kholo Chrome" alike.
    private func appName(from original: String, cmd: String, quit: Bool) -> String? {
        let prefixes = quit
            ? ["quit ", "close ", "band karo ", "band kar do ", "close karo "]
            : ["open ", "launch ", "kholo ", "khol do ", "switch to ",
               "chalu karo ", "start karo ", "open karo ", "chalao ",
               "chala do ", "launch karo "]
        let suffixes = quit
            ? [" band karo", " band kar do", " close karo", " quit karo", " band kar"]
            : [" kholo", " khol do", " open karo", " chalu karo", " launch karo",
               " chalao", " chala do", " start kar do", " chalu kar do"]

        if let name = remainder(of: original, afterMarkers: prefixes) {
            let cleaned = cleanAppName(name)
            if !cleaned.isEmpty { return cleaned }
        }
        for suffix in suffixes where cmd.hasSuffix(suffix) {
            let name = String(original.dropLast(suffix.count))
            let cleaned = cleanAppName(name)
            if !cleaned.isEmpty { return cleaned }
        }
        return nil
    }

    private func cleanAppName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
        let junkSuffixes = [" please", " karo", " kar do", " na", " app", " bhai"]
        var changed = true
        while changed {
            changed = false
            for junk in junkSuffixes where name.lowercased().hasSuffix(junk) {
                name = String(name.dropLast(junk.count))
                    .trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        if name.lowercased().hasPrefix("the ") {
            name = String(name.dropFirst(4))
        }
        return name.trimmingCharacters(in: .whitespaces)
    }
}
