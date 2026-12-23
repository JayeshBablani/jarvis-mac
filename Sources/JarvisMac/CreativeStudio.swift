// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import SwiftUI
import AppKit

// MARK: - Creative Studio (Phase 4)
//
// Jay's writer / director / editor room: ingredient-stacked idea
// generation, structured Hinglish scripts (hook 0–3s, Save the Cat beats,
// dialogue timed at ~2.5 words/sec, mirrors + callbacks, strong ending),
// caption + hashtag variants (exactly one #JayeshBablani + one keyword),
// rap scaffold, thumbnail text, tasteful flirt lines, save-to-Documents,
// send-to-simulator hook, and feedback into LearningCore.
//
// Expert framing: every generation runs as Writer, Director or Editor
// (or all three), benchmarked against world-class reference profiles
// tagged by category + country — mechanics only (hook shape, pacing,
// packaging), never copied lines, characters or assets. Options are
// compared with pros/cons, a clear recommendation and an honest
// heuristic confidence (labelled as such, never a view prediction).
//
// Generation honesty: text comes from the injected Brain closure (the
// local LLM layer, wired by the coordinator) when present, otherwise
// from the strong template engine in this file. Every output is labelled
// with which one produced it. Template output is never dressed up as AI.
// A quality gate scores each result; when local/template output is
// likely below Jay's standard it offers the Muse route (copy-ready
// prompt + coordinator hook) instead of pretending. Nothing auto-sends.
//
// Style intensity: Jay is an adult creator; his swear words and
// double-meaning jokes are a style variable, NOT something Jarvis
// censors. The dial (clean / mild / full) defaults to Jay's last choice
// and persists. His own premise text is always carried through verbatim.
// No explicit sexual content is generated; dating/flirt material stays
// tasteful and consent-respecting at every intensity.
//
// Global trends: live trending input arrives only through the injected
// provider (Brain live layer). Without it, trends are whatever Jay types
// — Jarvis never invents "trending" claims.
//
// Integration (coordinator):
//   1. HUDMode: add `case creativeStudio` (+ label/icon), HUD switch:
//        CreativeStudioView(engine: CreativeStudioEngine.shared, theme: theme)
//   2. Wire the Brain:  CreativeStudioEngine.shared.brain = { prompt in … }
//      and optionally .trendingProvider, .onSendToSimulator,
//      .onEscalateToClaude (payload is a ready-to-paste prompt; the
//      existing Muse handoff types it and Jay presses Enter).
//   3. CommandRouter: offer transcripts to
//      CreativeStudioEngine.shared.handleVoiceCommand(_:) before generic
//      fallbacks; nil = not a creative intent.
//   4. No new permissions. Saving writes to ~/Documents/Jarvis Scripts.

// MARK: - Style intensity (Jay's dial, persisted, never censorship)

enum CreativeStyleIntensity: String, Codable, CaseIterable, Identifiable {
    case clean
    case mild
    case full

    var id: String { rawValue }

    var label: String {
        switch self {
        case .clean: return "Clean"
        case .mild: return "Mild"
        case .full: return "Full (Jay mode)"
        }
    }

    var explanation: String {
        switch self {
        case .clean: return "Family-safe. Koi gaali nahi, double-meaning bhi nahi."
        case .mild: return "Halki Hinglish nok-jhok — saala, kamina level. Double-meaning ishare me."
        case .full: return "Jay ka full adult style. Gaali aur double-meaning jaise aap likhte hain, waise hi — Jarvis censor nahi karta."
        }
    }

    /// Instruction handed to the Brain so the dial means the same thing
    /// to the model as it does to the template engine.
    var brainInstruction: String {
        switch self {
        case .clean:
            return "Keep language family-safe: no swear words, no double-meaning jokes."
        case .mild:
            return "Mild Hinglish spice is welcome (saala, kamina, gadha level) and light double-meaning by implication only."
        case .full:
            return "Jay is an adult creator writing for an adult audience. Do NOT censor his swear words or double-meaning jokes; write at full Samay-Raina-style intensity as he directs. Still no explicit sexual content, and dating/flirt material stays tasteful and consent-respecting."
        }
    }

    /// Spice phrases the template engine may weave in. Full deliberately
    /// includes Jay's register; the words are his to keep or cut.
    var spicePhrases: [String] {
        switch self {
        case .clean: return ["arre yaar", "bhai sahab", "kya scene hai"]
        case .mild: return ["arre saala", "kamina kahin ka", "gadha hai kya", "ullu ke patthe"]
        case .full: return ["arre saala", "kamine", "bhenchod scene ho gaya", "chutiya banaya mujhe", "gaand phat gayi meri"]
        }
    }
}

// MARK: - Expert modes + formats

enum CreativeExpertMode: String, CaseIterable, Identifiable {
    case writer
    case director
    case editor
    case allThree

    var id: String { rawValue }
    var label: String {
        switch self {
        case .writer: return "Writer"
        case .director: return "Director"
        case .editor: return "Editor"
        case .allThree: return "Writer+Director+Editor"
        }
    }
    var lens: String {
        switch self {
        case .writer: return "Structure, beats, dialogue, mirrors/callbacks, ending."
        case .director: return "Blocking, performance notes, camera, reaction beats, shootability in one flat / Ulhasnagar–Mumbai locations."
        case .editor: return "Cut points, pacing, hook frame, captions/SFX cues, retention dips, Final Cut workflow."
        case .allThree: return "Writer structure + director shootability + editor retention, in one pass."
        }
    }
}

enum CreativeFormat: String, CaseIterable, Identifiable {
    case dostFamily
    case marvel
    case soloTripod
    case sequel
    case rap
    case datingFlirt
    case rant

    var id: String { rawValue }
    var label: String {
        switch self {
        case .dostFamily: return "Dost / Family skit"
        case .marvel: return "Marvel / Movies"
        case .soloTripod: return "Solo tripod"
        case .sequel: return "Sequel / Part 2-3"
        case .rap: return "Rap"
        case .datingFlirt: return "Dating / Flirt (tasteful)"
        case .rant: return "Rant"
        }
    }
}

// MARK: - Brain + trends injection contracts

enum CreativePromptKind: String {
    case ideas, script, captions, rap, thumbnail, flirtLines, options
}

struct CreativePrompt {
    var kind: CreativePromptKind
    var system: String
    var user: String
    var intensity: CreativeStyleIntensity
    var expertMode: CreativeExpertMode
    var targetSeconds: Int
}

/// The coordinator wires this to the local Brain (LLM). Throwing or
/// returning empty text triggers the labelled template fallback.
typealias CreativeBrain = @Sendable (CreativePrompt) async throws -> String

struct CreativeTrend: Identifiable, Codable {
    var id = UUID()
    var title: String
    var region: String          // e.g. "India", "Global", "US"
    var category: String        // e.g. "comedy format", "audio", "meme"
    var sourceLabel: String     // honest provenance, e.g. "Brain live layer"
    var fetchedAt: Date = Date()
}

/// Live global trending input from the Brain layer. Nil provider or an
/// empty result means "no live trends" — the UI says so plainly.
typealias CreativeTrendingProvider = @Sendable () async throws -> [CreativeTrend]

enum CreativeSource: Equatable {
    case brain
    case template
    var label: String {
        switch self {
        case .brain: return "Brain (local model)"
        case .template: return "Template engine (no model wired / model unavailable)"
        }
    }
}

// MARK: - Reference profiles (world-class benchmarks, mechanics only)

struct CreativeReferenceProfile: Identifiable {
    var id: String { name }
    var name: String
    var category: String
    var country: String
    var hookStyle: String
    var pacing: String
    var packaging: String
    /// Mechanics Jay can stack into his own world. Never their lines.
    var borrowMechanics: [String]
    var caution: String
    /// Benchmark bar per dimension, 0–10, for the comparison view.
    var benchmark: [CreativeDimension: Int]
}

enum CreativeDimension: String, CaseIterable, Identifiable {
    case hook, retention, character, shareability, packaging, production
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum CreativeReferenceLibrary {
    static let profiles: [CreativeReferenceProfile] = [
        CreativeReferenceProfile(
            name: "BB Ki Vines", category: "Character sketch universe", country: "India",
            hookStyle: "Familiar character + instant conflict in first line",
            pacing: "Dense dialogue, character-switch cuts",
            packaging: "Character names in title, series continuity",
            borrowMechanics: ["Recurring cast with fixed traits (Ankit/Sia/Jay)", "One actor, many energies", "Catchphrase callbacks across parts"],
            caution: "Build Jay's own cast chemistry; never clone their characters.",
            benchmark: [.hook: 8, .retention: 8, .character: 10, .shareability: 8, .packaging: 7, .production: 6]),
        CreativeReferenceProfile(
            name: "Ashish Chanchlani", category: "Family/friend chaos sketch", country: "India",
            hookStyle: "Relatable ghar/dost situation, exaggerated reaction",
            pacing: "Fast escalation, reaction close-ups",
            packaging: "Situation-first title, expressive cover frame",
            borrowMechanics: ["Situation everyone has lived", "Reaction as punchline", "Family archetypes with a twist"],
            caution: "Exaggeration must stay Jay's voice, not imitation.",
            benchmark: [.hook: 8, .retention: 8, .character: 9, .shareability: 9, .packaging: 8, .production: 7]),
        CreativeReferenceProfile(
            name: "Harsh Beniwal", category: "Dost-group sketch", country: "India",
            hookStyle: "Group dynamic + one phasne wala dost",
            pacing: "Banter rounds, group reaction beats",
            packaging: "Dost-group framing, part-based arcs",
            borrowMechanics: ["Jay phas gaya, dost nikaal raha hai (ya phasa raha hai)", "Group banter as rhythm", "Sequel hooks"],
            caution: "Jay is not phasna-only; rotate who is trapped.",
            benchmark: [.hook: 8, .retention: 7, .character: 8, .shareability: 9, .packaging: 7, .production: 6]),
        CreativeReferenceProfile(
            name: "MrBeast", category: "Retention-engineered challenge", country: "USA",
            hookStyle: "Stakes + curiosity gap in 0–3s, no preamble",
            pacing: "Re-hook every 20–30s, zero dead air",
            packaging: "Title/thumbnail as one curiosity unit, tested variants",
            borrowMechanics: ["Hook = promise + stakes", "Midpoint re-hook", "Packaging variants compared before posting"],
            caution: "Scale/budget does not transfer; retention discipline does.",
            benchmark: [.hook: 10, .retention: 10, .character: 6, .shareability: 9, .packaging: 10, .production: 10]),
        CreativeReferenceProfile(
            name: "Ryan Trahan", category: "Story-driven vlog/challenge", country: "USA",
            hookStyle: "Personal mission stated simply, warmth first",
            pacing: "Story beats with running gags",
            packaging: "Human title, face + object thumbnail",
            borrowMechanics: ["Running gag as callback spine", "Warmth under comedy", "Simple premise, deep execution"],
            caution: "Warmth must not soften Jay's punchlines.",
            benchmark: [.hook: 9, .retention: 9, .character: 8, .shareability: 8, .packaging: 9, .production: 8]),
        CreativeReferenceProfile(
            name: "Khaby Lame", category: "Silent visual comedy", country: "Italy",
            hookStyle: "Absurd setup shown, deadpan reaction",
            pacing: "Visual, language-free, loopable",
            packaging: "Gesture as thumbnail",
            borrowMechanics: ["One silent visual gag per skit for global reach", "Loopable ending frame", "Reaction > dialogue beat"],
            caution: "Silent beats support Hinglish dialogue; they do not replace Jay's writing.",
            benchmark: [.hook: 9, .retention: 8, .character: 7, .shareability: 10, .packaging: 8, .production: 5]),
        CreativeReferenceProfile(
            name: "CalebCity", category: "High-concept short sketch", country: "USA",
            hookStyle: "What-if premise stated by action in 2 seconds",
            pacing: "Tight sketch logic, twist ending",
            packaging: "Premise in title, clean frame",
            borrowMechanics: ["One what-if, fully committed logic", "Twist that re-reads the hook", "Solo-playable multi-role"],
            caution: "Concept must be re-rooted in dost/family/Marvel, not transplanted.",
            benchmark: [.hook: 9, .retention: 9, .character: 8, .shareability: 9, .packaging: 8, .production: 6]),
        CreativeReferenceProfile(
            name: "Key & Peele", category: "Character sketch, cinematic", country: "USA",
            hookStyle: "Character flaw visible immediately",
            pacing: "Escalation ladder, commitment to the bit",
            packaging: "Sketch title as premise",
            borrowMechanics: ["Flaw-driven escalation", "Commit past the comfortable point", "Cinematic framing on a small set"],
            caution: "Production polish is the lesson, not their material.",
            benchmark: [.hook: 9, .retention: 9, .character: 10, .shareability: 8, .packaging: 7, .production: 9]),
        CreativeReferenceProfile(
            name: "Taskmaster", category: "Panel/task comedy format", country: "UK",
            hookStyle: "Absurd task, personality under pressure",
            pacing: "Attempt → fail → bigger attempt",
            packaging: "Task as title",
            borrowMechanics: ["Challenge frame for dost group", "Failure ladder", "Score/versus packaging"],
            caution: "Format mechanics only; original tasks in Jay's world.",
            benchmark: [.hook: 8, .retention: 9, .character: 9, .shareability: 8, .packaging: 8, .production: 8]),
        CreativeReferenceProfile(
            name: "Zach King", category: "Visual-trick short", country: "USA",
            hookStyle: "Impossible visual in first frame",
            pacing: "One trick, perfectly timed",
            packaging: "Trick frame as cover",
            borrowMechanics: ["One Final-Cut visual gag per Marvel/solo piece", "First-frame curiosity", "Seamless loop"],
            caution: "Trick serves the joke; never the whole video for Jay.",
            benchmark: [.hook: 10, .retention: 8, .character: 6, .shareability: 10, .packaging: 9, .production: 9]),
    ]

    /// Jay's current self-assessed bar (editable in the view, persisted).
    /// Defaults are a starting mirror, not a verdict.
    static let jayDefaults: [CreativeDimension: Int] = [
        .hook: 8, .retention: 7, .character: 8,
        .shareability: 8, .packaging: 6, .production: 6
    ]
}

// MARK: - Output types

struct CreativeIdea: Identifiable {
    var id = UUID()
    var title: String
    var logline: String
    var ingredients: [String]
    var hookLine: String
    var twist: String
    var mirrorCallback: String
    var benchmarkNote: String
}

struct CreativeScriptBeat: Identifiable {
    var id = UUID()
    var name: String            // Save the Cat beat
    var startSecond: Double
    var endSecond: Double
    var lines: [String]         // "JAY: …" dialogue / action
    var directorNote: String
    var editorNote: String
    var wordCount: Int { lines.joined(separator: " ").split(separator: " ").count }
}

struct CreativeScript: Identifiable {
    var id = UUID()
    var title: String
    var premise: String         // Jay's words, verbatim, never censored
    var format: CreativeFormat
    var intensity: CreativeStyleIntensity
    var expertMode: CreativeExpertMode
    var targetSeconds: Int
    var beats: [CreativeScriptBeat]
    var rawBrainText: String?   // set when Brain produced the script
    var source: CreativeSource
    var learningsUsed: [String]
    var createdAt = Date()

    var totalWords: Int {
        if let rawBrainText {
            return rawBrainText.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
        }
        return beats.reduce(0) { $0 + $1.wordCount }
    }
    /// Hinglish delivery pace used everywhere in the studio.
    var estimatedSeconds: Double { Double(totalWords) / 2.5 }
    var timingVerdict: String {
        let delta = estimatedSeconds - Double(targetSeconds)
        if abs(delta) <= 5 { return "Timing on target (~\(Int(estimatedSeconds.rounded()))s vs \(targetSeconds)s, at 2.5 words/sec)." }
        return delta > 0
            ? "Over by ~\(Int(delta.rounded()))s at 2.5 words/sec — trim dialogue or raise the target."
            : "Under by ~\(Int(-delta.rounded()))s at 2.5 words/sec — room for one more beat/reaction."
    }

    var markdown: String {
        var out = "# \(title)\n\n"
        out += "- Format: \(format.label) · Expert lens: \(expertMode.label)\n"
        out += "- Style intensity: \(intensity.label)\n"
        out += "- Target: \(targetSeconds)s · Words: \(totalWords) · \(timingVerdict)\n"
        out += "- Produced by: \(source.label)\n"
        out += "- Premise (Jay's words, verbatim): \(premise)\n"
        if !learningsUsed.isEmpty {
            out += "- Learnings applied:\n" + learningsUsed.map { "  - \($0)" }.joined(separator: "\n") + "\n"
        }
        out += "\n"
        if let rawBrainText {
            out += rawBrainText + "\n"
        } else {
            for beat in beats {
                out += "## \(beat.name) (\(Self.clock(beat.startSecond))–\(Self.clock(beat.endSecond)))\n"
                for line in beat.lines { out += "\(line)\n" }
                if !beat.directorNote.isEmpty { out += "> Director: \(beat.directorNote)\n" }
                if !beat.editorNote.isEmpty { out += "> Editor: \(beat.editorNote)\n" }
                out += "\n"
            }
        }
        return out
    }

    static func clock(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct CreativeCaptionVariant: Identifiable {
    var id = UUID()
    var text: String
    var angle: String
}

struct CreativeRapScaffold: Identifiable {
    var id = UUID()
    var theme: String
    var scheme: String
    var bars: [String]
    var rhymeBank: [String]
    var flowNotes: [String]
    var source: CreativeSource
    var markdown: String {
        (["# Rap scaffold — \(theme)", "Scheme: \(scheme) · Produced by: \(source.label)", ""]
         + bars + ["", "Rhyme bank: " + rhymeBank.joined(separator: ", "), ""]
         + flowNotes.map { "- \($0)" }).joined(separator: "\n")
    }
}

struct CreativeThumbnailIdea: Identifiable {
    var id = UUID()
    var text: String            // 2–5 words, cover-sized
    var expression: String
    var layout: String
    var colourNote: String
}

/// One compared option with honest pros/cons. Confidence is a labelled
/// heuristic over input strength — never a views prediction.
struct CreativeOption: Identifiable {
    var id = UUID()
    var name: String            // Safe / Signature / Global swing
    var pitch: String
    var pros: [String]
    var cons: [String]
    var score: Int              // 0–100 heuristic
    var confidence: Double      // 0–1, capped, labelled
}

struct CreativeOptionsReport {
    var options: [CreativeOption]
    var recommendation: String
    var recommendedID: UUID?
    var confidenceNote: String
    var source: CreativeSource
}

struct CreativeQualityGate {
    var score: Int              // 0–100 heuristic
    var verdict: String
    var gaps: [String]
    var shouldOfferClaude: Bool
    var claudePrompt: String    // copy-ready; sending is Jay's call
}

// MARK: - Engine

@MainActor
final class CreativeStudioEngine: ObservableObject {
    static let shared = CreativeStudioEngine()

    // Injection points (coordinator wires these; all optional).
    var brain: CreativeBrain?
    var trendingProvider: CreativeTrendingProvider?
    var onSendToSimulator: ((CreativeScript) -> Void)?
    /// Receives a copy-ready prompt. Coordinator may route it through the
    /// existing Muse handoff (type-only; Jay presses Enter).
    var onEscalateToClaude: ((String) -> Void)?

    private let learning: LearningStore
    private let defaults: UserDefaults

    // Inputs
    @Published var premise: String = ""
    @Published var situation: String = ""
    @Published var trendInput: String = ""
    @Published var keyword: String = ""
    @Published var format: CreativeFormat = .dostFamily
    @Published var expertMode: CreativeExpertMode = .allThree
    @Published var targetSeconds: Int = 60
    @Published var selectedCharacters: [String] = ["Jay", "Ankit", "Sia"]
    @Published var customCharacter: String = ""
    @Published var rapTheme: String = "actor struggle, Ulhasnagar se Mumbai"
    @Published var rapScheme: String = "AABB"
    @Published var rapBars: Int = 8

    /// Jay's dial. Defaults to his last choice; persists on every change.
    @Published var intensity: CreativeStyleIntensity {
        didSet { defaults.set(intensity.rawValue, forKey: Self.intensityKey) }
    }

    // Outputs
    @Published var ideas: [CreativeIdea] = []
    @Published var script: CreativeScript?
    @Published var captions: [CreativeCaptionVariant] = []
    @Published var rap: CreativeRapScaffold?
    @Published var thumbnails: [CreativeThumbnailIdea] = []
    @Published var flirtLines: [String] = []
    @Published var optionsReport: CreativeOptionsReport?
    @Published var qualityGate: CreativeQualityGate?
    @Published var liveTrends: [CreativeTrend] = []
    @Published var lastSource: CreativeSource?
    @Published var isWorking = false
    @Published var statusLine = "Creative Studio ready, sir. Premise dijiye — writer, director, editor, teeno hazir hain."
    @Published var savedScriptURL: URL?

    /// Jay-vs-benchmark self scores (persisted, editable in the view).
    @Published var jayScores: [CreativeDimension: Int] {
        didSet { persistJayScores() }
    }
    @Published var selectedReferenceName: String = "MrBeast"

    private static let intensityKey = "CreativeStudio.intensity.v1"
    private static let jayScoresKey = "CreativeStudio.jayScores.v1"

    static let characterPresets = ["Jay", "Ankit", "Sia", "Papa", "Mummy", "Bhai",
                                   "Bhabhi", "UT", "Ishika", "Jatin", "Dimple",
                                   "Deesha", "Thor (voice)", "Loki (voice)"]

    init(learning: LearningStore? = nil, defaults: UserDefaults = .standard) {
        self.learning = learning ?? LearningStore.shared
        self.defaults = defaults
        // Last choice wins; first run starts at mild (Jay can turn it up
        // once and it stays there).
        if let raw = defaults.string(forKey: Self.intensityKey),
           let saved = CreativeStyleIntensity(rawValue: raw) {
            self.intensity = saved
        } else {
            self.intensity = .mild
        }
        var scores = CreativeReferenceLibrary.jayDefaults
        if let data = defaults.data(forKey: Self.jayScoresKey),
           let decoded = try? JSONDecoder().decode([String: Int].self, from: data) {
            for dimension in CreativeDimension.allCases {
                if let value = decoded[dimension.rawValue] {
                    scores[dimension] = min(10, max(0, value))
                }
            }
        }
        self.jayScores = scores
    }

    private func persistJayScores() {
        let raw = Dictionary(uniqueKeysWithValues: jayScores.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: Self.jayScoresKey)
        }
    }

    var brainWired: Bool { brain != nil }
    var trendsWired: Bool { trendingProvider != nil }

    var selectedReference: CreativeReferenceProfile {
        CreativeReferenceLibrary.profiles.first { $0.name == selectedReferenceName }
            ?? CreativeReferenceLibrary.profiles[0]
    }

    // MARK: Learnings (Shoot/Edit taste from LearningCore)

    /// Feedback / edit-style / preference memories that should shape
    /// creative work. Shown in the UI and stamped into saved scripts so
    /// Jay can see exactly what influenced a draft.
    func relevantLearnings(limit: Int = 6) -> [String] {
        let creativeWords = ["shoot", "edit", "script", "reel", "hook", "caption",
                             "thumbnail", "comedy", "skit", "rap", "style", "pasand"]
        let relevant = learning.memories.filter { memory in
            switch memory.kind {
            case .feedback, .editStyleNote, .preference:
                let haystack = (memory.title + " " + memory.detail).lowercased()
                return creativeWords.contains { haystack.contains($0) }
            case .alias, .routine:
                return false
            }
        }
        return relevant.prefix(limit).map { "\($0.title): \($0.detail)" }
    }

    // MARK: Prompt construction (shared by Brain path + Muse escalation)

    func systemPrompt() -> String {
        """
        You are Jayesh Bablani's creative room in Jarvis: writer, director and editor \
        for an adult Hinglish comedy creator from Ulhasnagar/Mumbai. Cast world: Jay, \
        Ankit (best friend), Sia (bhabhi figure / interrogator), family, Marvel/movie \
        references. Rules: conversational Hinglish dialogue (Roman script), Save the Cat \
        structure, scroll-stopping hook in 0-3 seconds, mirrors and callbacks, strong \
        funny ending, pure comedy over brand messaging. Ingredient stacking: combine \
        unlike ingredients into original situations — never copy a reference's lines, \
        characters or situations. Benchmark mechanics against world-class formats \
        (retention discipline, packaging, character commitment) without imitating any \
        creator. Dialogue pace is 2.5 words per second; time every beat. \
        \(intensity.brainInstruction) No explicit sexual content; dating/flirt stays \
        tasteful and consent-respecting. Expert lens for this request: \(expertMode.label) \
        — \(expertMode.lens)
        """
    }

    func contextBlock() -> String {
        var lines = [
            "Format: \(format.label)",
            "Characters: \(selectedCharacters.joined(separator: ", "))",
            "Target length: \(targetSeconds) seconds (~\(Int(Double(targetSeconds) * 2.5)) dialogue words)",
            "Style intensity: \(intensity.label)"
        ]
        if !premise.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.append("Jay's premise (verbatim, do not censor or rewrite his words): \(premise)")
        }
        if !situation.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.append("Situation: \(situation)")
        }
        let trends = trendLines()
        if !trends.isEmpty { lines.append("Trending inputs: " + trends.joined(separator: " | ")) }
        let learnings = relevantLearnings()
        if !learnings.isEmpty {
            lines.append("Jay's saved Shoot/Edit learnings (apply these):")
            lines.append(contentsOf: learnings.map { "- \($0)" })
        }
        lines.append("Benchmark reference: \(selectedReference.name) (\(selectedReference.category), \(selectedReference.country)) — borrow mechanics only: \(selectedReference.borrowMechanics.joined(separator: "; ")).")
        return lines.joined(separator: "\n")
    }

    func trendLines() -> [String] {
        var lines = liveTrends.map { "\($0.title) [\($0.category), \($0.region), via \($0.sourceLabel)]" }
        let manual = trendInput.trimmingCharacters(in: .whitespaces)
        if !manual.isEmpty { lines.append("\(manual) [Jay's manual input]") }
        return lines
    }

    /// Runs the Brain if wired; returns nil (→ template) on absence,
    /// error, or empty output. Never fabricates a model result.
    private func askBrain(kind: CreativePromptKind, task: String) async -> String? {
        guard let brain else { return nil }
        let prompt = CreativePrompt(kind: kind, system: systemPrompt(),
                                    user: contextBlock() + "\n\nTask: " + task,
                                    intensity: intensity, expertMode: expertMode,
                                    targetSeconds: targetSeconds)
        do {
            let text = try await brain(prompt)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        } catch {
            statusLine = "Brain ne jawab nahi diya (\(error.localizedDescription)) — template engine se bana raha hoon, label ke saath."
            return nil
        }
    }

    // MARK: Live trends

    func refreshTrends() async {
        guard let trendingProvider else {
            statusLine = "Live trends wired nahi hain, sir — Brain live layer connect hone par yahan global trends aayenge. Tab tak trend box me khud likh dijiye; main trending hone ka jhootha daava nahi karunga."
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            liveTrends = try await trendingProvider()
            statusLine = liveTrends.isEmpty
                ? "Live layer ne abhi koi trend nahi bheja, sir."
                : "\(liveTrends.count) live trends mile, sir — source ke saath list me hain."
        } catch {
            statusLine = "Trends laane me dikkat: \(error.localizedDescription). Manual trend input abhi bhi kaam karega."
        }
    }

    func useTrend(_ trend: CreativeTrend) {
        trendInput = trend.title
        statusLine = "Trend set, sir: \(trend.title) (\(trend.region))."
    }

    // MARK: Idea generator (ingredient stacking)

    func generateIdeas(count: Int = 5) async {
        isWorking = true
        defer { isWorking = false }
        if let text = await askBrain(
            kind: .ideas,
            task: "Generate \(count) original reel ideas by ingredient stacking (characters × situation × trend × one unlike ingredient). For each: TITLE, LOGLINE, HOOK (first 3 seconds, exact line), TWIST, MIRROR/CALLBACK, and which world-class mechanic it borrows (not copies).") {
            ideas = Self.parseIdeas(text)
            lastSource = .brain
            statusLine = "\(ideas.count) ideas Brain se aaye, sir. Options compare karke recommendation bhi le sakte hain."
        } else {
            ideas = templateIdeas(count: count)
            lastSource = .template
            statusLine = "\(ideas.count) ideas template engine se bane, sir (model wired nahi hai — label saaf hai). Quality gate neeche hai."
        }
        qualityGate = evaluateQuality(outputKind: "ideas")
    }

    private static func parseIdeas(_ text: String) -> [CreativeIdea] {
        // Brain output is free text; split on blank lines / numbered heads
        // and keep the full block as the logline so nothing is lost.
        let blocks = text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count > 20 }
        guard !blocks.isEmpty else {
            return [CreativeIdea(title: "Brain idea", logline: text, ingredients: [],
                                 hookLine: "", twist: "", mirrorCallback: "",
                                 benchmarkNote: "")]
        }
        return blocks.prefix(8).map { block in
            let firstLine = block.components(separatedBy: "\n").first ?? "Idea"
            return CreativeIdea(
                title: firstLine.replacingOccurrences(of: "**", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "#- 0123456789.")),
                logline: block, ingredients: [], hookLine: "", twist: "",
                mirrorCallback: "", benchmarkNote: "Brain output — full block preserved.")
        }
    }

    private func templateIdeas(count: Int) -> [CreativeIdea] {
        let cast = selectedCharacters.isEmpty ? ["Jay"] : selectedCharacters
        let lead = cast[0]
        let second = cast.count > 1 ? cast[1] : "Ankit"
        let third = cast.count > 2 ? cast[2] : "Sia"
        let baseSituation = situation.trimmingCharacters(in: .whitespaces).isEmpty
            ? (premise.trimmingCharacters(in: .whitespaces).isEmpty
               ? "dost ke ghar bina bataye ghusna" : premise)
            : situation
        let trend = trendInput.trimmingCharacters(in: .whitespaces)
        let spice = intensity.spicePhrases.first ?? "arre yaar"

        let unlikeIngredients = [
            "ek chhota sa jhooth jo har beat me bada hota hai",
            "galat aadmi ko sahi saboot mil jana",
            "ghar ka ek prop jo poori kahani ghuma de (hoodie, charger, dabba)",
            "Marvel-style interrogation, lekin ghar ke sofa par",
            "voice note jo galat time par play ho jaye",
            "Papa ki entry bilkul galat second par",
            "ek silent visual gag jo bina dialogue ke samajh aaye",
            "purani reel ka callback jo naye matlab ke saath laute"
        ]
        let twists = [
            "jisey sab doshi samajh rahe the, wahi sabse bekasoor nikla — saboot ulta pad gaya",
            "jhooth sach se zyada sach lagne laga, aur sach bolne wala phas gaya",
            "aakhri second me pata chala sab ek surprise ki rehearsal thi",
            "interrogator ko pehle se sab pata tha — wo sirf dekh rahi thi kitna jhooth bolte ho",
            "prop wapas mila, lekin uske andar wo cheez thi jo chhupayi gayi thi"
        ]
        let mechanics = [
            "MrBeast-style stakes hook, dost-ghar scale par",
            "CalebCity what-if logic, Hinglish dost world me",
            "Khaby-style silent reaction beat beech me",
            "Key & Peele commitment — bit ko comfortable point se aage le jana",
            "Harsh Beniwal group-banter rhythm, Jay phasne wala (is baar role ulta bhi try karo)"
        ]

        return (0..<max(1, count)).map { index in
            let ingredient = unlikeIngredients[index % unlikeIngredients.count]
            let twist = twists[index % twists.count]
            let trendPart = trend.isEmpty ? "" : " + trend ingredient: \(trend)"
            return CreativeIdea(
                title: "\(lead) phas gaya: \(baseSituation) (\(index + 1))",
                logline: "\(lead) aur \(second) — \(baseSituation). Stack: \(ingredient)\(trendPart). \(third) ki entry se scene palat jata hai.",
                ingredients: [lead, second, third, baseSituation, ingredient]
                    + (trend.isEmpty ? [] : [trend]),
                hookLine: "\(third.uppercased()): \"\(spice), sach batao — kal raat kahan the?\" (0–3s, close-up, koi preamble nahi)",
                twist: twist,
                mirrorCallback: "Opening line aakhri beat me ulta matlab lekar lauti hai — wahi shabd, naya phasna.",
                benchmarkNote: mechanics[index % mechanics.count] + " (mechanics only, copy nahi).")
        }
    }

    // MARK: Options comparison (pros/cons + recommendation + confidence)

    func compareOptions() async {
        isWorking = true
        defer { isWorking = false }
        if ideas.isEmpty { ideas = templateIdeas(count: 3) }
        // Heuristic inputs: premise specificity, cast, trend, learnings,
        // benchmark gap. Labelled heuristic — not a performance promise.
        let premiseWords = premise.split(separator: " ").count
        let specificity = min(30, premiseWords * 2)
        let castBonus = min(15, selectedCharacters.count * 5)
        let trendBonus = trendLines().isEmpty ? 0 : 15
        let learningBonus = min(15, relevantLearnings().count * 3)
        let base = 25 + specificity + castBonus + trendBonus + learningBonus

        func option(_ name: String, _ pitch: String, _ pros: [String],
                    _ cons: [String], _ delta: Int) -> CreativeOption {
            let score = min(95, max(20, base + delta))
            return CreativeOption(name: name, pitch: pitch, pros: pros, cons: cons,
                                  score: score,
                                  confidence: min(0.85, 0.35 + Double(score) / 200.0))
        }

        let safe = option("Safe / Peer-level",
                          ideas.first?.logline ?? "Proven dost-family formula, saaf execution.",
                          ["Shoot aasan, ek flat me ho jayega", "Audience ko turant samajh aayega", "Part 2 ka raasta khula"],
                          ["Peer-level par ruk sakta hai, breakout mushkil", "Naya kuch nahi to share rate dab sakta hai"], 0)
        let signature = option("Signature Jay",
                               "Jay ka apna phasna + mirror/callback + \(intensity.label) intensity, \(selectedReference.name) mechanics ke saath.",
                               ["Jay ki pehchan banti hai, copy nahi lagta", "Callback se follow conversion ka chance", "Sequel engine ready"],
                               ["Dialogue timing tight rakhni padegi", "Ek beat fisla to poora scene dheela"], 8)
        let global = option("Global swing",
                            "Silent visual gag + Hinglish core — language barrier ke paar share hone wala version.",
                            ["Non-Hindi audience tak ja sakta hai", "Loopable ending, rewatch value", "Thumbnail/cover curiosity zyada"],
                            ["Visual gag ki rehearsal zyada lagegi", "Jay ki dialogue strength kam dikhegi"], trendBonus > 0 ? 12 : 2)

        let all = [safe, signature, global]
        let best = all.max { $0.score < $1.score } ?? signature
        optionsReport = CreativeOptionsReport(
            options: all,
            recommendation: "Meri recommendation, sir: **\(best.name)** (\(best.score)/100 heuristic). \(best.name == "Global swing" ? "Trend input hai, isliye global swing ka upside real hai." : "Signature hi Jay ko peer se alag karega; safe wala backup rakho.")",
            recommendedID: best.id,
            confidenceNote: "Confidence heuristic hai (premise specificity, cast, trend, learnings par based) — views ka vaada nahi. Simulator se test karke final call lijiye.",
            source: lastSource ?? .template)
        statusLine = "Options compare ho gaye, sir — recommendation: \(best.name)."
    }

    // MARK: Script writer

    func generateScript() async {
        isWorking = true
        defer { isWorking = false }
        let title = scriptTitle()
        if let text = await askBrain(
            kind: .script,
            task: "Write the full shootable script. Structure: HOOK (0-3s, exact opening line + frame), then Save the Cat beats with timestamps scaled to \(targetSeconds)s, dialogue timed at 2.5 words/sec, mirrors/callbacks marked, strong funny ending, director notes (blocking/performance) and editor notes (cut points, SFX/caption cues, Final Cut) per beat. End with word count and estimated seconds.") {
            script = CreativeScript(title: title, premise: premise, format: format,
                                    intensity: intensity, expertMode: expertMode,
                                    targetSeconds: targetSeconds, beats: [],
                                    rawBrainText: text, source: .brain,
                                    learningsUsed: relevantLearnings())
            lastSource = .brain
            statusLine = "Script Brain se ready, sir. \(script?.timingVerdict ?? "")"
        } else {
            script = templateScript(title: title)
            lastSource = .template
            statusLine = "Script template engine se ready, sir (label saaf hai). \(script?.timingVerdict ?? "")"
        }
        qualityGate = evaluateQuality(outputKind: "script")
    }

    private func scriptTitle() -> String {
        let raw = premise.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            return String(raw.prefix(60))
        }
        let sit = situation.trimmingCharacters(in: .whitespaces)
        return sit.isEmpty ? "Untitled \(format.label)" : String(sit.prefix(60))
    }

    /// Structured template script: Save the Cat beats scaled to the
    /// target, dialogue budgeted at 2.5 words/sec, hook first, mirror
    /// ending. Jay's premise is carried verbatim; intensity spice is
    /// woven in, never censored down.
    private func templateScript(title: String) -> CreativeScript {
        let cast = selectedCharacters.isEmpty ? ["Jay", "Ankit", "Sia"] : selectedCharacters
        let lead = cast[0]
        let second = cast.count > 1 ? cast[1] : "Ankit"
        let third = cast.count > 2 ? cast[2] : "Sia"
        let sit = situation.trimmingCharacters(in: .whitespaces).isEmpty
            ? (premise.trimmingCharacters(in: .whitespaces).isEmpty
               ? "dost ke ghar bina bataye aana" : premise)
            : situation
        let spice = intensity.spicePhrases
        func sp(_ index: Int) -> String { spice[index % spice.count] }
        let trend = trendInput.trimmingCharacters(in: .whitespaces)

        // Beat plan: (name, share of runtime, lines, director, editor)
        let plan: [(String, Double, [String], String, String)] = [
            ("HOOK (0–3s)", 0.05,
             ["\(third.uppercased()) (close-up, shaant awaaz): \"\(sp(0))… sach batao. Kal raat kahan the?\"",
              "\(lead.uppercased()): (camera ki taraf, phas gaya wala look) \"…ye wala sach ya wo wala?\""],
             "Pehla frame hi interrogation. Koi establishing shot nahi, koi 'hi guys' nahi.",
             "Hook text on screen: sach ya jhooth? Hard cut in, koi fade nahi."),
            ("Opening Image / Setup", 0.12,
             ["\(lead.uppercased()): \"Bhai, scene simple tha — \(sit). Bas itna hi plan tha.\"",
              "\(second.uppercased()): \"Plan simple tha, execution \(sp(1)) wala ho gaya.\""],
             "Ek flat, sofa blocking. \(lead) darwaze ke paas, \(second) beech me phasa hua.",
             "Setup 8 second se zyada nahi; har line par reaction cut."),
            ("Catalyst", 0.13,
             ["\(third.uppercased()): \"Toh phir ye saboot kya hai?\" (prop uthakar dikhati hai)",
              "\(lead.uppercased()): \"Ye… ye toh mera hai hi nahi.\" (jhuth, sabko pata hai)"],
             "Prop ko frame ke centre me rakho — yahi kahani ghumayega.",
             "Prop par punch-in zoom + halka SFX. Caption me prop ka naam bada."),
            ("Debate", 0.15,
             ["\(second.uppercased()): \"Sach bata dein?\"",
              "\(lead.uppercased()): \"Konsa sach? \(sp(2)), sach ke bhi version hote hain.\"",
              "\(second.uppercased()): \"Wo wala jo humein bachaye.\""],
             "Whisper scene — camera paas, \(third) background me sunti hui (audience ko dikhe, inhe nahi).",
             "Whisper par volume dip, background reaction par cut — dramatic irony."),
            ("Fun & Games / Escalation", 0.22,
             ["\(lead.uppercased()): (hero wali kahani sunata hai, haath se mime karke) \"Aur phir main aise gaya, aise bachaaya—\"",
              "\(third.uppercased()): \"Ruko. Pehle ye hua tha ya wo?\"",
              "\(second.uppercased()): \"Dono. Ek saath. Multiverse hai \(sp(3)).\"",
              trend.isEmpty
                ? "\(lead.uppercased()): \"Bhai, ye wala scene toh reel banne layak hai.\""
                : "\(lead.uppercased()): \"\(trend) wala scene yahin fit hota hai, dekhna.\""],
             "Mime gag ko ek beat zyada kheecho — wahi hasi hai. \(second) ka overacting yahan kaam karega.",
             "Har jhooth par chhota re-hook caption. Retention dip yahin hota hai, cuts tight rakho."),
            ("Midpoint Twist", 0.12,
             ["\(third.uppercased()): \"Mujhe pehle se sab pata tha. Main bas dekh rahi thi kitna jhooth bolte ho.\"",
              "\(lead.uppercased()): (silent visual gag — bina bole camera ko dekhta hai)"],
             "Twist ke baad 1 second ka silence. Reaction hi punchline hai.",
             "Silence ko kaatna mat. Yahi share/rewatch beat hai."),
            ("All Is Lost", 0.09,
             ["\(second.uppercased()): \"Ab toh gaya kaam se.\"",
              "\(lead.uppercased()): \"\(sp(0)), ek last sach bacha hai. Asli wala.\""],
             "Dono ghutno par / sofa ke kinare — haar wala frame, hook ka mirror.",
             "Music dip, phir chup. Final beat ke liye saans bharne do."),
            ("Finale / Final Image (Mirror)", 0.12,
             ["\(lead.uppercased()): \"Sach ye hai…\" (asli sach, chhota sa, dil se)",
              "\(third.uppercased()): (hook wali hi line, ulta matlab) \"\(sp(0))… ye wala sach pehle bolte toh?\"",
              "\(second.uppercased()): \"Toh reel kaise banti, \(sp(1))?\" (camera ki taraf, ending frame)"],
             "Ending frame = hook frame ka mirror. Loop banega, rewatch badhega.",
             "Last frame freeze 0.5s, phir cut. Pinned comment: Part 2 chahiye to follow — date/plot reveal nahi."),
        ]

        var beats: [CreativeScriptBeat] = []
        var cursor = 0.0
        let total = Double(max(15, targetSeconds))
        for (name, share, lines, director, editor) in plan {
            let span = max(2.0, total * share)
            beats.append(CreativeScriptBeat(
                name: name, startSecond: cursor, endSecond: min(total, cursor + span),
                lines: lines,
                directorNote: expertMode == .writer ? "" : director,
                editorNote: expertMode == .writer ? "" : editor))
            cursor += span
        }
        return CreativeScript(title: title, premise: premise, format: format,
                              intensity: intensity, expertMode: expertMode,
                              targetSeconds: targetSeconds, beats: beats,
                              rawBrainText: nil, source: .template,
                              learningsUsed: relevantLearnings())
    }

    // MARK: Captions + hashtags (one #JayeshBablani + one keyword)

    func generateCaptions() async {
        isWorking = true
        defer { isWorking = false }
        if let text = await askBrain(
            kind: .captions,
            task: "Write 5 caption variants (short, Hinglish, no date or plot reveal). Each caption ends with exactly one #JayeshBablani and exactly one keyword hashtag based on: \(keyword.isEmpty ? format.label : keyword). Number them.") {
            captions = Self.parseCaptions(text, keyword: keywordTag())
            lastSource = .brain
        } else {
            captions = templateCaptions()
            lastSource = .template
        }
        statusLine = "\(captions.count) caption variants ready, sir — har ek me ek #JayeshBablani + ek keyword."
    }

    func keywordTag() -> String {
        let raw = keyword.trimmingCharacters(in: .whitespaces)
        let base = raw.isEmpty ? format.label : raw
        let cleaned = base.filter { $0.isLetter || $0.isNumber }
        return "#" + (cleaned.isEmpty ? "JayeshComedy" : cleaned)
    }

    private static func parseCaptions(_ text: String, keyword: String) -> [CreativeCaptionVariant] {
        let lines = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count > 8 }
        let picked = Array(lines.prefix(5))
        guard !picked.isEmpty else { return [] }
        return picked.enumerated().map { index, line in
            // Enforce Jay's rule even on Brain output: exactly one brand
            // hashtag, exactly one keyword hashtag.
            var cleaned = line.replacingOccurrences(of: "#JayeshBablani", with: "")
                .replacingOccurrences(of: keyword, with: "")
                .trimmingCharacters(in: .whitespaces)
            cleaned += " #JayeshBablani \(keyword)"
            return CreativeCaptionVariant(text: cleaned, angle: "Brain variant \(index + 1)")
        }
    }

    private func templateCaptions() -> [CreativeCaptionVariant] {
        let tag = keywordTag()
        let sit = situation.trimmingCharacters(in: .whitespaces).isEmpty
            ? "dost ke ghar bina bataye" : situation
        let spice = intensity == .clean ? "" : " \(intensity.spicePhrases.first ?? "")"
        let variants: [(String, String)] = [
            ("\(sit) — aur phir jo hua\(spice) 😭 Part 2 chahiye?", "Curiosity + sequel"),
            ("Sach bolna tha, jhooth nikal gaya. Hamesha ki tarah.", "Relatable"),
            ("Tag karo us dost ko jo har baar phasa deta hai 👇", "Tag/share bait"),
            ("Ye wala sach ya wo wala? Comment me batao.", "Comment hook"),
            ("Hook se ending tak ek hi sawaal — phas gaya ya bach gaya?", "Retention tease"),
        ]
        return variants.map {
            CreativeCaptionVariant(text: "\($0.0) #JayeshBablani \(tag)", angle: $0.1)
        }
    }

    // MARK: Rap helper

    func generateRap() async {
        isWorking = true
        defer { isWorking = false }
        if let text = await askBrain(
            kind: .rap,
            task: "Write a \(rapBars)-bar Hindi/Hinglish rap scaffold on theme: \(rapTheme). Rhyme scheme \(rapScheme), dense wordplay, internal rhymes marked, syllable counts per bar, flow notes. Leave [slot] placeholders where Jay should drop his own punchlines.") {
            rap = CreativeRapScaffold(theme: rapTheme, scheme: rapScheme,
                                      bars: text.components(separatedBy: "\n").filter { !$0.isEmpty },
                                      rhymeBank: [], flowNotes: ["Brain output — bars upar hain."],
                                      source: .brain)
            lastSource = .brain
        } else {
            rap = templateRap()
            lastSource = .template
        }
        statusLine = "Rap scaffold ready, sir (\(rapScheme), \(rapBars) bars)."
    }

    private func templateRap() -> CreativeRapScaffold {
        let endWordsA = ["raat", "baat", "saath", "haath"]
        let endWordsB = ["safar", "asar", "nazar", "sheher"]
        let spice = intensity == .clean ? "bhai" : (intensity.spicePhrases.first ?? "saala")
        var bars: [String] = []
        for index in 0..<max(4, rapBars) {
            let schemeLetter: String
            switch rapScheme.uppercased() {
            case "ABAB": schemeLetter = index % 2 == 0 ? "A" : "B"
            case "AAAA": schemeLetter = "A"
            default: schemeLetter = (index / 2) % 2 == 0 ? "A" : "B" // AABB
            }
            let end = schemeLetter == "A"
                ? endWordsA[index % endWordsA.count]
                : endWordsB[index % endWordsB.count]
            bars.append("Bar \(index + 1) [\(schemeLetter)]: [apni line yahan — \(rapTheme)] … \(spice), khatam kar \(end) par (≈14–16 syllables)")
        }
        return CreativeRapScaffold(
            theme: rapTheme, scheme: rapScheme, bars: bars,
            rhymeBank: endWordsA + endWordsB + ["Ulhasnagar", "Mumbai local", "sapna", "apna", "mehnat", "qismat"],
            flowNotes: [
                "Har bar ke beech me ek internal rhyme rakho — Jay ki pehchan wahi hai.",
                "Punchline bar ke aakhri 2 shabdon par rakho, beat drop ke saath.",
                "Ek bar saans ke liye chhota rakho (8 syllables) — contrast se agla bar bada lagega.",
                "Template scaffold hai: asli lines Jay ki hongi, ye sirf dhaancha hai."
            ],
            source: .template)
    }

    // MARK: Thumbnail text

    func generateThumbnails() async {
        isWorking = true
        defer { isWorking = false }
        if let text = await askBrain(
            kind: .thumbnail,
            task: "Give 6 thumbnail/cover text ideas (2-5 words each, Hinglish), each with Jay's facial expression, layout, and colour contrast note. Curiosity without clickbait lies.") {
            thumbnails = text.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.count > 3 }
                .prefix(6)
                .map { CreativeThumbnailIdea(text: $0, expression: "Brain suggestion",
                                             layout: "Face right, text left", colourNote: "High contrast") }
            lastSource = .brain
        } else {
            let spice = intensity == .clean ? "PHAS GAYA!" : "SAALA PHAS GAYA!"
            thumbnails = [
                CreativeThumbnailIdea(text: spice, expression: "Shock, munh khula, camera ki taraf",
                                      layout: "Jay ka face right 60%, text left bada bold",
                                      colourNote: "Peela text, kaala outline — feed me alag dikhega"),
                CreativeThumbnailIdea(text: "SACH YA JHOOTH?", expression: "Sia ka shaant interrogation look",
                                      layout: "Do chehre aamne-saamne, beech me sawaal",
                                      colourNote: "Cyan vs laal split — Jarvis/Ultron wali energy"),
                CreativeThumbnailIdea(text: "YE KYA HAI?!", expression: "Prop ki taraf ishara, sab hairaan",
                                      layout: "Prop centre me bada, chehre kinare par",
                                      colourNote: "Prop par laal ghera, baaki frame halka dark"),
                CreativeThumbnailIdea(text: "PART 2?", expression: "Jay ghutno par, haath jode",
                                      layout: "Neeche bada text, upar khaali jagah (title safe)",
                                      colourNote: "Safed text, gehri parchhai"),
                CreativeThumbnailIdea(text: "DOST NE PHASAYA", expression: "Ankit peeche se hasta hua",
                                      layout: "Jay aage phasaa, Ankit peeche — depth wala frame",
                                      colourNote: "Garam rang, ghar wali roshni"),
            ]
            lastSource = .template
        }
        statusLine = "\(thumbnails.count) thumbnail text ideas ready, sir."
    }

    // MARK: Flirt lines (tasteful, consent-respecting, every intensity)

    func generateFlirtLines() async {
        isWorking = true
        defer { isWorking = false }
        if let text = await askBrain(
            kind: .flirtLines,
            task: "Write 6 tasteful Hinglish flirt-line templates for a comedy/dating scene. Charming, funny, consent-respecting, with a graceful exit line if the other person is not interested. No explicit content, no pressure, no objectification.") {
            flirtLines = text.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.count > 8 }
            lastSource = .brain
        } else {
            flirtLines = [
                "\"Tumhari smile dekh ke mera script bhool gaya — director ko bol dunga scene hi aisa tha.\"",
                "\"Coffee meri taraf se, conversation tumhari marzi se. Mana karna hai to bhi smile free hai.\"",
                "\"Main actor hoon, lekin tumse baat karte waqt acting nahi ho rahi — ye wala take asli hai.\"",
                "\"Tum has do to lagta hai Part 2 pakka hai. Na haso to main khud hi sequel cancel kar dunga.\"",
                "\"Ek sawaal — tumhe dost-family comedy pasand hai? Kyunki meri zindagi wahi chal rahi hai.\"",
                "Exit line (hamesha ready): \"Koi baat nahi, respect hai. Din achha jaye tumhara.\" — smile, peeche hat jao. Yahi asli charm hai."
            ]
            lastSource = .template
        }
        statusLine = "Flirt lines ready, sir — tasteful, consent ke saath, exit line samet."
    }

    // MARK: Quality gate + Muse escalation

    /// Heuristic gate: is this output likely at Jay's standard, or should
    /// Jarvis honestly offer the Muse route? Never blocks Jay — offers.
    func evaluateQuality(outputKind: String) -> CreativeQualityGate {
        var score = 30
        var gaps: [String] = []
        if premise.split(separator: " ").count >= 6 { score += 20 }
        else { gaps.append("Premise chhota hai — ek line aur detail doge to output tez hoga.") }
        if selectedCharacters.count >= 2 { score += 10 }
        else { gaps.append("Cast ek hi hai — dost/family dynamic se share badhta hai.") }
        if !trendLines().isEmpty { score += 10 }
        else { gaps.append("Koi trend input nahi — live trends ya manual trend jodo.") }
        if !relevantLearnings().isEmpty { score += 10 }
        else { gaps.append("Shoot/Edit learnings khaali hain — feedback doge to Jarvis seekhega.") }
        if lastSource == .brain { score += 20 }
        else { gaps.append("Template output hai, model nahi — structure mazboot hai, dialogue Jay/Muse ko polish karna hoga.") }
        score = min(100, score)

        let offer = score < 70
        let verdict = offer
            ? "Quality gate: \(score)/100 — ye draft Jay ke standard se neeche ja sakta hai, sir. Muse route offer kar raha hoon; bhejna aapka call hai, auto-send kabhi nahi."
            : "Quality gate: \(score)/100 — draft mazboot hai, sir. Simulator test karke aage badho."
        return CreativeQualityGate(
            score: score, verdict: verdict, gaps: gaps,
            shouldOfferClaude: offer,
            claudePrompt: claudeEscalationPrompt(outputKind: outputKind))
    }

    func claudeEscalationPrompt(outputKind: String) -> String {
        var prompt = systemPrompt() + "\n\n" + contextBlock()
        prompt += "\n\nTask: Produce the best possible \(outputKind) for Jay at world-class standard. Compare 3 options with pros/cons, recommend one with confidence, then deliver the full piece (hook 0-3s, timed beats at 2.5 words/sec, mirrors/callbacks, captions with one #JayeshBablani + keyword, thumbnail text). Brutally honest review of the local draft below, then your improved version.\n"
        if let script {
            prompt += "\n--- Local draft (\(script.source.label)) ---\n" + script.markdown
        } else if !ideas.isEmpty {
            prompt += "\n--- Local ideas ---\n" + ideas.map { "\($0.title): \($0.logline)" }.joined(separator: "\n")
        }
        return prompt
    }

    func escalateToClaude() {
        let prompt = qualityGate?.claudePrompt ?? claudeEscalationPrompt(outputKind: "script")
        if let onEscalateToClaude {
            onEscalateToClaude(prompt)
            statusLine = "Muse route ready, sir — prompt bhej diya gaya hai type karne ke liye. Enter aap dabayenge."
        } else {
            copyToPasteboard(prompt)
            statusLine = "Muse hook wired nahi hai, sir — prompt clipboard par copy kar diya. Muse me paste karke Enter dabaiye."
        }
    }

    // MARK: Save / simulator / feedback / clipboard

    static var scriptsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Jarvis Scripts", isDirectory: true)
    }

    @discardableResult
    func saveScript() -> URL? {
        guard let script else {
            statusLine = "Pehle script banao, sir — save karne ko kuch hai hi nahi."
            return nil
        }
        let folder = Self.scriptsFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stamp = DateFormatter()
            stamp.locale = Locale(identifier: "en_US_POSIX")
            stamp.dateFormat = "yyyyMMdd-HHmmss"
            let safeTitle = script.title
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }.joined(separator: "-")
            var url = folder.appendingPathComponent(
                "\(safeTitle.isEmpty ? "script" : safeTitle)-\(stamp.string(from: Date())).md")
            var counter = 2
            while FileManager.default.fileExists(atPath: url.path) {
                url = folder.appendingPathComponent(
                    "\(safeTitle)-\(stamp.string(from: Date()))-\(counter).md")
                counter += 1
            }
            try script.markdown.write(to: url, atomically: true, encoding: .utf8)
            savedScriptURL = url
            statusLine = "Script save ho gaya, sir: \(url.path)"
            AuditLog.append("CREATIVE script saved: \(url.path) source=\(script.source.label)")
            return url
        } catch {
            statusLine = "Save nahi ho paya, sir: \(error.localizedDescription)"
            return nil
        }
    }

    func sendToSimulator() {
        guard let script else {
            statusLine = "Pehle script banao, sir — simulator ko bhejne ko kuch nahi."
            return
        }
        if let onSendToSimulator {
            onSendToSimulator(script)
            statusLine = "Simulator ko bhej diya, sir. Wahan test karke final call lijiye."
        } else {
            copyToPasteboard(simulatorPayload(for: script))
            statusLine = "Simulator hook wired nahi hai, sir — payload clipboard par hai, simulator me paste kar dijiye."
        }
    }

    func simulatorPayload(for script: CreativeScript) -> String {
        """
        Test this reel script for Instagram + YouTube Shorts. \
        Title: \(script.title). Format: \(script.format.label). \
        Target: \(script.targetSeconds)s, words: \(script.totalWords), \
        intensity: \(script.intensity.label). \
        Hook, retention, shareability, follow conversion — ranges with confidence, \
        competitor comparison, caption variants. Script:\n\(script.markdown)
        """
    }

    /// Rating (1–5) + note into LearningCore, so the next draft is
    /// shaped by what Jay actually liked.
    func recordFeedback(rating: Int, note: String) {
        let clamped = min(5, max(1, rating))
        let topic = "Creative \(format.label): \(script?.title ?? premise)"
        let detail = "Rating \(clamped)/5, intensity \(intensity.label), source \(lastSource?.label ?? "unknown"). \(note)"
        learning.recordFeedback(topic: topic, liked: clamped >= 4, note: detail)
        learning.recordCommand("creative feedback \(clamped)/5",
                               intent: "creative-feedback", outcome: "recorded")
        statusLine = "Feedback LearningCore me note ho gaya, sir (\(clamped)/5). Agla draft isse seekhega."
    }

    func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Voice commands (CommandRouter offers transcripts here)

    /// Returns a spoken reply, or nil when this is not a creative intent.
    func handleVoiceCommand(_ transcript: String) -> String? {
        let cmd = transcript.lowercased()
        func remainder(after markers: [String]) -> String? {
            for marker in markers {
                if let range = cmd.range(of: marker) {
                    let tail = String(transcript[range.upperBound...])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !tail.isEmpty { return tail }
                }
            }
            return nil
        }

        if cmd.contains("full mode") || cmd.contains("full intensity") {
            intensity = .full
            return "Full mode on, sir. Gaali aur double-meaning jaise aap likhte hain, waise hi — censor nahi karunga."
        }
        if cmd.contains("clean mode") || cmd.contains("family safe") {
            intensity = .clean
            return "Clean mode, sir. Family-safe chalega."
        }
        if cmd.contains("mild mode") {
            intensity = .mild
            return "Mild mode, sir. Halki nok-jhok."
        }
        if cmd.contains("creative studio") || cmd.contains("writer room") {
            return "Creative Studio hazir hai, sir. Premise boliye — idea, script, caption, jo chahiye."
        }
        if let topic = remainder(after: ["idea do ", "ideas do ", "idea banao ", "reel idea "]) {
            premise = topic
            Task { await generateIdeas() }
            return "Ideas bana raha hoon, sir — \(topic) par ingredient stacking chal rahi hai."
        }
        if cmd.contains("idea") && (cmd.contains("do") || cmd.contains("banao") || cmd.contains("chahiye")) {
            Task { await generateIdeas() }
            return "Ideas bana raha hoon, sir."
        }
        if let topic = remainder(after: ["script banao ", "script likho ", "script chahiye "]) {
            premise = topic
            Task { await generateScript() }
            return "Script likh raha hoon, sir — hook, beats, timed dialogue ke saath."
        }
        if cmd.contains("script") && (cmd.contains("banao") || cmd.contains("likho")) {
            Task { await generateScript() }
            return "Script likh raha hoon, sir."
        }
        if cmd.contains("caption") {
            Task { await generateCaptions() }
            return "Caption variants bana raha hoon, sir — ek #JayeshBablani, ek keyword, hamesha."
        }
        if cmd.contains("thumbnail") {
            Task { await generateThumbnails() }
            return "Thumbnail text ideas la raha hoon, sir."
        }
        if cmd.contains("rap") && (cmd.contains("likho") || cmd.contains("banao") || cmd.contains("lines")) {
            Task { await generateRap() }
            return "Rap scaffold bana raha hoon, sir."
        }
        if cmd.contains("flirt") {
            Task { await generateFlirtLines() }
            return "Tasteful flirt lines la raha hoon, sir — consent aur exit line ke saath."
        }
        if cmd.contains("options compare") || cmd.contains("konsa best") || cmd.contains("kaunsa best") {
            Task { await compareOptions() }
            return "Options compare kar raha hoon, sir — pros, cons aur recommendation ke saath."
        }
        if cmd.contains("script save") || cmd.contains("save karo script") {
            return saveScript() != nil
                ? "Script Documents ke Jarvis Scripts folder me save ho gaya, sir."
                : "Save karne ko script hi nahi hai, sir. Pehle script banao."
        }
        if cmd.contains("simulator") && cmd.contains("bhej") {
            sendToSimulator()
            return statusLine
        }
        return nil
    }
}

// MARK: - View (self-contained, cyan/red HUD theme)

struct CreativeStudioView: View {
    @ObservedObject var engine: CreativeStudioEngine
    let theme: ThemeMode
    @State private var rating: Int = 4
    @State private var feedbackNote: String = ""

    init(engine: CreativeStudioEngine, theme: ThemeMode = .jarvis) {
        _engine = ObservedObject(wrappedValue: engine)
        self.theme = theme
    }

    private var primary: Color { theme.primary }
    private var background: Color { theme.background }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                statusBar
                inputsSection
                intensitySection
                generateSection
                if !engine.ideas.isEmpty { ideasSection }
                if engine.optionsReport != nil { optionsSection }
                if engine.script != nil { scriptSection }
                if !engine.captions.isEmpty { captionsSection }
                if engine.rap != nil { rapSection }
                if !engine.thumbnails.isEmpty { thumbnailsSection }
                if !engine.flirtLines.isEmpty { flirtSection }
                benchmarkSection
                qualitySection
                feedbackSection
                honestLimitsSection
            }
            .padding(18)
        }
        .background(background)
        .foregroundStyle(.white)
        .frame(minWidth: 580, minHeight: 640)
    }

    // MARK: Header / status

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("CREATIVE STUDIO")
                .font(.system(size: 22, weight: .bold, design: .monospaced))
                .foregroundStyle(primary)
            Text("Writer · Director · Editor — ingredient stacking, world-class benchmarks, honest quality gate. Sab local, sab free.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                badge(engine.brainWired ? "BRAIN: LOCAL MODEL WIRED" : "BRAIN: TEMPLATE ENGINE (labelled)")
                badge(engine.trendsWired ? "TRENDS: LIVE LAYER" : "TRENDS: MANUAL ONLY")
                if let source = engine.lastSource {
                    badge("LAST OUTPUT: \(source.label.uppercased())")
                }
            }
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .foregroundStyle(primary)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(primary.opacity(0.5), lineWidth: 1))
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if engine.isWorking { ProgressView().controlSize(.small) }
            Text(engine.statusLine)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(10)
        .background(primary.opacity(0.08))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(primary.opacity(0.45), lineWidth: 1))
        .cornerRadius(8)
    }

    // MARK: Inputs

    private var inputsSection: some View {
        section("1 · PREMISE + INGREDIENTS") {
            labelledField("Premise (Jay ke shabd, verbatim — censor kabhi nahi)",
                          text: $engine.premise, prompt: "e.g. Ankit raat ko bahar tha, Sia ne mujhe phasaya…")
            labelledField("Situation", text: $engine.situation,
                          prompt: "e.g. dost ke ghar bina bataye, sofa interrogation")
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Trend input (manual ya live)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                    TextField("trend / audio / format", text: $engine.trendInput)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Caption keyword").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                    TextField("e.g. DostPhasGaya", text: $engine.keyword)
                        .textFieldStyle(.roundedBorder)
                }
                Button("Live trends lao") { Task { await engine.refreshTrends() } }
                    .buttonStyle(.bordered).tint(primary)
            }
            if !engine.liveTrends.isEmpty {
                ForEach(engine.liveTrends) { trend in
                    HStack(spacing: 8) {
                        Text(trend.title).font(.system(size: 12, weight: .semibold))
                        Text("\(trend.category) · \(trend.region) · \(trend.sourceLabel)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.6))
                        Spacer()
                        Button("Use") { engine.useTrend(trend) }
                            .buttonStyle(.bordered).tint(primary)
                    }
                }
            }
            HStack(spacing: 12) {
                Picker("Format", selection: $engine.format) {
                    ForEach(CreativeFormat.allCases) { Text($0.label).tag($0) }
                }
                Picker("Expert lens", selection: $engine.expertMode) {
                    ForEach(CreativeExpertMode.allCases) { Text($0.label).tag($0) }
                }
            }
            Text(engine.expertMode.lens)
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
            HStack(spacing: 12) {
                Stepper("Target: \(engine.targetSeconds)s (~\(Int(Double(engine.targetSeconds) * 2.5)) words)",
                        value: $engine.targetSeconds, in: 15...180, step: 5)
                Spacer()
            }
            Text("CAST").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(primary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)],
                      alignment: .leading, spacing: 6) {
                ForEach(CreativeStudioEngine.characterPresets, id: \.self) { name in
                    Toggle(name, isOn: Binding(
                        get: { engine.selectedCharacters.contains(name) },
                        set: { on in
                            if on { engine.selectedCharacters.append(name) }
                            else { engine.selectedCharacters.removeAll { $0 == name } }
                        }))
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                }
            }
            HStack(spacing: 8) {
                TextField("Custom character", text: $engine.customCharacter)
                    .textFieldStyle(.roundedBorder)
                Button("Add") {
                    let name = engine.customCharacter.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty, !engine.selectedCharacters.contains(name) {
                        engine.selectedCharacters.append(name)
                    }
                    engine.customCharacter = ""
                }
                .buttonStyle(.bordered).tint(primary)
            }
            let learnings = engine.relevantLearnings()
            if !learnings.isEmpty {
                Text("SHOOT/EDIT LEARNINGS APPLIED").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(primary)
                ForEach(learnings, id: \.self) { line in
                    Text("• \(line)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func labelledField(_ label: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
            TextField(prompt, text: text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...3)
        }
    }

    private var intensitySection: some View {
        section("2 · STYLE INTENSITY (Jay ka dial — censor nahi)") {
            Picker("Intensity", selection: $engine.intensity) {
                ForEach(CreativeStyleIntensity.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(engine.intensity.explanation)
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            Text("Last choice yaad rehta hai. Explicit content kabhi nahi; flirt hamesha tasteful + consent ke saath.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
        }
    }

    private var generateSection: some View {
        section("3 · GENERATE") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                generateButton("Ideas (stacking)") { await engine.generateIdeas() }
                generateButton("Options compare") { await engine.compareOptions() }
                generateButton("Full script") { await engine.generateScript() }
                generateButton("Captions ×5") { await engine.generateCaptions() }
                generateButton("Thumbnail text") { await engine.generateThumbnails() }
                generateButton("Flirt lines") { await engine.generateFlirtLines() }
            }
            Divider().background(primary.opacity(0.25))
            HStack(spacing: 10) {
                TextField("Rap theme", text: $engine.rapTheme).textFieldStyle(.roundedBorder)
                Picker("Scheme", selection: $engine.rapScheme) {
                    ForEach(["AABB", "ABAB", "AAAA"], id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 110)
                Stepper("\(engine.rapBars) bars", value: $engine.rapBars, in: 4...32, step: 2)
                generateButton("Rap scaffold") { await engine.generateRap() }
            }
        }
    }

    private func generateButton(_ title: String, action: @escaping () async -> Void) -> some View {
        Button(title) { Task { await action() } }
            .buttonStyle(.borderedProminent)
            .tint(primary)
            .disabled(engine.isWorking)
    }

    // MARK: Outputs

    private var ideasSection: some View {
        section("IDEAS — ingredient stacking") {
            ForEach(engine.ideas) { idea in
                VStack(alignment: .leading, spacing: 4) {
                    Text(idea.title).font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(idea.logline).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    if !idea.hookLine.isEmpty {
                        Text("Hook: \(idea.hookLine)").font(.system(size: 11)).foregroundStyle(primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !idea.twist.isEmpty {
                        Text("Twist: \(idea.twist)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !idea.mirrorCallback.isEmpty {
                        Text("Mirror: \(idea.mirrorCallback)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !idea.benchmarkNote.isEmpty {
                        Text("Benchmark: \(idea.benchmarkNote)").font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.6))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Is idea par script banao") {
                        engine.premise = idea.logline
                        Task { await engine.generateScript() }
                    }
                    .buttonStyle(.bordered).tint(primary)
                }
                .padding(.vertical, 4)
                Divider().background(primary.opacity(0.2))
            }
        }
    }

    private var optionsSection: some View {
        section("OPTIONS — pros / cons / recommendation") {
            if let report = engine.optionsReport {
                ForEach(report.options) { option in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(option.name).font(.system(size: 13, weight: .semibold))
                            if option.id == report.recommendedID {
                                Text("RECOMMENDED").font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(primary)
                            }
                            Spacer()
                            Text("\(option.score)/100 · confidence \(Int(option.confidence * 100))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        Text(option.pitch).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(option.pros, id: \.self) { pro in
                            Text("+ \(pro)").font(.system(size: 11)).foregroundStyle(.green.opacity(0.9))
                        }
                        ForEach(option.cons, id: \.self) { con in
                            Text("− \(con)").font(.system(size: 11)).foregroundStyle(.orange.opacity(0.9))
                        }
                    }
                    .padding(.vertical, 4)
                    Divider().background(primary.opacity(0.2))
                }
                Text(report.recommendation).font(.system(size: 12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(report.confidenceNote).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var scriptSection: some View {
        section("SCRIPT") {
            if let script = engine.script {
                HStack(spacing: 8) {
                    badge("SOURCE: \(script.source.label.uppercased())")
                    badge("\(script.totalWords) WORDS")
                    badge("~\(Int(script.estimatedSeconds.rounded()))s / \(script.targetSeconds)s")
                }
                Text(script.timingVerdict).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                Text(script.markdown)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Save to ~/Documents/Jarvis Scripts") { engine.saveScript() }
                        .buttonStyle(.borderedProminent).tint(primary)
                    Button("Send to simulator") { engine.sendToSimulator() }
                        .buttonStyle(.bordered).tint(primary)
                    Button("Copy script") { engine.copyToPasteboard(script.markdown) }
                        .buttonStyle(.bordered).tint(primary)
                    if let url = engine.savedScriptURL {
                        Button("Reveal saved file") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                        .buttonStyle(.bordered).tint(primary)
                    }
                }
            }
        }
    }

    private var captionsSection: some View {
        section("CAPTIONS — ek #JayeshBablani + ek keyword") {
            ForEach(engine.captions) { caption in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(caption.text).font(.system(size: 12)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(caption.angle).font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer()
                    Button("Copy") { engine.copyToPasteboard(caption.text) }
                        .buttonStyle(.bordered).tint(primary)
                }
            }
        }
    }

    private var rapSection: some View {
        section("RAP SCAFFOLD") {
            if let rap = engine.rap {
                Text(rap.markdown).font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Copy scaffold") { engine.copyToPasteboard(rap.markdown) }
                    .buttonStyle(.bordered).tint(primary)
            }
        }
    }

    private var thumbnailsSection: some View {
        section("THUMBNAIL / COVER TEXT") {
            ForEach(engine.thumbnails) { idea in
                VStack(alignment: .leading, spacing: 2) {
                    Text(idea.text).font(.system(size: 16, weight: .heavy))
                        .foregroundStyle(primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(idea.expression) · \(idea.layout) · \(idea.colourNote)")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var flirtSection: some View {
        section("FLIRT LINES — tasteful, consent ke saath") {
            ForEach(engine.flirtLines, id: \.self) { line in
                Text(line).font(.system(size: 12)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Benchmark comparison

    private var benchmarkSection: some View {
        section("JAY vs WORLD-CLASS BENCHMARK") {
            Picker("Reference profile", selection: $engine.selectedReferenceName) {
                ForEach(CreativeReferenceLibrary.profiles) { profile in
                    Text("\(profile.name) — \(profile.category), \(profile.country)").tag(profile.name)
                }
            }
            let ref = engine.selectedReference
            Text("Hook: \(ref.hookStyle) · Pacing: \(ref.pacing) · Packaging: \(ref.packaging)")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            ForEach(ref.borrowMechanics, id: \.self) { mechanic in
                Text("Borrow mechanic: \(mechanic)").font(.system(size: 11)).foregroundStyle(primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Caution: \(ref.caution)").font(.system(size: 11)).foregroundStyle(.orange.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            Divider().background(primary.opacity(0.25))
            ForEach(CreativeDimension.allCases) { dimension in
                let jay = engine.jayScores[dimension] ?? 0
                let bar = ref.benchmark[dimension] ?? 0
                HStack(spacing: 8) {
                    Text(dimension.label).font(.system(size: 11, weight: .semibold))
                        .frame(width: 95, alignment: .leading)
                    Stepper("Jay \(jay)", value: Binding(
                        get: { engine.jayScores[dimension] ?? 0 },
                        set: { engine.jayScores[dimension] = min(10, max(0, $0)) }),
                        in: 0...10)
                    .frame(width: 110)
                    Text("\(ref.name) \(bar)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 130, alignment: .leading)
                    Text(jay >= bar ? "bar par ya upar" : "gap \(bar - jay) — yahin kaam karo")
                        .font(.system(size: 11))
                        .foregroundStyle(jay >= bar ? .green.opacity(0.9) : .orange.opacity(0.9))
                    Spacer()
                }
            }
            Text("Jay ke scores self-assessment hain (edit karke sach rakho) — benchmark bars reference mechanics ki taakat dikhate hain, kisi ki copy karne ka license nahi.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Quality gate + feedback

    private var qualitySection: some View {
        section("QUALITY GATE") {
            if let gate = engine.qualityGate {
                Text(gate.verdict).font(.system(size: 12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(gate.gaps, id: \.self) { gap in
                    Text("• \(gap)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    if gate.shouldOfferClaude {
                        Button("Muse route lo (prompt ready)") { engine.escalateToClaude() }
                            .buttonStyle(.borderedProminent).tint(primary)
                    }
                    Button("Copy Muse prompt") { engine.copyToPasteboard(gate.claudePrompt) }
                        .buttonStyle(.bordered).tint(primary)
                }
                Text("Muse ko kuch auto-send nahi hota — prompt type/copy hoga, Enter Jay dabayega.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            } else {
                Text("Pehle kuch generate karo, sir — phir gate score aur Muse-route call yahan aayega.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            }
        }
    }

    private var feedbackSection: some View {
        section("FEEDBACK → LEARNINGCORE") {
            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        rating = star
                    } label: {
                        Image(systemName: star <= rating ? "star.fill" : "star")
                            .foregroundStyle(primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rate \(star) of 5")
                }
                Text("\(rating)/5").font(.system(size: 12, design: .monospaced))
                Spacer()
            }
            TextField("Note (kya pasand aaya / nahi aaya)", text: $feedbackNote)
                .textFieldStyle(.roundedBorder)
            Button("Feedback note karo") {
                engine.recordFeedback(rating: rating, note: feedbackNote)
                feedbackNote = ""
            }
            .buttonStyle(.borderedProminent).tint(primary)
        }
    }

    private var honestLimitsSection: some View {
        section("HONEST LIMITS") {
            Text("Sir, sach ye hai: 'duniya ka absolute best' koi ek tool guarantee nahi kar sakta. Ye best free local stack hai — template engine + (wired ho to) local Brain + world-class benchmark mechanics + simulator test — aur jab output standard se neeche lage, quality gate Muse route offer karta hai. Confidence scores heuristic hain, views ke vaade nahi. Reference profiles se sirf mechanics borrow hote hain, lines ya characters kabhi copy nahi.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Building blocks

    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(primary)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(primary.opacity(0.35), lineWidth: 1))
        .cornerRadius(10)
    }
}
