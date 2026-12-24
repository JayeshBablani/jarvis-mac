// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import Combine
import AppKit

// MARK: - ConversationalCreative (v0.5.0, chat-driven creative session)
//
// Jay does not fill forms; he talks. This is the conversational layer
// over CreativeStudio: Jarvis asks one thing at a time — premise,
// ingredients, intensity — with smart defaults from Jay's profile so
// "tum decide karo" always works, then generates through the existing
// CreativeStudioEngine (Brain/local LLM when wired, labelled template
// engine otherwise) and iterates by voice:
//
//   "aur funny karo" · "gaali badhao" · "gaali kam karo"
//   "hook change karo" / "hook badlo" · "ending badlo"
//   "chhota karo" / "lamba karo" · "caption banao"
//   "save karo" · "Muse ko bhejo" · "pasand aaya / nahi aaya"
//
// Jay-profile defaults (from his settled world, not invented):
// cast Jay + Ankit + Sia, dost-family first, Marvel as the second
// ingredient, Ulhasnagar–Mumbai locations, 60s target, intensity =
// whatever Jay last chose in CreativeStudio (his dial, never
// censorship — "gaali badhao" turns it up without argument).
//
// Choices persist in UserDefaults (last format / characters / target /
// ingredients) so the next session starts where Jay left off; explicit
// pasand/nahi feedback goes to LearningCore via recordFeedback, which
// CreativeStudio already reads back as relevantLearnings. Generation
// honesty is inherited: the reply names the source CreativeStudio
// reports (Brain vs template) and the Muse prompt pack is always
// available via promptPack() / "Muse ko bhejo" — nothing auto-sends.
//
// Public API for CommandRouter / HUD (coordinator wires; this file
// does not edit the router or views):
//
//   if let reply = await ConversationalCreativeEngine.shared
//       .handleUtterance(text) { say(reply.text) }   // nil = not ours
//   ConversationalCreativeEngine.shared.state        // for HUD display
//   ConversationalCreativeEngine.shared.startSession(premise: nil)
//   ConversationalCreativeEngine.shared.promptPack() // Muse route pack
//   ConversationalCreativeEngine.shared.cancelSession()
//
// Router ordering: offer transcripts here BEFORE CreativeStudio's own
// handleVoiceCommand while a session is active (state.stage != .idle)
// so iteration phrases land in the session; when idle, this only
// claims clear session-start phrases and returns nil otherwise.

enum CreativeSessionStage: String, Codable {
    case idle
    case askingPremise
    case askingIngredients
    case askingIntensity
    case readyToGenerate
    case generating
    case reviewing      // script exists; iteration intents live here
    case discussing     // v0.8.0 open idea discussion, context kept

    var label: String {
        switch self {
        case .idle: return "Band"
        case .askingPremise: return "Premise poochh raha hai"
        case .askingIngredients: return "Ingredients poochh raha hai"
        case .askingIntensity: return "Intensity poochh raha hai"
        case .readyToGenerate: return "Generate ke liye ready"
        case .generating: return "Script ban raha hai"
        case .reviewing: return "Script ready — badlaav boliye"
        case .discussing: return "Idea discussion chal rahi hai"
        }
    }
}

/// Everything the HUD needs to show the session, and everything the
/// engine needs to resume it. Codable so it can persist if wanted.
struct CreativeSessionState: Codable {
    var stage: CreativeSessionStage = .idle
    var premise: String = ""
    var ingredients: [String] = []
    var characters: [String] = ["Jay", "Ankit", "Sia"]
    var formatRaw: String = CreativeFormat.dostFamily.rawValue
    var intensityRaw: String = CreativeStyleIntensity.mild.rawValue
    var targetSeconds: Int = 60
    var iterationNotes: [String] = []
    var lastOutput: String = ""
    var lastSourceLabel: String = ""
    var savedScriptPath: String = ""
    var turnCount: Int = 0
    var discussionLog: [String] = []
    var decisionSummary: String = ""

    var format: CreativeFormat {
        CreativeFormat(rawValue: formatRaw) ?? .dostFamily
    }
    var intensity: CreativeStyleIntensity {
        CreativeStyleIntensity(rawValue: intensityRaw) ?? .mild
    }
    var pendingQuestion: String {
        switch stage {
        case .askingPremise:
            return "Premise kya hai, sir? Ek line me situation bataiye — ya “tum batao” boliye, main Jay-style default dunga."
        case .askingIngredients:
            return "Ingredients kya stack karein? Default: dost-family phasna + Marvel reference + Ulhasnagar–Mumbai. Apne ingredients boliye, ya “default” boliye."
        case .askingIntensity:
            return "Intensity kitni rakhein — clean, mild, ya full Jay mode? Last wali hi rakhni hai to “wahi” boliye."
        case .readyToGenerate:
            return "Sab set hai, sir. “Script banao” boliye."
        case .reviewing:
            return "Script ready hai. “Aur funny karo”, “hook badlo”, “gaali badhao”, “caption banao” — jo bolenge, wahi badlunga."
        case .discussing:
            return "Bolte rahiye, sir — main har point note kar raha hoon. \"Decision summary banao\" ya \"script banao\" jab ready ho."
        case .idle, .generating:
            return ""
        }
    }
}

struct ConversationalCreativeReply {
    var text: String
    var state: CreativeSessionState
    var didGenerate: Bool = false
}

@MainActor
final class ConversationalCreativeEngine: ObservableObject {
    static let shared = ConversationalCreativeEngine()

    @Published var state = CreativeSessionState()
    @Published var statusLine: String =
        "Creative session ready, sir. “Script banate hain” boliye, baat-cheet me bana dunga."
    @Published var isWorking: Bool = false

    private let defaults: UserDefaults
    private static let prefsKey = "ConversationalCreative.prefs.v1"

    /// Jay-profile ingredient stack used when he says "default".
    static let defaultIngredients = [
        "dost-family phasna (is baar phasne wala rotate — Jay hamesha nahi)",
        "Marvel/movie reference ek beat me",
        "Ulhasnagar–Mumbai local flavour",
        "mirror + callback ending",
    ]
    static let defaultPremise =
        "Ankit ne Sia se jhooth bola ki woh Jay ke saath tha; Jay sach chhupate-chhupate khud phas gaya, aur aakhir me Sia ko sach ka woh hissa pata chala jo teeno ko hasa gaya."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        restorePreferences()
    }

    // MARK: Preferences (UserDefaults; feedback goes to LearningCore)

    private struct Preferences: Codable {
        var formatRaw: String
        var characters: [String]
        var targetSeconds: Int
        var ingredients: [String]
    }

    private func restorePreferences() {
        state.intensityRaw = CreativeStudioEngine.shared.intensity.rawValue
        guard let data = defaults.data(forKey: Self.prefsKey),
              let prefs = try? JSONDecoder().decode(Preferences.self,
                                                    from: data)
        else { return }
        state.formatRaw = prefs.formatRaw
        if !prefs.characters.isEmpty { state.characters = prefs.characters }
        state.targetSeconds = min(120, max(30, prefs.targetSeconds))
        state.ingredients = prefs.ingredients
    }

    private func persistPreferences() {
        let prefs = Preferences(formatRaw: state.formatRaw,
                                characters: state.characters,
                                targetSeconds: state.targetSeconds,
                                ingredients: state.ingredients)
        if let data = try? JSONEncoder().encode(prefs) {
            defaults.set(data, forKey: Self.prefsKey)
        }
    }

    // MARK: Session control

    @discardableResult
    func startSession(premise: String? = nil) -> ConversationalCreativeReply {
        let keptIngredients = state.ingredients
        let keptCharacters = state.characters
        let keptFormat = state.formatRaw
        let keptTarget = state.targetSeconds
        state = CreativeSessionState()
        state.ingredients = keptIngredients
        state.characters = keptCharacters
        state.formatRaw = keptFormat
        state.targetSeconds = keptTarget
        state.intensityRaw = CreativeStudioEngine.shared.intensity.rawValue
        if let premise,
           !premise.trimmingCharacters(in: .whitespaces).isEmpty {
            state.premise = premise
            state.stage = .askingIngredients
        } else {
            state.stage = .askingPremise
        }
        let text = state.stage == .askingIngredients
            ? "Premise mil gaya, sir: “\(state.premise)”. \(state.pendingQuestion)"
            : "Chaliye sir, script banate hain. \(state.pendingQuestion)"
        statusLine = text
        return ConversationalCreativeReply(text: text, state: state)
    }

    func cancelSession() -> ConversationalCreativeReply {
        state.stage = .idle
        let text = "Session band kar diya, sir. Choices yaad rakhi hain — “script banate hain” bolte hi wahi se shuru karenge."
        statusLine = text
        return ConversationalCreativeReply(text: text, state: state)
    }

    /// Structured prompt pack for the Muse route: CreativeStudio's own
    /// escalation prompt (system + context + local draft) plus the
    /// session's iteration notes, so Muse sees what Jay already asked
    /// to change. Copy-ready; sending stays Jay's Enter press.
    func promptPack() -> String {
        syncToCreativeStudio()
        var pack = CreativeStudioEngine.shared
            .claudeEscalationPrompt(outputKind: "script")
        if !state.iterationNotes.isEmpty {
            pack += "\n\nJay's iteration notes so far (apply all):\n"
                + state.iterationNotes.map { "- \($0)" }.joined(separator: "\n")
        }
        return pack
    }

    // MARK: - Utterance handling (state machine)

    /// Returns nil when the utterance is not ours: no active session
    /// and no clear session-start / iteration phrase.
    func handleUtterance(_ transcript: String) async
        -> ConversationalCreativeReply? {
        let raw = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let cmd = raw.lowercased()
        guard !raw.isEmpty else { return nil }

        // Session start (works from idle, and restarts cleanly).
        let discussCues = ["idea discuss", "discuss karte hain",
                           "discuss karein", "script idea hai",
                           "idea hai mera", "ek idea hai",
                           "discussion karte", "baat karte hain idea"]
        if discussCues.contains(where: { cmd.contains($0) }) {
            state = CreativeSessionState()
            state.stage = .discussing
            state.discussionLog = ["Jay: " + raw]
            state.turnCount = 1
            return reply("Bilkul, sir — discussion shuru. Aapka idea pura sun raha hoon, beech me nahi tokunga. Idea bataiye: situation kya hai, kaun phas raha hai, aur ending me kya twist socha hai? Ek-ek karke boliye, main sab note karke options aur pros-cons dunga.")
        }
        let startCues = ["script banate hain", "script banate hai",
                         "nayi reel sochte", "naya skit", "skit likhte",
                         "creative session", "idea banate hain",
                         "script likhte hain", "reel banate hain"]
        if startCues.contains(where: { cmd.contains($0) }) {
            let premise = Self.remainder(
                in: raw, after: ["premise hai", "premise:", "idea hai",
                                 "situation hai"])
            state.turnCount += 1
            return startSession(premise: premise)
        }

        if state.stage == .idle {
            // Iteration phrases with an existing CreativeStudio script
            // still count, even if this session never started.
            // (Plain if, not guard-else: the script path intentionally
            // falls through to the handling below.)
            if CreativeStudioEngine.shared.script != nil,
               Self.iterationIntent(in: cmd) != nil {
                state.stage = .reviewing
                if state.premise.isEmpty {
                    state.premise = CreativeStudioEngine.shared.premise
                }
            } else {
                return nil
            }
        }
        state.turnCount += 1

        if cmd.contains("session band") || cmd.contains("cancel karo")
            || cmd.contains("rehne do script") {
            return cancelSession()
        }
        if cmd.contains("dobara shuru") || cmd.contains("naya session") {
            return startSession()
        }

        if state.stage == .discussing {
            return await handleDiscussion(raw: raw, cmd: cmd)
        }

        // Iteration / output intents win over stage answers, so Jay can
        // jump straight to "script banao" or "gaali badhao" any time.
        if let intent = Self.iterationIntent(in: cmd) {
            return await applyIteration(intent, raw: raw, cmd: cmd)
        }
        if cmd.contains("script banao") || cmd.contains("generate karo")
            || cmd.contains("bana do script") || cmd == "banao" {
            if state.premise.isEmpty {
                state.premise = Self.defaultPremise
            }
            return await generate()
        }

        switch state.stage {
        case .askingPremise:
            if Self.isDefaultAnswer(cmd) {
                state.premise = Self.defaultPremise
                state.stage = .askingIngredients
                return reply("Default premise rakha, sir: “\(state.premise)” \(state.pendingQuestion)")
            }
            state.premise = Self.stripLeadIns(raw)
            state.formatRaw = Self.guessedFormat(in: cmd).rawValue
            state.stage = .askingIngredients
            return reply("Premise note kar liya, sir. \(state.pendingQuestion)")

        case .askingIngredients:
            if Self.isDefaultAnswer(cmd) {
                if state.ingredients.isEmpty {
                    state.ingredients = Self.defaultIngredients
                }
            } else {
                state.ingredients = Self.parseList(raw)
            }
            state.stage = .askingIntensity
            persistPreferences()
            return reply("Ingredients stack ho gaye: \(state.ingredients.joined(separator: " + ")). \(state.pendingQuestion)")

        case .askingIntensity:
            if let intensity = Self.parseIntensity(cmd) {
                state.intensityRaw = intensity.rawValue
            } // "wahi/default" keeps Jay's last CreativeStudio dial.
            state.stage = .readyToGenerate
            persistPreferences()
            return await generate()

        case .readyToGenerate:
            return await generate()

        case .reviewing:
            // Free-form direction in review = an iteration note.
            state.iterationNotes.append(raw)
            return await generate(note: "Jay ka note: \(raw)")

        case .discussing:
            return await handleDiscussion(raw: raw, cmd: cmd)

        case .idle, .generating:
            return reply(state.pendingQuestion)
        }
    }

    /// Open-ended discussion: context persists every turn, Jarvis
    /// builds on Jay's points, offers options/pros-cons, and on
    /// request saves a decision summary. Local LLM via Brain when
    /// present; honest template guidance + Muse offer otherwise.
    private func handleDiscussion(raw: String, cmd: String) async
        -> ConversationalCreativeReply {
        state.discussionLog.append("Jay: " + raw)
        if state.premise.isEmpty, raw.count > 25 {
            state.premise = raw
        }
        if cmd.contains("decision summary") || cmd.contains("summary banao")
            || cmd.contains("final decide") || cmd.contains("decision lete") {
            let summary = decisionSummaryText()
            state.decisionSummary = summary
            let saved = saveDiscussion(summary)
            return reply(summary + (saved
                ? "\nSave kar diya, sir. Ab \"script banao\" boliye toh isi decision par script bana dunga."
                : "\nAb \"script banao\" boliye toh isi par script bana dunga."))
        }
        if cmd.contains("script banao") || cmd.contains("script bana do") {
            state.stage = .askingIngredients
            return reply("Discussion ko script me badalte hain, sir. Premise: \(state.premise) \(state.pendingQuestion)")
        }
        if cmd.contains("Muse ko bhejo") || cmd.contains("Muse se") {
            let pack = "Jay ke saath creative discussion:\n"
                + state.discussionLog.joined(separator: "\n")
                + "\n\nIsi context par best script direction do: hook, beats, twist, ending."
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(pack, forType: .string)
            return reply("Discussion ka pura context clipboard par copy kar diya, sir — Muse me paste karke Enter dabaiye. Discussion yahin chalti rahegi.")
        }
        // Brain/local LLM with full discussion context.
        let context = state.discussionLog.suffix(12).joined(separator: "\n")
        let answer = await BrainEngine.shared.ask(
            "Tum Jay ke creative partner ho. Hinglish me jawab do, chhota aur sharp. Discussion ab tak:\n"
            + context
            + "\nJay ka latest point upar hai. Us par build karo: ek strong suggestion, ek risk, aur ek sawal jo decision aage badhaye. Script mat likho abhi.")
        state.discussionLog.append("Jarvis: " + answer.text)
        return reply(answer.text)
    }

    private func decisionSummaryText() -> String {
        let points = state.discussionLog
            .filter { $0.hasPrefix("Jay:") }
            .map { "- " + String($0.dropFirst(4)) }
            .joined(separator: "\n")
        return "Decision summary, sir:\nPremise: \(state.premise)\nJay ke points:\n\(points)\nDirection: hook pehle 3 second me, phasna rotate, mirror callback ending. Agla step: script draft."
    }

    private func saveDiscussion(_ summary: String) -> Bool {
        let docs = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask).first
        guard let docs else { return false }
        let folder = docs.appendingPathComponent("Jarvis Scripts",
                                                 isDirectory: true)
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let url = folder.appendingPathComponent(
            "discussion-\(stamp).md")
        let body = summary + "\n\nFull discussion:\n"
            + state.discussionLog.joined(separator: "\n")
        return (try? body.write(to: url, atomically: true,
                                encoding: .utf8)) != nil
    }

    private func reply(_ text: String,
                       didGenerate: Bool = false)
        -> ConversationalCreativeReply {
        statusLine = text
        return ConversationalCreativeReply(text: text, state: state,
                                           didGenerate: didGenerate)
    }

    // MARK: Iteration intents

    enum IterationIntent {
        case funnier, swearMore, swearLess, newHook, newEnding
        case shorter, longer, captions, save, sendToClaude
        case liked, disliked
    }

    static func iterationIntent(in cmd: String) -> IterationIntent? {
        if cmd.contains("aur funny") || cmd.contains("zyada funny")
            || cmd.contains("more funny") || cmd.contains("hasao zyada") {
            return .funnier
        }
        if cmd.contains("gaali badhao") || cmd.contains("gaali badha")
            || cmd.contains("full mode") || cmd.contains("aur gaali") {
            return .swearMore
        }
        if cmd.contains("gaali kam") || cmd.contains("clean karo")
            || cmd.contains("family safe") {
            return .swearLess
        }
        if cmd.contains("hook change") || cmd.contains("hook badlo")
            || cmd.contains("hook badal") || cmd.contains("naya hook") {
            return .newHook
        }
        if cmd.contains("ending badlo") || cmd.contains("ending change")
            || cmd.contains("nayi ending") {
            return .newEnding
        }
        if cmd.contains("chhota karo") || cmd.contains("short karo")
            || cmd.contains("kam seconds") {
            return .shorter
        }
        if cmd.contains("lamba karo") || cmd.contains("long karo")
            || cmd.contains("zyada seconds") {
            return .longer
        }
        if cmd.contains("caption banao") || cmd.contains("captions banao") {
            return .captions
        }
        if cmd.contains("Muse ko bhejo") || cmd.contains("Muse se karwao") {
            return .sendToClaude
        }
        if cmd.contains("save karo") || cmd.contains("script save") {
            return .save
        }
        if cmd.contains("pasand nahi") || cmd.contains("achha nahi laga") {
            return .disliked
        }
        if cmd.contains("pasand aaya") || cmd.contains("bahut badhiya")
            || cmd.contains("ye wala sahi hai") {
            return .liked
        }
        return nil
    }

    private func applyIteration(_ intent: IterationIntent,
                                raw: String, cmd: String) async
        -> ConversationalCreativeReply {
        switch intent {
        case .funnier:
            state.iterationNotes.append(
                "Aur funny karo: har beat me ek extra reaction/punch, escalation tez, ending sabse bada laugh.")
            return await generate(note: "Aur funny karke dobara banaya, sir.")
        case .swearMore:
            state.intensityRaw = Self.raised(state.intensity).rawValue
            state.iterationNotes.append(
                "Gaali badhao: intensity \(state.intensity.label), Jay ke register me, censor mat karo.")
            persistPreferences()
            return await generate(
                note: "Intensity \(state.intensity.label) kar di, sir — censor nahi karunga.")
        case .swearLess:
            state.intensityRaw = Self.lowered(state.intensity).rawValue
            state.iterationNotes.append(
                "Gaali kam karo: intensity \(state.intensity.label).")
            persistPreferences()
            return await generate(
                note: "Intensity \(state.intensity.label) kar di, sir.")
        case .newHook:
            state.iterationNotes.append(
                "Hook badlo: pehle 0–3 second ka opening line + frame bilkul naya, premise wahi, curiosity gap zyada.")
            return await generate(note: "Naya hook laga kar dobara banaya, sir.")
        case .newEnding:
            state.iterationNotes.append(
                "Ending badlo: aakhri beat naya twist/callback, mirror opening se.")
            return await generate(note: "Nayi ending ke saath dobara banaya, sir.")
        case .shorter:
            state.targetSeconds = max(30, state.targetSeconds - 15)
            persistPreferences()
            return await generate(
                note: "Target \(state.targetSeconds) second kar diya, sir — dialogue usi hisaab se tight.")
        case .longer:
            state.targetSeconds = min(120, state.targetSeconds + 15)
            persistPreferences()
            return await generate(
                note: "Target \(state.targetSeconds) second kar diya, sir.")
        case .captions:
            syncToCreativeStudio()
            await CreativeStudioEngine.shared.generateCaptions()
            let variants = CreativeStudioEngine.shared.captions
            if variants.isEmpty {
                return reply("Sir, captions nahi ban paye — pehle script generate karte hain.")
            }
            let text = variants.prefix(3).enumerated().map {
                "\($0.offset + 1). \($0.element.text)"
            }.joined(separator: "\n")
            return reply("Caption variants ready, sir:\n\(text)")
        case .save:
            syncToCreativeStudio()
            if let url = CreativeStudioEngine.shared.saveScript() {
                state.savedScriptPath = url.path
                return reply("Script save ho gaya, sir: \(url.path)")
            }
            return reply("Sir, save karne ko script hi nahi hai — pehle “script banao”.")
        case .sendToClaude:
            let pack = promptPack()
            if let handler = CreativeStudioEngine.shared.onEscalateToClaude {
                handler(pack)
                return reply("Muse route ready, sir — prompt pack bhej diya type karne ke liye. Enter aap dabayenge, main auto-send nahi karta.")
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(pack, forType: .string)
            return reply("Muse hook wired nahi hai, sir — prompt pack clipboard par copy kar diya. Muse me paste karke Enter dabaiye.")
        case .liked:
            LearningStore.shared.recordFeedback(
                topic: "creative-session script",
                liked: true,
                note: "Premise: \(state.premise) · \(state.format.label) · \(state.intensity.label)")
            return reply("Note kar liya, sir — ye style pasand aaya. Agli baar yahi energy pehle rakhunga. Save karu ya caption banau?")
        case .disliked:
            LearningStore.shared.recordFeedback(
                topic: "creative-session script",
                liked: false,
                note: "Premise: \(state.premise) · notes: \(state.iterationNotes.joined(separator: "; "))")
            return reply("Samajh gaya, sir — ye wala nahi jama. Kya badlu: hook, funny level, ya ending? Boliye, dobara banata hoon.")
        }
    }

    private static func raised(
        _ intensity: CreativeStyleIntensity) -> CreativeStyleIntensity {
        switch intensity {
        case .clean: return .mild
        case .mild, .full: return .full
        }
    }

    private static func lowered(
        _ intensity: CreativeStyleIntensity) -> CreativeStyleIntensity {
        switch intensity {
        case .full: return .mild
        case .mild, .clean: return .clean
        }
    }

    // MARK: Generation (CreativeStudio is the engine; this is the voice)

    /// Push session choices into CreativeStudioEngine. Ingredients +
    /// iteration notes ride in `situation`, which CreativeStudio puts
    /// into both the Brain prompt and the Muse escalation pack.
    func syncToCreativeStudio() {
        let studio = CreativeStudioEngine.shared
        if !state.premise.isEmpty { studio.premise = state.premise }
        var situationParts: [String] = []
        if !state.ingredients.isEmpty {
            situationParts.append(
                "Ingredients stack: " + state.ingredients.joined(separator: "; "))
        }
        if !state.iterationNotes.isEmpty {
            situationParts.append(
                "Jay ke badlaav: " + state.iterationNotes.joined(separator: "; "))
        }
        studio.situation = situationParts.joined(separator: "\n")
        studio.format = state.format
        studio.intensity = state.intensity
        studio.targetSeconds = state.targetSeconds
        studio.selectedCharacters = state.characters
    }

    func generate(note: String? = nil) async -> ConversationalCreativeReply {
        if state.premise.isEmpty { state.premise = Self.defaultPremise }
        if state.ingredients.isEmpty {
            state.ingredients = Self.defaultIngredients
        }
        state.stage = .generating
        isWorking = true
        defer { isWorking = false }
        syncToCreativeStudio()
        await CreativeStudioEngine.shared.generateScript()
        state.stage = .reviewing
        persistPreferences()

        guard let script = CreativeStudioEngine.shared.script else {
            return reply("Sir, script nahi ban paya. \(CreativeStudioEngine.shared.statusLine)")
        }
        state.lastOutput = script.markdown
        state.lastSourceLabel = script.source.label
        var text = note.map { "\($0) " } ?? ""
        text += "Script ready, sir — “\(script.title)” (\(script.source.label), \(script.timingVerdict))."
        if script.source == .template {
            text += " Sach ye hai ki ye template engine ka draft hai, Brain/model wired nahi tha — “Muse ko bhejo” boliye to prompt pack bhej dunga, wahi isse upar le jayega."
        }
        text += " \(state.pendingQuestion)"
        return reply(text, didGenerate: true)
    }

    // MARK: Parsing helpers (Hinglish-first, forgiving)

    static func isDefaultAnswer(_ cmd: String) -> Bool {
        ["default", "tum batao", "tum decide", "aap decide", "wahi",
         "jo sahi lage", "koi bhi", "skip", "tum hi batao"]
            .contains { cmd.contains($0) }
    }

    static func parseIntensity(_ cmd: String) -> CreativeStyleIntensity? {
        if cmd.contains("full") || cmd.contains("jay mode")
            || cmd.contains("gaali wali") { return .full }
        if cmd.contains("clean") || cmd.contains("family") { return .clean }
        if cmd.contains("mild") || cmd.contains("halki") { return .mild }
        return nil
    }

    static func guessedFormat(in cmd: String) -> CreativeFormat {
        if cmd.contains("marvel") || cmd.contains("thor")
            || cmd.contains("loki") || cmd.contains("thanos") {
            return .marvel
        }
        if cmd.contains("solo") || cmd.contains("tripod")
            || cmd.contains("akela") { return .soloTripod }
        if cmd.contains("part 2") || cmd.contains("part 3")
            || cmd.contains("sequel") { return .sequel }
        if cmd.contains("rap") { return .rap }
        if cmd.contains("rant") { return .rant }
        return .dostFamily
    }

    /// "Marvel reference, Papa ka gussa aur Ulhasnagar ki local train"
    /// -> three ingredients. Splits on commas and " aur ".
    static func parseList(_ raw: String) -> [String] {
        let cleaned = stripLeadIns(raw)
        var parts: [String] = []
        for chunk in cleaned.split(separator: ",") {
            for piece in chunk.components(separatedBy: " aur ") {
                let item = piece.trimmingCharacters(
                    in: .whitespacesAndNewlines)
                if item.count >= 3 { parts.append(item) }
            }
        }
        return parts.isEmpty ? [cleaned] : Array(parts.prefix(6))
    }

    static func stripLeadIns(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in ["premise hai", "premise:", "idea hai", "situation hai",
                     "ingredients hain", "ingredients:", "jarvis,",
                     "jarvis "] {
            if text.lowercased().hasPrefix(lead) {
                text = String(text.dropFirst(lead.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return text
    }

    static func remainder(in raw: String, after markers: [String]) -> String? {
        let lowered = raw.lowercased()
        for marker in markers {
            if let range = lowered.range(of: marker) {
                let tail = String(raw[range.upperBound...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if tail.count >= 8 { return tail }
            }
        }
        return nil
    }
}
