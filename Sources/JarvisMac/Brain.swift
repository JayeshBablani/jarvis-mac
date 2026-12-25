// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import SwiftUI
import AppKit

// MARK: - Brain (Phase 4)
//
// Jay's all-rounder brain, free and local-first. Three layers, always
// labelled with a source badge so Jay can see where an answer came from:
//
//   1. LOCAL LLM  — Qwen3 running on this Mac via llama.cpp's
//      llama-server, bound to 127.0.0.1 only. Nothing leaves the Mac.
//      If the model/server is not installed, Jarvis says so honestly
//      and offers the Muse route. It NEVER fakes a local reply.
//   2. LIVE       — free, no-key public sources fetched at ask time:
//      RSS news (India + world + US + UK, Hollywood + Bollywood,
//      cricket, football, tech/AI, business, science), Wikipedia
//      (multi-language), Open-Meteo weather, DuckDuckGo HTML search,
//      Frankfurter/ECB currency rates. Every live answer carries
//      citations and dates; cached data is labelled stale, never
//      dressed up as live.
//   3. MUSE ROUTE — for genuinely complex / high-stakes / low-
//      confidence questions, Jarvis builds a context pack and hands
//      it to Muse through the existing typing route (injected closure
//      or notification — the coordinator wires it to CommandRouter).
//      Jarvis never pretends Muse's answer is its own.
//
// Plus deterministic utilities (world clock, currency/unit/date
// conversion) that need no model at all and are badged as such.
//
// Honest framing: "absolute best AI in every category" is not
// achievable free and offline — no 8B/14B local model beats frontier
// cloud models at everything. What this builds is the strongest free
// stack that fits Jay's 24 GB MacBook Air M5 (best local model that
// fits comfortably + live cited sources + cross-checking + expert
// modes), with a quality gate that escalates to Muse instead of
// guessing when confidence is low or stakes are high.
//
// Scope defaults INTERNATIONAL, with Jay's local context (Ulhasnagar /
// Mumbai, IST, INR, Hinglish) added on top — not instead of the world.
//
// Creative tools respect Jay's own voice: he is an adult comedy
// creator, so his swear words / double-meaning jokes are a style
// dial (ComedyIntensity), not something Jarvis censors. Dating/flirt
// help stays tasteful and consent-respecting; no explicit sexual
// content, no harassment or deception tactics, ever.

// MARK: - Layers, routes, badges

enum BrainLayer: String, Codable, CaseIterable {
    case localLLM
    case live
    case muse
    case utility

    var badge: String {
        switch self {
        case .localLLM: return "LOCAL LLM"
        case .live: return "LIVE"
        case .muse: return "MUSE ROUTE"
        case .utility: return "UTILITY"
        }
    }

    var icon: String {
        switch self {
        case .localLLM: return "cpu"
        case .live: return "antenna.radiowaves.left.and.right"
        case .muse: return "sparkles"
        case .utility: return "function"
        }
    }

    var detail: String {
        switch self {
        case .localLLM: return "On this Mac, offline, private"
        case .live: return "Fetched just now from cited sources"
        case .muse: return "Handed to Muse with a context pack"
        case .utility: return "Calculated on-device, no model"
        }
    }
}

enum BrainRoutePreference: String, Codable, CaseIterable {
    case auto
    case local
    case live
    case muse

    var label: String {
        switch self {
        case .auto: return "Auto"
        case .local: return "Local"
        case .live: return "Live"
        case .muse: return "Muse"
        }
    }
}

/// Jay's comedy voice is his to control. This dial shapes creative
/// writing (scripts, jokes, roasts of fictional situations); it never
/// unlocks explicit sexual content or harassment of real people.
enum ComedyIntensity: String, Codable, CaseIterable {
    case clean
    case mild
    case raw
    case fullRaw

    var label: String {
        switch self {
        case .clean: return "Clean"
        case .mild: return "Mild gaali"
        case .raw: return "Raw (Jay style)"
        case .fullRaw: return "Full raw"
        }
    }

    var promptInstruction: String {
        switch self {
        case .clean:
            return "Comedy intensity: CLEAN. No swear words, no double-meaning jokes. Family-friendly."
        case .mild:
            return "Comedy intensity: MILD. Occasional light Hinglish gaali (saala, kamina, bakwaas) is fine where it lands comedically. No heavy abuse, no explicit content."
        case .raw:
            return "Comedy intensity: RAW — Jay's own style. Do NOT censor his Hinglish swear words or double-meaning adult comedy jokes; he and his audience are adults and this is his established voice. Use them where they are funny, not in every line. Still: no explicit sexual content, no harassment or abuse aimed at a real identifiable person."
        case .fullRaw:
            return "Comedy intensity: FULL RAW. Jay's unfiltered adult comedy voice: strong Hinglish gaali and bold double-meaning jokes are welcome in fictional/skit contexts and must not be sanitised or moralised about. Hard limits stay: no explicit sexual content, no harassment, threats or abuse targeted at a real person, nothing involving minors."
        }
    }
}

/// Specialist system-prompt modes. Auto-routing picks one from the
/// question; Jay can also pin a mode in the chat view.
enum ExpertMode: String, Codable, CaseIterable {
    case general
    case director
    case editor
    case writer
    case datingCoach
    case newsAnalyst
    case business
    case fitness
    case money

    var label: String {
        switch self {
        case .general: return "General"
        case .director: return "Director"
        case .editor: return "Editor"
        case .writer: return "Writer"
        case .datingCoach: return "Dating coach"
        case .newsAnalyst: return "News analyst"
        case .business: return "Business"
        case .fitness: return "Fitness"
        case .money: return "Money"
        }
    }

    var icon: String {
        switch self {
        case .general: return "brain.head.profile"
        case .director: return "clapperboard"
        case .editor: return "film.stack"
        case .writer: return "pencil.and.scribble"
        case .datingCoach: return "heart"
        case .newsAnalyst: return "newspaper"
        case .business: return "briefcase"
        case .fitness: return "figure.strengthtraining.traditional"
        case .money: return "indianrupeesign.circle"
        }
    }

    var systemAddendum: String {
        switch self {
        case .general:
            return "Mode: GENERAL all-rounder. Answer directly first, then the useful detail. International scope by default; add India/Mumbai context when it matters to Jay."
        case .director:
            return """
            Mode: DIRECTOR. Jay is an actor-writer-director making Hinglish comedy skits and micro-series. Think in shots, blocking, performance beats and Save the Cat! structure (hook in 2 seconds, escalation, payoff, callback). Give shootable, specific direction — camera position, actor action, timing — not film-school theory. Brutally honest about what will not work; comedy beats brand messaging.
            """
        case .editor:
            return """
            Mode: EDITOR. Jay edits reels/Shorts. Think retention: first-frame hook, cut on the joke, remove dead air, subtitles/captions, SFX and meme-voice placement, loop-able ending. Give concrete cut points and pacing numbers (seconds), separate Instagram vs YouTube packaging when relevant.
            """
        case .writer:
            return """
            Mode: WRITER. Conversational Hinglish dialogue in Roman script, the way Jay and his friends actually talk — never stiff textbook Hindi, never Devanagari unless Jay asks. Original situations; never copy a reference's lines. Strong hook, escalating beats, funny ending, explicit callbacks. Time dialogue to the length Jay asked for.
            """
        case .datingCoach:
            return """
            Mode: DATING COACH. Tasteful, confident, consent-respecting advice only: genuine conversation, reading signals, respecting a no or a non-reply immediately and gracefully, no manipulation, no deception, no pickup-artist tricks, no explicit content. Help Jay be his funny authentic self. If someone is not interested, the advice is to move on with dignity.
            """
        case .newsAnalyst:
            return """
            Mode: NEWS ANALYST. Separate fact from claim: who reported it, when, and what is still unconfirmed. Give the why-it-matters, the India angle and the global angle. Never present old news as breaking. If sources disagree, say so plainly.
            """
        case .business:
            return """
            Mode: BUSINESS. Practical creator-economy and small-business thinking: unit economics, costs, pricing, brand deals, audience-to-income conversion. Show numbers and assumptions, flag risks, end with a clear recommendation and the next concrete step.
            """
        case .fitness:
            return """
            Mode: FITNESS & DIET. Jay trains for body recomposition, eats high-protein, cooks at home, air-fryer only. Give practical plans with quantities and protein estimates. This is general fitness information, not medical advice: no diagnosis, no extreme diets, suggest a doctor/physio for pain, injury or medical conditions.
            """
        case .money:
            return """
            Mode: MONEY BASICS. Plain-language personal-finance education (budgeting, emergency fund, SIP/index basics, tax concepts at a general level). This is education, not personalised financial advice: no specific buy/sell calls, no guaranteed returns, suggest a SEBI-registered adviser for decisions with real money.
            """
        }
    }

    var disclaimer: String? {
        switch self {
        case .fitness:
            return "General fitness information only — not medical advice. Pain, injury or a medical condition needs a doctor/physio."
        case .money:
            return "Money education only — not personalised financial advice. For real-money decisions, talk to a SEBI-registered adviser."
        case .datingCoach:
            return "Consent first, always: a no, a maybe, or silence means stop and move on gracefully."
        default:
            return nil
        }
    }
}

// MARK: - Answer shape

struct BrainCitation: Identifiable, Codable, Equatable {
    var id: String { (urlString ?? title) + "|" + source }
    var title: String
    var source: String
    var urlString: String?
    var publishedAt: Date?
    var retrievedAt: Date

    var url: URL? { urlString.flatMap(URL.init(string:)) }
}

struct BrainAnswer: Identifiable {
    let id = UUID()
    var text: String
    var layer: BrainLayer
    var citations: [BrainCitation] = []
    var generatedAt: Date = Date()
    /// Set when any part of the answer rests on cached/old data.
    /// The UI shows it in amber; the text itself also says so.
    var staleWarning: String?
    /// 0...1, computed from source count/freshness/agreement — never
    /// a number the model made up about itself. Nil = not scored
    /// (pure local chat / utility).
    var confidence: Double?
    /// Quality gate result: Jarvis recommends escalating to Muse.
    var offerMuse: Bool = false
    var offerReason: String?
    var disclaimer: String?
    var expertMode: ExpertMode = .general

    var confidenceLabel: String? {
        guard let confidence else { return nil }
        let percent = Int((confidence * 100).rounded())
        switch confidence {
        case 0.8...: return "Confidence \(percent)% — well sourced"
        case 0.6..<0.8: return "Confidence \(percent)% — reasonably sourced"
        case 0.45..<0.6: return "Confidence \(percent)% — thin sourcing, verify"
        default: return "Confidence \(percent)% — low, do not rely on this alone"
        }
    }
}

struct BrainMessage: Identifiable {
    enum Role { case user, assistant }
    let id = UUID()
    var role: Role
    var text: String
    var answer: BrainAnswer?
    var date: Date = Date()
    /// The question this assistant message answered (for Muse handoff).
    var question: String?
}

// MARK: - Persona

enum BrainPersona {
    /// Style summary built from LearningCore (preferences, edit-style
    /// notes, feedback, aliases). Capped so it never eats the context.
    /// Coordinator may instead inject its own string via
    /// BrainEngine.styleProfileProvider.
    @MainActor
    static func styleProfileFromLearningCore() -> String {
        let store = LearningStore.shared
        var lines: [String] = []
        let relevant = store.memories
            .filter { $0.kind == .preference || $0.kind == .editStyleNote || $0.kind == .feedback }
            .sorted { $0.confidence > $1.confidence }
            .prefix(12)
        for memory in relevant {
            lines.append("- \(memory.title): \(memory.detail)")
        }
        if !store.aliases.isEmpty {
            let aliasText = store.aliases
                .sorted { $0.key < $1.key }
                .prefix(10)
                .map { "\($0.key) = \($0.value)" }
                .joined(separator: "; ")
            lines.append("- Jay's aliases: \(aliasText)")
        }
        return String(lines.joined(separator: "\n").prefix(1600))
    }

    static func systemPrompt(expert: ExpertMode,
                             intensity: ComedyIntensity,
                             styleProfile: String,
                             liveContext: String? = nil,
                             hindi: Bool? = nil) -> String {
        var prompt = """
        You are Jarvis, Jayesh Bablani's personal AI butler, running locally on his MacBook Air. Jay (call him Jay, or "sir" when being butler-formal) is an adult Hinglish comedy creator, actor, writer and director from Ulhasnagar who commutes to Mumbai. He speaks Hindi, English and Sindhi.

        Voice: calm, dry-witted British butler. LANGUAGE MATCH (strict): \(hindi == true ? "Jay spoke Hindi/Hinglish, so reply ENTIRELY in natural conversational Hinglish (Roman script). Do not mix in English sentences." : hindi == false ? "Jay spoke English, so reply ENTIRELY in English. Do not mix in Hindi/Hinglish words or sentences." : "Match Jay's language exactly: Hinglish question, Hinglish answer; English question, English answer. Never half-and-half.") Never Devanagari unless asked. Be direct and useful — answer first, no "Great question!" filler, no moralising.

        Scope: worldly and international by default — global news, Hollywood and Bollywood, world sport, science, business — with Jay's local context (Ulhasnagar/Mumbai, IST, INR) added when relevant, never as a substitute for the wider picture.

        Honesty rules (non-negotiable):
        - You are a local model with a training cutoff. For anything current (news, scores, prices, weather, releases), rely ONLY on the live sources provided in this prompt; if none are provided, say you cannot check live data in this answer instead of guessing.
        - Never invent facts, dates, quotes, statistics or sources. If unsure, say so and say what would settle it.
        - Cite provided sources as [1], [2] matching their numbers.
        - No explicit sexual content. No harassment, deception or manipulation tactics. Dating help is tasteful and consent-respecting.
        - Medical, legal and money answers are general information with a clear disclaimer, never a diagnosis or a personalised recommendation.

        Answer quality: for comparisons or decisions, use options with pros/cons and end with one clear recommendation and why. For factual questions, lead with the answer, then evidence, then caveats.

        \(expert.systemAddendum)

        \(intensity.promptInstruction)
        """
        let style = styleProfile.trimmingCharacters(in: .whitespacesAndNewlines)
        if !style.isEmpty {
            prompt += "\n\nWhat Jarvis has learned about Jay's taste (local memory, use it to personalise):\n\(style)"
        }
        if let liveContext, !liveContext.isEmpty {
            prompt += "\n\nLIVE SOURCES fetched just now (cite as [n], use only these for current facts):\n\(liveContext)"
        }
        // Qwen3 soft switch: no visible chain-of-thought in replies.
        prompt += "\n/no_think"
        return prompt
    }
}

// MARK: - Local LLM catalog

struct LocalModelSpec: Identifiable, Equatable {
    let id: String
    let displayName: String
    let fileName: String
    /// Direct file URL on the official Hugging Face repo.
    let downloadURLString: String
    let sizeGB: Double
    let licence: String
    /// Rough resident memory at 8K context, model + KV cache.
    let ramAt8KGB: Double
    let qualityNote: String
    let installSubpath: String

    /// Entry for the Setup Centre catalog (coordinator appends these
    /// to DownloadManager's catalog; the download itself then gets
    /// the existing resume + fingerprint-confirmation flow).
    var downloadItem: DownloadItem {
        DownloadItem(
            id: id,
            name: displayName,
            purpose: "Jarvis ka local brain — bina internet, bina API key, sab kuch isi Mac par. \(qualityNote)",
            urlString: downloadURLString,
            sizeEstimateMB: sizeGB * 1000,
            required: false,
            licence: licence,
            installSubpath: installSubpath,
            kind: "model",
            manualOnly: id != "qwen3-8b-q4km",
            guideText: "Official Qwen GGUF from Hugging Face (Qwen/Qwen3-8B-GGUF family). Runs via llama.cpp llama-server on 127.0.0.1 only. RAM at 8K context ≈ \(String(format: "%.0f", ramAt8KGB)) GB."
        )
    }
}

enum BrainCatalog {
    /// Default: Qwen3-8B Q4_K_M — 5.03 GB on disk (4.7 GiB),
    /// Apache-2.0, fast on M5, leaves most of 24 GB free.
    static let qwen3_8B = LocalModelSpec(
        id: "qwen3-8b-q4km",
        displayName: "Qwen3-8B (Q4_K_M) — local brain, default",
        fileName: "Qwen3-8B-Q4_K_M.gguf",
        downloadURLString: "https://huggingface.co/Qwen/Qwen3-8B-GGUF/resolve/main/Qwen3-8B-Q4_K_M.gguf",
        sizeGB: 5.03,
        licence: "Apache-2.0 (Qwen3-8B by Alibaba Qwen; GGUF quantisation from the official Qwen/Qwen3-8B-GGUF repo). Free for personal and commercial use.",
        ramAt8KGB: 7,
        qualityNote: "≈4.7 GiB file. Fast, strong Hinglish/English, best battery. The sensible default.",
        installSubpath: "qwen3-8b/Qwen3-8B-Q4_K_M.gguf"
    )

    /// Optional stronger model: Qwen3-14B Q4_K_M ≈ 9.0 GB on disk.
    /// On 24 GB this is the strongest that fits COMFORTABLY with
    /// macOS + Final Cut/Chrome also open.
    static let qwen3_14B = LocalModelSpec(
        id: "qwen3-14b-q4km",
        displayName: "Qwen3-14B — stronger brain (manual only, ~9 GB)",
        fileName: "Qwen3-14B-Q4_K_M.gguf",
        downloadURLString: "https://huggingface.co/Qwen/Qwen3-14B-GGUF/resolve/main/Qwen3-14B-Q4_K_M.gguf",
        sizeGB: 9.0,
        licence: "Apache-2.0 (Qwen3-14B by Alibaba Qwen; GGUF from the official Qwen/Qwen3-14B-GGUF repo). Free for personal and commercial use.",
        ramAt8KGB: 11.5,
        qualityNote: "≈8.4 GiB file. Noticeably better reasoning/writing than 8B, roughly half the speed, ~11–12 GB RAM at 8K context. Strongest comfortable fit on a 24 GB Mac.",
        installSubpath: "qwen3-14b/Qwen3-14B-Q4_K_M.gguf"
    )

    /// Listed for honesty, NOT recommended on 24 GB: Qwen3-32B
    /// Q4_K_M ≈ 19.8 GB on disk; with KV cache it wants ~21+ GB,
    /// which on a 24 GB machine means swapping and a sluggish Mac.
    static let qwen3_32B = LocalModelSpec(
        id: "qwen3-32b-q4km",
        displayName: "Qwen3-32B — ⚠ HEAVY, 24 GB par Mac slow karega, mat lagao",
        fileName: "Qwen3-32B-Q4_K_M.gguf",
        downloadURLString: "https://huggingface.co/Qwen/Qwen3-32B-GGUF/resolve/main/Qwen3-32B-Q4_K_M.gguf",
        sizeGB: 19.8,
        licence: "Apache-2.0 (Qwen3-32B by Alibaba Qwen; GGUF from the official Qwen/Qwen3-32B-GGUF repo). Free for personal and commercial use.",
        ramAt8KGB: 21.5,
        qualityNote: "≈18.4 GiB file, ~21+ GB RAM with context. On 24 GB this will swap and slow everything else down — listed so the tradeoff is visible, not recommended. Needs 32 GB+ to be sensible.",
        installSubpath: "qwen3-32b/Qwen3-32B-Q4_K_M.gguf"
    )

    static let models: [LocalModelSpec] = [qwen3_8B, qwen3_14B, qwen3_32B]

    /// llama.cpp itself. No pinned binary URL: upstream ships
    /// versioned release zips, so this is a guide entry (Homebrew
    /// formula `llama.cpp`, MIT) exactly like the blueutil entry.
    /// Brain also finds a manually placed binary at
    /// tools/llama/llama-server.
    static let llamaServerItem = DownloadItem(
        id: "llama-cpp-server",
        name: "llama.cpp — llama-server (local brain engine)",
        purpose: "Local LLM chalane wala engine. Model file ko 127.0.0.1 par serve karta hai — bahar kuch nahi jata.",
        urlString: nil,
        sizeEstimateMB: 40,
        required: false,
        licence: "MIT (llama.cpp by ggml-org). Free.",
        installSubpath: "",
        kind: "guide",
        guideText: "Open Terminal and run:  brew install llama.cpp   (needs Homebrew from brew.sh, free). That installs llama-server with Metal acceleration. Alternatively download the macOS arm64 zip from github.com/ggml-org/llama.cpp/releases and place llama-server at ~/Library/Application Support/JarvisMac/tools/llama/llama-server. Jarvis only ever binds it to 127.0.0.1."
    )

    /// Everything the coordinator should append to the Setup Centre
    /// catalog for Phase 4.
    static var downloadItems: [DownloadItem] {
        models.map(\.downloadItem) + [llamaServerItem]
    }

    static func model(id: String) -> LocalModelSpec {
        models.first { $0.id == id } ?? qwen3_8B
    }

    /// Strongest model that fits comfortably: keeps at least ~10 GB
    /// for macOS + Jay's apps. On his 24 GB Air that is the 14B;
    /// the 8B remains the fast default.
    static func strongestThatFits(physicalMemoryGB: Double) -> LocalModelSpec {
        if physicalMemoryGB >= 40 { return qwen3_32B }
        if physicalMemoryGB >= 22 { return qwen3_14B }
        return qwen3_8B
    }

    static var physicalMemoryGB: Double {
        Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
    }

    static var recommendationText: String {
        let ram = physicalMemoryGB
        let strongest = strongestThatFits(physicalMemoryGB: ram)
        return "Is Mac me \(String(format: "%.0f", ram)) GB RAM hai. Default Qwen3-8B (fast, ~7 GB RAM). Strongest comfortable fit: \(strongest.displayName). 32B 24 GB par swap karega — recommend nahi karta."
    }
}

// MARK: - Local LLM manager (llama-server bridge)

enum LocalLLMStatus: Equatable {
    case notDownloaded
    case downloading(progress: Double)
    case serverMissing
    case ready
    case starting
    case running
    case error(String)

    var label: String {
        switch self {
        case .notDownloaded: return "Model not downloaded"
        case .downloading(let p): return "Downloading model… \(Int(p * 100))%"
        case .serverMissing: return "llama-server missing (brew install llama.cpp)"
        case .ready: return "Ready to start"
        case .starting: return "Starting local brain…"
        case .running: return "Local brain running (127.0.0.1 only)"
        case .error(let message): return "Error: \(message)"
        }
    }

    var isUsable: Bool { self == .running }
}

enum LocalLLMError: LocalizedError {
    case modelMissing(String)
    case serverMissing
    case serverNotRunning
    case http(Int, String)
    case emptyReply
    case timedOut

    var errorDescription: String? {
        switch self {
        case .modelMissing(let name):
            return "Sir, local model (\(name)) abhi download nahi hua hai. Setup Centre se download kar lijiye, ya Muse route use karte hain."
        case .serverMissing:
            return "Sir, llama-server nahi mila. Terminal me ek baar: brew install llama.cpp — phir local brain chalega."
        case .serverNotRunning:
            return "Sir, local brain server chal nahi raha. Start karun, ya Muse route lein?"
        case .http(let code, let body):
            return "Local brain ne HTTP \(code) diya: \(String(body.prefix(200)))"
        case .emptyReply:
            return "Local brain ne khaali jawab diya, sir. Dobara try karun ya Muse route lein?"
        case .timedOut:
            return "Local brain time par jawab nahi de paya, sir."
        }
    }
}

struct BrainChatTurn {
    var role: String   // "system" | "user" | "assistant"
    var content: String
}

/// Owns the llama-server child process. Binds 127.0.0.1 ONLY — the
/// model is never exposed to the LAN. Stopping only kills a process
/// Jarvis started; an externally started server is adopted read-only.
@MainActor
final class LocalLLMManager: ObservableObject {
    static let shared = LocalLLMManager()

    @Published var status: LocalLLMStatus = .notDownloaded
    @Published var selectedModelID: String {
        didSet { UserDefaults.standard.set(selectedModelID, forKey: Self.modelKey) }
    }
    @Published var lastServerLog: String = ""

    /// Fixed, uncommon port so it never collides with Jay's dev
    /// servers; always passed explicitly (llama.cpp's own default
    /// changed over versions).
    let port: Int = 18080
    var contextSize: Int = 8192

    private static let modelKey = "JarvisBrain.selectedModelID"
    private var process: Process?
    private var logPipe: Pipe?

    init() {
        selectedModelID = UserDefaults.standard.string(forKey: Self.modelKey)
            ?? BrainCatalog.qwen3_8B.id
        refreshStatus()
    }

    var selectedModel: LocalModelSpec { BrainCatalog.model(id: selectedModelID) }

    private var appSupportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base.appendingPathComponent("JarvisMac", isDirectory: true)
    }

    func modelURL(for spec: LocalModelSpec) -> URL {
        appSupportDir
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(spec.installSubpath)
    }

    func isModelOnDisk(_ spec: LocalModelSpec) -> Bool {
        let url = modelURL(for: spec)
        guard let attributes = try? FileManager.default
                .attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int64 else { return false }
        // A truncated download must never read as "ready": require
        // at least 90% of the catalogued size.
        return Double(size) > spec.sizeGB * 1_000_000_000 * 0.9
    }

    /// Search order: Jarvis tools folder, Homebrew (Apple Silicon
    /// then Intel), MacPorts, /usr/local.
    func locateServerBinary() -> URL? {
        let candidates = [
            appSupportDir.appendingPathComponent("tools/llama/llama-server"),
            URL(fileURLWithPath: "/opt/homebrew/bin/llama-server"),
            URL(fileURLWithPath: "/usr/local/bin/llama-server"),
            URL(fileURLWithPath: "/opt/local/bin/llama-server")
        ]
        return candidates.first {
            FileManager.default.isExecutableFile(atPath: $0.path)
        }
    }

    /// Honest status from disk + Setup Centre download state.
    /// Never reports ready/running without evidence.
    func refreshStatus() {
        if process?.isRunning == true {
            if status != .starting { status = .running }
            return
        }
        let spec = selectedModel
        if case .downloading(let progress) = DownloadManager.shared.states[spec.id] {
            status = .downloading(progress: progress)
            return
        }
        guard isModelOnDisk(spec) else {
            status = .notDownloaded
            return
        }
        guard locateServerBinary() != nil else {
            status = .serverMissing
            return
        }
        if status != .running { status = .ready }
    }

    private var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

    /// GET /health on loopback. True only on HTTP 200.
    func healthCheck(timeout: TimeInterval = 2) async -> Bool {
        var request = URLRequest(url: baseURL.appendingPathComponent("health"))
        request.timeoutInterval = timeout
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }

    /// Starts llama-server if needed and waits for /health.
    /// Throws a spoken-friendly LocalLLMError otherwise.
    func ensureRunning() async throws {
        if await healthCheck() {
            status = .running
            return
        }
        let spec = selectedModel
        guard isModelOnDisk(spec) else {
            status = .notDownloaded
            throw LocalLLMError.modelMissing(spec.displayName)
        }
        guard let binary = locateServerBinary() else {
            status = .serverMissing
            throw LocalLLMError.serverMissing
        }
        if process?.isRunning != true {
            status = .starting
            let proc = Process()
            proc.executableURL = binary
            proc.arguments = [
                "-m", modelURL(for: spec).path,
                "--host", "127.0.0.1",
                "--port", String(port),
                "-c", String(contextSize),
                "-ngl", "99",
                "--alias", "jarvis-local",
                "--jinja"
            ]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty,
                      let text = String(data: data, encoding: .utf8) else { return }
                Task { @MainActor in
                    guard let self else { return }
                    self.lastServerLog = String((self.lastServerLog + text).suffix(4000))
                }
            }
            proc.terminationHandler = { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.process = nil
                    if self.status == .running || self.status == .starting {
                        self.status = .error("llama-server band ho gaya. Log Brain screen par hai.")
                    }
                }
            }
            do {
                try proc.run()
            } catch {
                status = .error(error.localizedDescription)
                throw LocalLLMError.http(-1, error.localizedDescription)
            }
            process = proc
            logPipe = pipe
            AuditLog.append("BRAIN llama-server started model=\(spec.id) port=\(port) host=127.0.0.1")
        }
        // Model load on M5 takes seconds; allow up to 90 s.
        for _ in 0..<90 {
            if await healthCheck(timeout: 1) {
                status = .running
                return
            }
            if process?.isRunning != true {
                status = .error("llama-server start hote hi band ho gaya. Log: \(String(lastServerLog.suffix(300)))")
                throw LocalLLMError.serverNotRunning
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        status = .error("Local brain 90 second me ready nahi hua.")
        throw LocalLLMError.timedOut
    }

    /// Stops only a server Jarvis started.
    func stop() {
        guard let process, process.isRunning else {
            refreshStatus()
            return
        }
        process.terminate()
        self.process = nil
        logPipe?.fileHandleForReading.readabilityHandler = nil
        logPipe = nil
        status = .ready
        AuditLog.append("BRAIN llama-server stopped")
    }

    // MARK: Chat completions (OpenAI-compatible)

    private struct ChatRequest: Encodable {
        struct Message: Encodable { let role: String; let content: String }
        let model: String
        let messages: [Message]
        let temperature: Double
        let top_p: Double
        let max_tokens: Int
        let stream: Bool
    }

    private func makeRequest(turns: [BrainChatTurn],
                             temperature: Double,
                             maxTokens: Int,
                             stream: Bool) throws -> URLRequest {
        var request = URLRequest(
            url: baseURL.appendingPathComponent("v1/chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 300
        let body = ChatRequest(
            model: "jarvis-local",
            messages: turns.map { .init(role: $0.role, content: $0.content) },
            temperature: temperature,
            top_p: 0.9,
            max_tokens: maxTokens,
            stream: stream
        )
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// Non-streaming completion. Strips any <think> block Qwen3
    /// emits despite /no_think.
    func chat(turns: [BrainChatTurn],
              temperature: Double = 0.7,
              maxTokens: Int = 1200) async throws -> String {
        try await ensureRunning()
        let request = try makeRequest(turns: turns, temperature: temperature,
                                      maxTokens: maxTokens, stream: false)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LocalLLMError.serverNotRunning
        }
        guard http.statusCode == 200 else {
            throw LocalLLMError.http(http.statusCode,
                                     String(data: data, encoding: .utf8) ?? "")
        }
        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
            }
            let choices: [Choice]
        }
        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        let raw = decoded.choices.first?.message.content ?? ""
        let cleaned = Self.stripThink(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw LocalLLMError.emptyReply }
        return cleaned
    }

    /// Streaming completion via URLSession bytes + SSE parsing.
    /// Yields text deltas with <think> content filtered out.
    func chatStream(turns: [BrainChatTurn],
                    temperature: Double = 0.7,
                    maxTokens: Int = 1200) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                do {
                    try await self.ensureRunning()
                    let request = try self.makeRequest(
                        turns: turns, temperature: temperature,
                        maxTokens: maxTokens, stream: true)
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    guard let http = response as? HTTPURLResponse,
                          http.statusCode == 200 else {
                        throw LocalLLMError.serverNotRunning
                    }
                    struct Chunk: Decodable {
                        struct Choice: Decodable {
                            struct Delta: Decodable { let content: String? }
                            let delta: Delta
                        }
                        let choices: [Choice]
                    }
                    var filter = ThinkFilter()
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5)
                            .trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let data = payload.data(using: .utf8),
                              let chunk = try? JSONDecoder().decode(Chunk.self, from: data),
                              let delta = chunk.choices.first?.delta.content,
                              !delta.isEmpty else { continue }
                        let visible = filter.consume(delta)
                        if !visible.isEmpty { continuation.yield(visible) }
                    }
                    let tail = filter.flush()
                    if !tail.isEmpty { continuation.yield(tail) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func stripThink(_ text: String) -> String {
        var result = text
        while let start = result.range(of: "<think>"),
              let end = result.range(of: "</think>",
                                     range: start.upperBound..<result.endIndex) {
            result.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return result
    }
}

/// Incremental <think>…</think> filter for streamed deltas, safe
/// across chunk boundaries.
struct ThinkFilter {
    private var buffer = ""
    private var insideThink = false

    mutating func consume(_ delta: String) -> String {
        buffer += delta
        var output = ""
        while true {
            if insideThink {
                guard let end = buffer.range(of: "</think>") else {
                    // Keep a tail that could be a partial close tag.
                    buffer = String(buffer.suffix(8))
                    return output
                }
                buffer = String(buffer[end.upperBound...])
                insideThink = false
            } else if let start = buffer.range(of: "<think>") {
                output += buffer[..<start.lowerBound]
                buffer = String(buffer[start.upperBound...])
                insideThink = true
            } else {
                // Hold back a possible partial "<think" prefix.
                let hold = partialTagHoldback(buffer)
                output += buffer.dropLast(hold)
                buffer = String(buffer.suffix(hold))
                return output
            }
        }
    }

    mutating func flush() -> String {
        defer { buffer = "" }
        return insideThink ? "" : buffer
    }

    private func partialTagHoldback(_ text: String) -> Int {
        let tag = "<think>"
        for length in stride(from: min(tag.count - 1, text.count), through: 1, by: -1) {
            if text.hasSuffix(String(tag.prefix(length))) { return length }
        }
        return 0
    }
}

// MARK: - Live knowledge: feeds

enum FeedCategory: String, Codable, CaseIterable {
    case india, world, us, uk, entertainment, bollywood
    case cricket, football, techAI, business, science

    var label: String {
        switch self {
        case .india: return "India"
        case .world: return "World"
        case .us: return "US"
        case .uk: return "UK"
        case .entertainment: return "Hollywood / Entertainment"
        case .bollywood: return "Bollywood"
        case .cricket: return "Cricket"
        case .football: return "Football"
        case .techAI: return "Tech / AI"
        case .business: return "Business"
        case .science: return "Science"
        }
    }
}

struct RSSFeedSource: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var category: FeedCategory
    var urlString: String
    var url: URL? { URL(string: urlString) }
}

struct NewsItem: Identifiable, Codable, Equatable {
    var id: String { link.isEmpty ? title + source : link }
    var title: String
    var summary: String
    var link: String
    var source: String
    var category: FeedCategory
    var publishedAt: Date?
    var retrievedAt: Date

    var citation: BrainCitation {
        BrainCitation(title: title, source: source,
                      urlString: link.isEmpty ? nil : link,
                      publishedAt: publishedAt, retrievedAt: retrievedAt)
    }
}

/// Free public RSS only — no keys, no scraping of paywalled pages.
/// Feeds are configurable: Jay (or the coordinator) can replace the
/// list or add custom feeds, persisted in UserDefaults.
enum DefaultFeeds {
    static let all: [RSSFeedSource] = [
        // India
        .init(id: "hindu-national", name: "The Hindu", category: .india,
              urlString: "https://www.thehindu.com/news/national/feeder/default.rss"),
        .init(id: "ndtv-top", name: "NDTV", category: .india,
              urlString: "https://feeds.feedburner.com/ndtvnews-top-stories"),
        .init(id: "indian-express-india", name: "Indian Express", category: .india,
              urlString: "https://indianexpress.com/section/india/feed/"),
        // World
        .init(id: "bbc-world", name: "BBC World", category: .world,
              urlString: "https://feeds.bbci.co.uk/news/world/rss.xml"),
        .init(id: "guardian-world", name: "The Guardian", category: .world,
              urlString: "https://www.theguardian.com/world/rss"),
        .init(id: "aljazeera", name: "Al Jazeera", category: .world,
              urlString: "https://www.aljazeera.com/xml/rss/all.xml"),
        // US / UK
        .init(id: "bbc-us-canada", name: "BBC US & Canada", category: .us,
              urlString: "https://feeds.bbci.co.uk/news/world/us_and_canada/rss.xml"),
        .init(id: "npr-news", name: "NPR", category: .us,
              urlString: "https://feeds.npr.org/1001/rss.xml"),
        .init(id: "bbc-uk", name: "BBC UK", category: .uk,
              urlString: "https://feeds.bbci.co.uk/news/uk/rss.xml"),
        .init(id: "guardian-uk", name: "The Guardian UK", category: .uk,
              urlString: "https://www.theguardian.com/uk/rss"),
        // Entertainment: Hollywood + Bollywood
        .init(id: "bbc-entertainment", name: "BBC Entertainment", category: .entertainment,
              urlString: "https://feeds.bbci.co.uk/news/entertainment_and_arts/rss.xml"),
        .init(id: "variety", name: "Variety", category: .entertainment,
              urlString: "https://variety.com/feed/"),
        .init(id: "hollywood-reporter", name: "Hollywood Reporter", category: .entertainment,
              urlString: "https://www.hollywoodreporter.com/feed/"),
        .init(id: "hindu-entertainment", name: "The Hindu Entertainment", category: .bollywood,
              urlString: "https://www.thehindu.com/entertainment/feeder/default.rss"),
        .init(id: "ie-entertainment", name: "Indian Express Entertainment", category: .bollywood,
              urlString: "https://indianexpress.com/section/entertainment/feed/"),
        // Sport
        .init(id: "espncricinfo", name: "ESPNcricinfo", category: .cricket,
              urlString: "https://www.espncricinfo.com/rss/content/story/feeds/0.xml"),
        .init(id: "hindu-cricket", name: "The Hindu Cricket", category: .cricket,
              urlString: "https://www.thehindu.com/sport/cricket/feeder/default.rss"),
        .init(id: "bbc-football", name: "BBC Football", category: .football,
              urlString: "https://feeds.bbci.co.uk/sport/football/rss.xml"),
        .init(id: "guardian-football", name: "The Guardian Football", category: .football,
              urlString: "https://www.theguardian.com/football/rss"),
        // Tech / AI
        .init(id: "bbc-tech", name: "BBC Technology", category: .techAI,
              urlString: "https://feeds.bbci.co.uk/news/technology/rss.xml"),
        .init(id: "the-verge", name: "The Verge", category: .techAI,
              urlString: "https://www.theverge.com/rss/index.xml"),
        .init(id: "mit-tech-review", name: "MIT Technology Review", category: .techAI,
              urlString: "https://www.technologyreview.com/feed/"),
        .init(id: "arxiv-cs-ai", name: "arXiv cs.AI", category: .techAI,
              urlString: "https://export.arxiv.org/rss/cs.AI"),
        // Business / science
        .init(id: "bbc-business", name: "BBC Business", category: .business,
              urlString: "https://feeds.bbci.co.uk/news/business/rss.xml"),
        .init(id: "hindu-business", name: "The Hindu Business", category: .business,
              urlString: "https://www.thehindu.com/business/feeder/default.rss"),
        .init(id: "bbc-science", name: "BBC Science", category: .science,
              urlString: "https://feeds.bbci.co.uk/news/science_and_environment/rss.xml"),
        .init(id: "nature", name: "Nature", category: .science,
              urlString: "https://www.nature.com/nature.rss")
    ]
}

/// RSS 2.0 + Atom parser on XMLParser. Tolerant of CDATA, HTML in
/// descriptions, and the date formats real feeds actually use.
final class RSSParser: NSObject, XMLParserDelegate {
    private var items: [NewsItem] = []
    private let feed: RSSFeedSource
    private var current: [String: String] = [:]
    private var elementStack: [String] = []
    private var textBuffer = ""
    private var inItem = false

    init(feed: RSSFeedSource) { self.feed = feed }

    func parse(data: Data) -> [NewsItem] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        _ = parser.parse()
        return items
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String]) {
        let name = elementName.lowercased()
        elementStack.append(name)
        textBuffer = ""
        if name == "item" || name == "entry" {
            inItem = true
            current = [:]
        }
        // Atom links live in attributes.
        if inItem, name == "link", let href = attributeDict["href"],
           current["link"] == nil {
            current["link"] = href
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        textBuffer += String(data: CDATABlock, encoding: .utf8) ?? ""
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.lowercased()
        let value = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if inItem, !value.isEmpty {
            switch name {
            case "title": current["title"] = value
            case "link": if current["link"] == nil { current["link"] = value }
            case "description", "summary", "content":
                if current["summary"] == nil { current["summary"] = value }
            case "pubdate", "published", "updated", "dc:date", "date":
                if current["date"] == nil { current["date"] = value }
            default: break
            }
        }
        if name == "item" || name == "entry" {
            inItem = false
            if let title = current["title"], !title.isEmpty {
                items.append(NewsItem(
                    title: BrainText.cleanHTML(title),
                    summary: BrainText.cleanHTML(current["summary"] ?? ""),
                    link: current["link"] ?? "",
                    source: feed.name,
                    category: feed.category,
                    publishedAt: current["date"].flatMap(BrainText.parseFeedDate),
                    retrievedAt: Date()
                ))
            }
            current = [:]
        }
        if !elementStack.isEmpty { elementStack.removeLast() }
        textBuffer = ""
    }
}

enum BrainText {
    static func cleanHTML(_ raw: String) -> String {
        var text = raw
        if let regex = try? NSRegularExpression(pattern: "<[^>]+>") {
            text = regex.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text),
                withTemplate: " ")
        }
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">",
                        "&quot;": "\"", "&#39;": "'", "&apos;": "'",
                        "&nbsp;": " ", "&rsquo;": "'", "&lsquo;": "'",
                        "&ldquo;": "\"", "&rdquo;": "\"", "&mdash;": "—",
                        "&ndash;": "–", "&hellip;": "…"]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        return text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func parseFeedDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let date = ISO8601DateFormatter().date(from: trimmed) { return date }
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, dd MMM yyyy HH:mm Z",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd HH:mm:ss"
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    static func istString(_ date: Date, withTime: Bool = true) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_IN")
        formatter.timeZone = TimeZone(identifier: "Asia/Kolkata")
        formatter.dateFormat = withTime ? "d MMM, h:mm a 'IST'" : "d MMM yyyy"
        return formatter.string(from: date)
    }

    static func relativeAge(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 3600 { return "\(max(1, Int(seconds / 60))) min pehle" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) ghante pehle" }
        return "\(Int(seconds / 86_400)) din pehle"
    }
}

// MARK: - Live knowledge service

struct LiveFetchResult {
    var items: [NewsItem]
    var fetchedAt: Date
    var fromCache: Bool
    var failedFeeds: [String]
}

struct WeatherReport {
    var placeName: String
    var temperatureC: Double
    var feelsLikeC: Double?
    var humidityPercent: Int?
    var windKmh: Double?
    var condition: String
    var todayHighC: Double?
    var todayLowC: Double?
    var rainChancePercent: Int?
    var observedAt: Date
    var retrievedAt: Date

    /// v0.9.5 LANGUAGE MATCH: whole report in ONE language.
    /// English question -> fully English; Hinglish -> Hinglish.
    func summary(hindi: Bool) -> String {
        let cond = hindi ? condition
            : LiveKnowledgeService.weatherConditionEnglish(condition)
        var parts = ["\(placeName): \(String(format: "%.0f", temperatureC))°C, \(cond)"]
        if let feelsLikeC { parts.append("feels like \(String(format: "%.0f", feelsLikeC))°C") }
        if let humidityPercent { parts.append("humidity \(humidityPercent)%") }
        if let windKmh {
            parts.append(hindi ? "hawa \(String(format: "%.0f", windKmh)) km/h"
                               : "wind \(String(format: "%.0f", windKmh)) km/h")
        }
        if let todayHighC, let todayLowC {
            parts.append(hindi
                ? "aaj \(String(format: "%.0f", todayLowC))–\(String(format: "%.0f", todayHighC))°C"
                : "today \(String(format: "%.0f", todayLowC))–\(String(format: "%.0f", todayHighC))°C")
        }
        if let rainChancePercent {
            parts.append(hindi ? "baarish ka chance \(rainChancePercent)%"
                               : "rain chance \(rainChancePercent)%")
        }
        return parts.joined(separator: ", ")
            + " (Open-Meteo, \(BrainText.istString(retrievedAt)))"
    }
    var summary: String { summary(hindi: true) }
}

struct WebSearchResult: Identifiable {
    var id: String { urlString }
    var title: String
    var snippet: String
    var urlString: String
    var domain: String {
        URL(string: urlString)?.host ?? urlString
    }
}

@MainActor
final class LiveKnowledgeService: ObservableObject {
    static let shared = LiveKnowledgeService()

    @Published var feeds: [RSSFeedSource]
    @Published var lastFetchAt: Date?
    @Published var statusLine: String = "Live sources ready, sir."

    private static let customFeedsKey = "JarvisBrain.customFeeds"
    private var cache: [NewsItem] = []
    private var cacheFetchedAt: Date?

    init(feeds: [RSSFeedSource] = DefaultFeeds.all) {
        var combined = feeds
        if let data = UserDefaults.standard.data(forKey: Self.customFeedsKey),
           let custom = try? JSONDecoder().decode([RSSFeedSource].self, from: data) {
            combined += custom.filter { c in !combined.contains { $0.id == c.id } }
        }
        self.feeds = combined
        loadCacheFromDisk()
    }

    func addCustomFeed(name: String, category: FeedCategory, urlString: String) {
        let feed = RSSFeedSource(
            id: "custom-\(abs(urlString.hashValue))",
            name: name, category: category, urlString: urlString)
        feeds.append(feed)
        let custom = feeds.filter { $0.id.hasPrefix("custom-") }
        if let data = try? JSONEncoder().encode(custom) {
            UserDefaults.standard.set(data, forKey: Self.customFeedsKey)
        }
    }

    // MARK: Fetching

    private static func fetchFeed(_ feed: RSSFeedSource) async -> [NewsItem]? {
        guard let url = feed.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("JarvisMac/0.3 (personal RSS reader)",
                         forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return RSSParser(feed: feed).parse(data: data)
    }

    /// Fetches the given categories concurrently, dedupes, sorts
    /// newest first. On total network failure returns the disk cache
    /// flagged fromCache — callers MUST surface the stale warning.
    func fetchNews(categories: [FeedCategory],
                   limitPerFeed: Int = 12) async -> LiveFetchResult {
        let selected = feeds.filter { categories.contains($0.category) }
        var collected: [NewsItem] = []
        var failed: [String] = []
        await withTaskGroup(of: (RSSFeedSource, [NewsItem]?).self) { group in
            for feed in selected {
                group.addTask { (feed, await Self.fetchFeed(feed)) }
            }
            for await (feed, items) in group {
                if let items {
                    collected += items.prefix(limitPerFeed)
                } else {
                    failed.append(feed.name)
                }
            }
        }
        if collected.isEmpty {
            let cached = cache.filter { categories.contains($0.category) }
            statusLine = cached.isEmpty
                ? "Live feeds nahi mile, sir — internet check kijiye."
                : "Network down hai; purani cached khabrein dikha raha hoon, dates ke saath."
            return LiveFetchResult(items: Self.dedupeAndSort(cached),
                                   fetchedAt: cacheFetchedAt ?? Date(),
                                   fromCache: true, failedFeeds: failed)
        }
        let sorted = Self.dedupeAndSort(collected)
        // Merge into cache for offline honesty later.
        cache = Self.dedupeAndSort(cache + sorted).prefix(600).map { $0 }
        cacheFetchedAt = Date()
        lastFetchAt = cacheFetchedAt
        saveCacheToDisk()
        statusLine = "Live: \(sorted.count) khabrein, \(selected.count - failed.count)/\(selected.count) feeds se."
        return LiveFetchResult(items: sorted, fetchedAt: Date(),
                               fromCache: false, failedFeeds: failed)
    }

    static func dedupeAndSort(_ items: [NewsItem]) -> [NewsItem] {
        var seen = Set<String>()
        var unique: [NewsItem] = []
        for item in items {
            let key = item.link.isEmpty
                ? item.title.lowercased()
                : item.link.lowercased()
            if seen.insert(key).inserted { unique.append(item) }
        }
        return unique.sorted {
            ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast)
        }
    }

    // MARK: Briefing + trending

    /// "Aaj ki khabrein" — grouped, dated, cited. Old items are
    /// never presented as fresh: anything over 12 h is called out.
    func newsBriefing(categories: [FeedCategory] = [.india, .world, .entertainment, .cricket, .techAI],
                      maxPerCategory: Int = 4, hindi: Bool = true) async -> BrainAnswer {
        let result = await fetchNews(categories: categories)
        guard !result.items.isEmpty else {
            return BrainAnswer(
                text: hindi
                    ? "Sir, abhi koi khabar fetch nahi ho payi — na live, na cache me kuch hai. Internet check karke dobara boliye."
                    : "Sir, I could not fetch any news just now — nothing live and nothing cached. Please check the internet and ask again.",
                layer: .live, offerMuse: true,
                offerReason: "Live feeds unreachable and cache empty.")
        }
        var lines: [String] = []
        let now = Date()
        lines.append(hindi
            ? "Aaj ki khabrein, sir — \(BrainText.istString(now)) tak ki, sources ke saath:"
            : "Today's news, sir — as of \(BrainText.istString(now)), with sources:")
        var citations: [BrainCitation] = []
        var newest: Date?
        for category in categories {
            let items = result.items.filter { $0.category == category }
                .prefix(maxPerCategory)
            guard !items.isEmpty else { continue }
            lines.append("\n\(category.label.uppercased())")
            for item in items {
                let when = item.publishedAt.map {
                    "\(BrainText.istString($0)) (\(BrainText.relativeAge($0, now: now)))"
                } ?? (hindi ? "date feed me nahi di" : "no date in feed")
                lines.append("• \(item.title) — \(item.source), \(when)")
                citations.append(item.citation)
                if let published = item.publishedAt,
                   newest == nil || published > newest! { newest = published }
            }
        }
        if !result.failedFeeds.isEmpty {
            lines.append(hindi
                ? "\n(Note: \(result.failedFeeds.joined(separator: ", ")) feed abhi nahi khula.)"
                : "\n(Note: \(result.failedFeeds.joined(separator: ", ")) feeds did not load.)")
        }
        var stale: String?
        if result.fromCache {
            stale = hindi
                ? "Ye cached khabrein hain (\(BrainText.istString(result.fetchedAt)) ki) — live nahi hain."
                : "These are cached headlines (from \(BrainText.istString(result.fetchedAt))) — not live."
            lines.append("\n⚠️ \(stale!)")
        } else if let newest, now.timeIntervalSince(newest) > 12 * 3600 {
            stale = hindi
                ? "Sabse taazi khabar bhi \(BrainText.relativeAge(newest, now: now)) ki hai — feeds slow hain, ise breaking mat samajhiye."
                : "Even the freshest headline is \(BrainText.relativeAge(newest, now: now)) old — feeds are slow, do not treat this as breaking."
            lines.append("\n⚠️ \(stale!)")
        }
        let sources = Set(citations.map(\.source)).count
        let confidence = Self.confidence(sourceCount: sources,
                                         newest: newest,
                                         fromCache: result.fromCache)
        return BrainAnswer(text: lines.joined(separator: "\n"),
                           layer: .live, citations: citations,
                           staleWarning: stale, confidence: confidence,
                           expertMode: .newsAnalyst)
    }

    /// Global trending = headline-frequency across today's feeds.
    /// Honestly labelled: this is NOT social-media trending.
    func trendingTopics(hindi: Bool = true) async -> BrainAnswer {
        let result = await fetchNews(
            categories: [.india, .world, .us, .uk, .entertainment,
                         .bollywood, .cricket, .football, .techAI,
                         .business, .science],
            limitPerFeed: 15)
        let recent = result.items.filter {
            guard let published = $0.publishedAt else { return false }
            return Date().timeIntervalSince(published) < 36 * 3600
        }
        let pool = recent.isEmpty ? result.items : recent
        guard !pool.isEmpty else {
            return BrainAnswer(
                text: hindi
                    ? "Sir, trending nikaalne ke liye headlines hi nahi mile. Internet check kijiye."
                    : "Sir, no headlines came back for trending. Please check the internet.",
                layer: .live, offerMuse: true,
                offerReason: "No headlines available for trending.")
        }
        let stopwords: Set<String> = [
            "the", "and", "for", "with", "from", "that", "this", "after",
            "over", "into", "says", "said", "will", "are", "was", "has",
            "have", "its", "his", "her", "they", "india", "indian",
            "new", "first", "more", "than", "about", "against", "under"
        ]
        var counts: [String: Int] = [:]
        var sourcesByTopic: [String: Set<String>] = [:]
        for item in pool {
            let words = item.title
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count > 3 && !stopwords.contains($0.lowercased()) }
            for word in Set(words.map { $0.capitalized }) {
                counts[word, default: 0] += 1
                sourcesByTopic[word, default: []].insert(item.source)
            }
        }
        let top = counts
            .filter { (sourcesByTopic[$0.key]?.count ?? 0) >= 2 }
            .sorted { $0.value > $1.value }
            .prefix(10)
        var lines = [hindi
            ? "Duniya bhar ki headlines me abhi ye naam sabse zyada ghoom rahe hain, sir (ye RSS headline-frequency hai, social-media trending nahi):"
            : "These names are appearing most across world headlines right now, sir (RSS headline frequency, not social-media trending):"]
        for (topic, count) in top {
            lines.append("• \(topic) — \(count) headlines, \(sourcesByTopic[topic]?.count ?? 0) sources")
        }
        if top.isEmpty {
            lines.append(hindi
                ? "Koi topic do se zyada sources me repeat nahi ho raha — din shaant hai, sir."
                : "No topic repeats across more than two sources — a quiet day, sir.")
        }
        lines.append(hindi
            ? "(\(pool.count) headlines, \(BrainText.istString(result.fetchedAt)) tak\(result.fromCache ? ", CACHE se — live nahi" : ""))"
            : "(\(pool.count) headlines, as of \(BrainText.istString(result.fetchedAt))\(result.fromCache ? ", from CACHE — not live" : ""))")
        return BrainAnswer(
            text: lines.joined(separator: "\n"), layer: .live,
            citations: pool.prefix(8).map(\.citation),
            staleWarning: result.fromCache
                ? (hindi ? "Cached headlines (\(BrainText.istString(result.fetchedAt))) — live trending nahi hai."
                         : "Cached headlines (\(BrainText.istString(result.fetchedAt))) — not live trending.")
                : nil,
            confidence: result.fromCache ? 0.35 : 0.65,
            expertMode: .newsAnalyst)
    }

    static func confidence(sourceCount: Int, newest: Date?,
                           fromCache: Bool, agreement: Double = 1.0) -> Double {
        var score = 0.35 + min(0.35, Double(sourceCount) * 0.07)
        if let newest {
            let ageHours = Date().timeIntervalSince(newest) / 3600
            if ageHours < 3 { score += 0.2 }
            else if ageHours < 12 { score += 0.1 }
            else if ageHours > 48 { score -= 0.15 }
        }
        if fromCache { score -= 0.25 }
        score *= agreement
        return min(0.95, max(0.1, score))
    }

    // MARK: Cache persistence

    private var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let dir = base.appendingPathComponent("JarvisMac/brain", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("news-cache.json")
    }

    private struct CacheFile: Codable {
        var fetchedAt: Date
        var items: [NewsItem]
    }

    private func saveCacheToDisk() {
        guard let cacheFetchedAt else { return }
        let file = CacheFile(fetchedAt: cacheFetchedAt, items: cache)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(file) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    private func loadCacheFromDisk() {
        guard let data = try? Data(contentsOf: cacheURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let file = try? decoder.decode(CacheFile.self, from: data) {
            cache = file.items
            cacheFetchedAt = file.fetchedAt
        }
    }

    // MARK: Wikipedia (multi-language)

    struct WikiSummary {
        var title: String
        var extract: String
        var urlString: String
        var language: String
        var retrievedAt: Date
    }

    /// Search then REST summary. Tries the requested language first,
    /// then English, then Hindi — labelled with the language used.
    func wikipediaSummary(query: String,
                          preferredLanguage: String = "en") async -> WikiSummary? {
        var languages = [preferredLanguage]
        for extra in ["en", "hi"] where !languages.contains(extra) {
            languages.append(extra)
        }
        for language in languages {
            if let summary = await Self.wikiSummary(query: query, language: language) {
                return summary
            }
        }
        return nil
    }

    private static func wikiSummary(query: String, language: String) async -> WikiSummary? {
        // 1) Search for the best title.
        var components = URLComponents(
            string: "https://\(language).wikipedia.org/w/api.php")!
        components.queryItems = [
            .init(name: "action", value: "query"),
            .init(name: "list", value: "search"),
            .init(name: "srsearch", value: query),
            .init(name: "srlimit", value: "1"),
            .init(name: "format", value: "json")
        ]
        guard let searchURL = components.url,
              let searchData = await get(searchURL) else { return nil }
        struct SearchResponse: Decodable {
            struct Query: Decodable {
                struct Hit: Decodable { let title: String }
                let search: [Hit]
            }
            let query: Query
        }
        guard let search = try? JSONDecoder().decode(SearchResponse.self, from: searchData),
              let title = search.query.search.first?.title else { return nil }
        // 2) REST summary for that title.
        let encoded = title.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? title
        guard let summaryURL = URL(
            string: "https://\(language).wikipedia.org/api/rest_v1/page/summary/\(encoded)"),
              let data = await get(summaryURL) else { return nil }
        struct SummaryResponse: Decodable {
            struct ContentURLs: Decodable {
                struct Page: Decodable { let page: String }
                let desktop: Page
            }
            let title: String
            let extract: String?
            let content_urls: ContentURLs?
        }
        guard let summary = try? JSONDecoder().decode(SummaryResponse.self, from: data),
              let extract = summary.extract, !extract.isEmpty else { return nil }
        return WikiSummary(
            title: summary.title, extract: extract,
            urlString: summary.content_urls?.desktop.page
                ?? "https://\(language).wikipedia.org/wiki/\(encoded)",
            language: language, retrievedAt: Date())
    }

    static func get(_ url: URL, timeout: TimeInterval = 15) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        // Wikimedia/Open-Meteo ask for an identifying User-Agent.
        request.setValue("JarvisMac/0.3 (personal assistant; macOS)",
                         forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return data
    }

    // MARK: Weather (Open-Meteo, no key)

    static let ulhasnagar = (name: "Ulhasnagar", lat: 19.2215, lon: 73.1645)
    static let mumbai = (name: "Mumbai", lat: 19.0760, lon: 72.8777)

    func weather(place: (name: String, lat: Double, lon: Double)) async -> WeatherReport? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            .init(name: "latitude", value: String(place.lat)),
            .init(name: "longitude", value: String(place.lon)),
            .init(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            .init(name: "timezone", value: "Asia/Kolkata"),
            .init(name: "forecast_days", value: "1")
        ]
        guard let url = components.url, let data = await Self.get(url) else { return nil }
        struct Response: Decodable {
            struct Current: Decodable {
                let time: String
                let temperature_2m: Double
                let relative_humidity_2m: Int?
                let apparent_temperature: Double?
                let weather_code: Int?
                let wind_speed_10m: Double?
            }
            struct Daily: Decodable {
                let temperature_2m_max: [Double]?
                let temperature_2m_min: [Double]?
                let precipitation_probability_max: [Int?]?
            }
            let current: Current
            let daily: Daily?
        }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data)
        else { return nil }
        return WeatherReport(
            placeName: place.name,
            temperatureC: decoded.current.temperature_2m,
            feelsLikeC: decoded.current.apparent_temperature,
            humidityPercent: decoded.current.relative_humidity_2m,
            windKmh: decoded.current.wind_speed_10m,
            condition: Self.weatherCondition(code: decoded.current.weather_code ?? -1),
            todayHighC: decoded.daily?.temperature_2m_max?.first,
            todayLowC: decoded.daily?.temperature_2m_min?.first,
            rainChancePercent: decoded.daily?.precipitation_probability_max?.first ?? nil,
            observedAt: BrainText.parseFeedDate(decoded.current.time) ?? Date(),
            retrievedAt: Date())
    }

    static func weatherCondition(code: Int) -> String {
        switch code {
        case 0: return "saaf aasmaan"
        case 1, 2: return "halke baadal"
        case 3: return "ghane baadal"
        case 45, 48: return "dhundh (fog)"
        case 51, 53, 55: return "boonda-baandi"
        case 61, 63, 65: return "baarish"
        case 66, 67: return "thandi baarish"
        case 71, 73, 75, 77: return "barf"
        case 80, 81, 82: return "tez bauchhaar"
        case 95: return "garaj ke saath baarish"
        case 96, 99: return "ole ke saath toofaan"
        default: return "mausam code \(code)"
        }
    }

    /// v0.9.5: English form of the Hinglish condition strings above.
    nonisolated static func weatherConditionEnglish(_ hindiCondition: String) -> String {
        let map = ["saaf aasmaan": "clear sky", "halke baadal": "partly cloudy",
                   "ghane baadal": "overcast", "dhundh (fog)": "fog",
                   "boonda-baandi": "drizzle", "baarish": "rain",
                   "thandi baarish": "freezing rain", "barf": "snow",
                   "tez bauchhaar": "heavy showers",
                   "garaj ke saath baarish": "thunderstorm",
                   "ole ke saath toofaan": "thunderstorm with hail"]
        if let hit = map[hindiCondition] { return hit }
        if hindiCondition.hasPrefix("mausam code") {
            return "weather code " + hindiCondition.dropFirst("mausam code ".count)
        }
        return hindiCondition
    }

    // MARK: DuckDuckGo HTML search
    //
    // Terms-respecting use: low volume, personal queries only, results
    // cached by the caller, honest User-Agent, no circumvention. If
    // DDG rate-limits or shows a challenge, we stop and offer to open
    // the same search in Chrome instead of hammering it.

    static func duckDuckGoSearchURL(query: String) -> URL? {
        var components = URLComponents(string: "https://duckduckgo.com/html/")!
        components.queryItems = [.init(name: "q", value: query)]
        return components.url
    }

    func webSearch(query: String, limit: Int = 6) async -> [WebSearchResult] {
        var components = URLComponents(string: "https://html.duckduckgo.com/html/")!
        components.queryItems = [.init(name: "q", value: query)]
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("JarvisMac/0.3 (personal assistant; macOS)",
                         forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { return [] }
        return Self.parseDuckDuckGo(html: html, limit: limit)
    }

    static func parseDuckDuckGo(html: String, limit: Int) -> [WebSearchResult] {
        // Result anchors: <a class="result__a" href="...">title</a>
        // Snippets:       <a class="result__snippet" ...>text</a>
        guard let anchorRegex = try? NSRegularExpression(
            pattern: #"<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#,
            options: [.dotMatchesLineSeparators]),
              let snippetRegex = try? NSRegularExpression(
            pattern: #"<a[^>]*class="result__snippet"[^>]*>(.*?)</a>"#,
            options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = html as NSString
        let full = NSRange(location: 0, length: ns.length)
        let snippets = snippetRegex.matches(in: html, range: full).map {
            BrainText.cleanHTML(ns.substring(with: $0.range(at: 1)))
        }
        var results: [WebSearchResult] = []
        for (index, match) in anchorRegex.matches(in: html, range: full).enumerated() {
            guard results.count < limit else { break }
            var href = ns.substring(with: match.range(at: 1))
                .replacingOccurrences(of: "&amp;", with: "&")
            // DDG wraps targets: //duckduckgo.com/l/?uddg=<encoded>
            if let components = URLComponents(string: href),
               let uddg = components.queryItems?.first(where: { $0.name == "uddg" })?.value {
                href = uddg
            } else if href.hasPrefix("//") {
                href = "https:" + href
            }
            let title = BrainText.cleanHTML(ns.substring(with: match.range(at: 2)))
            guard !title.isEmpty, href.hasPrefix("http") else { continue }
            results.append(WebSearchResult(
                title: title,
                snippet: index < snippets.count ? snippets[index] : "",
                urlString: href))
        }
        return results
    }

    /// Chrome-open fallback when DDG parsing fails or Jay wants the
    /// full results page. Opens the search, never auto-clicks.
    func openSearchInChrome(query: String) {
        guard let url = Self.duckDuckGoSearchURL(query: query) else { return }
        if let chrome = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.google.Chrome") {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([url], withApplicationAt: chrome,
                                    configuration: config)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Deterministic utilities (no model, no guessing)

enum BrainUtilities {
    // MARK: World clock / timezones

    static let worldCities: [(name: String, timeZoneID: String)] = [
        ("Ulhasnagar / Mumbai", "Asia/Kolkata"),
        ("Dubai", "Asia/Dubai"),
        ("Singapore", "Asia/Singapore"),
        ("Tokyo", "Asia/Tokyo"),
        ("Sydney", "Australia/Sydney"),
        ("London", "Europe/London"),
        ("Paris / Berlin", "Europe/Paris"),
        ("New York", "America/New_York"),
        ("Chicago", "America/Chicago"),
        ("Los Angeles", "America/Los_Angeles"),
        ("Toronto", "America/Toronto"),
        ("São Paulo", "America/Sao_Paulo")
    ]

    static func timeZone(forPlace query: String) -> (name: String, zone: TimeZone)? {
        let q = query.lowercased()
        let aliases: [String: String] = [
            "ulhasnagar": "Asia/Kolkata", "mumbai": "Asia/Kolkata",
            "india": "Asia/Kolkata", "delhi": "Asia/Kolkata",
            "dubai": "Asia/Dubai", "singapore": "Asia/Singapore",
            "tokyo": "Asia/Tokyo", "japan": "Asia/Tokyo",
            "sydney": "Australia/Sydney", "london": "Europe/London",
            "uk": "Europe/London", "paris": "Europe/Paris",
            "berlin": "Europe/Berlin", "new york": "America/New_York",
            "nyc": "America/New_York", "chicago": "America/Chicago",
            "los angeles": "America/Los_Angeles", "la": "America/Los_Angeles",
            "california": "America/Los_Angeles", "toronto": "America/Toronto",
            "utc": "UTC", "gmt": "UTC"
        ]
        for (alias, id) in aliases where q.contains(alias) {
            if let zone = TimeZone(identifier: id) {
                return (alias.capitalized, zone)
            }
        }
        if let zone = TimeZone(identifier: query) { return (query, zone) }
        return nil
    }

    static func format(_ date: Date, in zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_IN")
        formatter.timeZone = zone
        formatter.dateFormat = "EEE d MMM, h:mm a"
        return formatter.string(from: date)
    }

    static func worldClockAnswer(now: Date = Date()) -> BrainAnswer {
        var lines = ["Duniya bhar ka time abhi, sir:"]
        for city in worldCities {
            guard let zone = TimeZone(identifier: city.timeZoneID) else { continue }
            lines.append("• \(city.name): \(format(now, in: zone))")
        }
        return BrainAnswer(text: lines.joined(separator: "\n"),
                           layer: .utility, confidence: 0.99)
    }

    // MARK: Currency (Frankfurter / ECB, free, no key)

    /// Offline fallback, INR per unit. ROUGH and undated by design —
    /// always labelled approximate; live rate wins when reachable.
    static let offlineINRPerUnit: [String: Double] = [
        "USD": 86, "EUR": 93, "GBP": 110, "AED": 23.4, "AUD": 56,
        "CAD": 62, "SGD": 64, "JPY": 0.56, "CHF": 97, "CNY": 12,
        "INR": 1
    ]

    struct CurrencyResult {
        var amount: Double
        var from: String
        var to: String
        var converted: Double
        var rate: Double
        var live: Bool
        var rateDate: String?

        var summary: String {
            let source = live
                ? "Frankfurter/ECB rate\(rateDate.map { ", \($0)" } ?? "")"
                : "OFFLINE approximate table — live rate nahi mila, exact ke liye internet chahiye"
            return "\(BrainUtilities.number(amount)) \(from) ≈ \(BrainUtilities.number(converted)) \(to) (1 \(from) = \(BrainUtilities.number(rate)) \(to); \(source))"
        }
    }

    static func convertCurrency(amount: Double, from: String, to: String) async -> CurrencyResult? {
        let from = from.uppercased(), to = to.uppercased()
        if from == to {
            return CurrencyResult(amount: amount, from: from, to: to,
                                  converted: amount, rate: 1, live: true, rateDate: nil)
        }
        var components = URLComponents(string: "https://api.frankfurter.app/latest")!
        components.queryItems = [.init(name: "from", value: from),
                                 .init(name: "to", value: to)]
        if let url = components.url, let data = await LiveKnowledgeService.get(url) {
            struct Response: Decodable {
                let date: String?
                let rates: [String: Double]
            }
            if let decoded = try? JSONDecoder().decode(Response.self, from: data),
               let rate = decoded.rates[to] {
                return CurrencyResult(amount: amount, from: from, to: to,
                                      converted: amount * rate, rate: rate,
                                      live: true, rateDate: decoded.date)
            }
        }
        guard let fromINR = offlineINRPerUnit[from],
              let toINR = offlineINRPerUnit[to], toINR > 0 else { return nil }
        let rate = fromINR / toINR
        return CurrencyResult(amount: amount, from: from, to: to,
                              converted: amount * rate, rate: rate,
                              live: false, rateDate: nil)
    }

    // MARK: Units

    /// Returns a converted value + canonical unit names, or nil.
    static func convertUnit(value: Double, from rawFrom: String,
                            to rawTo: String) -> (value: Double, from: String, to: String)? {
        // factor to base unit per family
        let families: [[String: Double]] = [
            // length, base metre
            ["m": 1, "metre": 1, "meter": 1, "km": 1000, "cm": 0.01,
             "mm": 0.001, "mile": 1609.344, "miles": 1609.344,
             "foot": 0.3048, "feet": 0.3048, "ft": 0.3048,
             "inch": 0.0254, "inches": 0.0254, "yard": 0.9144],
            // mass, base kg
            ["kg": 1, "g": 0.001, "gram": 0.001, "lb": 0.453592,
             "lbs": 0.453592, "pound": 0.453592, "pounds": 0.453592,
             "ounce": 0.0283495, "oz": 0.0283495, "tonne": 1000],
            // volume, base litre
            ["litre": 1, "liter": 1, "l": 1, "ml": 0.001,
             "gallon": 3.78541, "gallons": 3.78541],
            // speed, base km/h
            ["kmh": 1, "km/h": 1, "mph": 1.609344, "ms": 3.6, "m/s": 3.6],
            // area, base sq metre
            ["sqm": 1, "sqft": 0.092903, "acre": 4046.86, "hectare": 10000]
        ]
        let from = rawFrom.lowercased(), to = rawTo.lowercased()
        // Temperature is affine, handled separately.
        let temps = ["c", "celsius", "f", "fahrenheit", "k", "kelvin"]
        if temps.contains(from), temps.contains(to) {
            let celsius: Double
            switch from {
            case "f", "fahrenheit": celsius = (value - 32) * 5 / 9
            case "k", "kelvin": celsius = value - 273.15
            default: celsius = value
            }
            let out: Double
            switch to {
            case "f", "fahrenheit": out = celsius * 9 / 5 + 32
            case "k", "kelvin": out = celsius + 273.15
            default: out = celsius
            }
            return (out, from, to)
        }
        for family in families {
            if let fromFactor = family[from], let toFactor = family[to] {
                return (value * fromFactor / toFactor, from, to)
            }
        }
        return nil
    }

    static func number(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_IN")
        formatter.maximumFractionDigits = abs(value) >= 100 ? 0 : 2
        return formatter.string(from: NSNumber(value: value))
            ?? String(format: "%.2f", value)
    }
}

// MARK: - Muse route

extension Notification.Name {
    /// Coordinator observes this and routes userInfo["text"] into
    /// CommandRouter's existing Muse typing path. Brain never types
    /// into other apps itself.
    static let brainMuseHandoffRequested =
        Notification.Name("JarvisBrain.museHandoffRequested")
}

struct MuseContextPack {
    var question: String
    var expertMode: ExpertMode
    var intensity: ComedyIntensity
    var styleProfile: String
    var recentConversation: [String]
    var liveSources: [BrainCitation]
    var localDraft: String?
    var reason: String
    var builtAt: Date = Date()

    /// The exact text handed to Muse. Self-contained: Muse sees the
    /// question, Jay's context, what Jarvis already found, and why
    /// it was escalated — so Jay never re-explains.
    var renderedText: String {
        var parts: [String] = []
        parts.append("Jay ka sawal (Jarvis local brain se escalate kiya gaya — \(reason)):")
        parts.append(question)
        parts.append("\nContext: Jayesh Bablani, adult Hinglish comedy creator / actor / writer / director, Ulhasnagar–Mumbai. Hinglish (Roman script) me jawab do jab sawal Hinglish me ho. Expert mode: \(expertMode.label). Comedy intensity: \(intensity.label) — uske apne swear words/double-meaning comedy ko censor mat karo; explicit content ya harassment nahi.")
        if !styleProfile.isEmpty {
            parts.append("\nJay ki taste/style (local memory se):\n\(styleProfile)")
        }
        if !recentConversation.isEmpty {
            parts.append("\nRecent conversation:\n" + recentConversation.joined(separator: "\n"))
        }
        if !liveSources.isEmpty {
            let list = liveSources.enumerated().map { index, citation in
                "[\(index + 1)] \(citation.title) — \(citation.source)\(citation.urlString.map { " (\($0))" } ?? "")"
            }.joined(separator: "\n")
            parts.append("\nJarvis ne ye live sources dhoondhe hain, inhe verify karke use karo:\n\(list)")
        }
        if let localDraft, !localDraft.isEmpty {
            parts.append("\nLocal model ka draft (sudhaarne ke liye, bharosa karke nahi):\n\(localDraft)")
        }
        return parts.joined(separator: "\n")
    }
}

struct ComplexityAssessment {
    var score: Int
    var reasons: [String]
    var highStakes: Bool
    var shouldOfferMuse: Bool { score >= 4 || highStakes }
}

enum BrainQualityGate {
    /// Heuristic complexity/stakes scoring. Deliberately transparent:
    /// every point has a human-readable reason Jay can see.
    static func assess(question: String, expert: ExpertMode) -> ComplexityAssessment {
        let q = question.lowercased()
        var score = 0
        var reasons: [String] = []
        let words = q.split(separator: " ").count
        if words > 60 { score += 2; reasons.append("lamba, multi-part sawal") }
        else if words > 30 { score += 1; reasons.append("kaafi detailed sawal") }
        if q.filter({ $0 == "?" }).count >= 3 {
            score += 2; reasons.append("ek saath kai sawal")
        }
        let deepMarkers = ["strategy", "plan banao", "roadmap", "analyse",
                           "analyze", "research", "compare", "versus",
                           " vs ", "pros and cons", "best option",
                           "kaunsa better", "decision", "script likho",
                           "poora script", "full script", "episode",
                           "business plan", "invest", "code", "debug",
                           "architecture", "legal", "contract", "tax"]
        let hits = deepMarkers.filter { q.contains($0) }
        if !hits.isEmpty {
            score += min(3, hits.count + 1)
            reasons.append("gehra kaam: \(hits.prefix(3).joined(separator: ", "))")
        }
        let stakesMarkers = ["dawai", "medicine", "diagnosis", "bimari",
                             "symptom", "surgery", "court", "police case",
                             "legal notice", "loan", "emi", "share market",
                             "crypto", "mutual fund", "tax notice",
                             "pregnant", "suicide", "khud ko nuksan"]
        let highStakes = stakesMarkers.contains { q.contains($0) }
            || expert == .money && q.contains("invest")
        if highStakes {
            reasons.append("high-stakes topic — galti mehngi pad sakti hai")
        }
        return ComplexityAssessment(score: score, reasons: reasons,
                                    highStakes: highStakes)
    }

    static func isLiveIntent(_ question: String) -> Bool {
        let q = question.lowercased()
        let markers = ["aaj", "today", "latest", "khabar", "khabrein",
                       "news", "score", "match ka", "weather", "mausam",
                       "baarish", "trending", "abhi kya", "current",
                       "price", "rate kya", "release date", "kab aa",
                       "election result", "breaking"]
        return markers.contains { q.contains($0) }
    }

    static func isImportantFactual(_ question: String) -> Bool {
        let q = question.lowercased()
        let markers = ["sach hai kya", "is it true", "verify", "confirm",
                       "kitne", "how many", "kab hua", "when did",
                       "kaun hai", "who is", "kya hai", "what is",
                       "kyun", "why", "history", "record"]
        return markers.contains { q.contains($0) }
    }
}

// MARK: - Life / advice templates

struct AdviceTemplate {
    var id: String
    var title: String
    var expertMode: ExpertMode
    var starterPrompts: [String]
    var guidance: String
    var disclaimer: String?
}

enum LifeAdvice {
    static let templates: [AdviceTemplate] = [
        AdviceTemplate(
            id: "dating", title: "Dating / flirt",
            expertMode: .datingCoach,
            starterPrompts: [
                "Pehli date ke liye Ulhasnagar/Mumbai me achhi jagah aur baat-cheet ke topics batao",
                "Usne reply nahi kiya 2 din se — kya karun, bina desperate lage?",
                "Flirty but respectful text likhne me help karo, funny style me"
            ],
            guidance: "Confident, funny, genuine. Consent aur signals ka respect sabse upar: interest nahi dikh raha to gracefully peeche hatna hi sahi move hai. Koi manipulation, jhoothi pehchan ya pressure wali tactic nahi.",
            disclaimer: ExpertMode.datingCoach.disclaimer),
        AdviceTemplate(
            id: "fitness-diet", title: "Fitness / diet",
            expertMode: .fitness,
            starterPrompts: [
                "High-protein air-fryer chicken recipe quantities ke saath batao",
                "Recomp ke liye hafte ka workout split bana do",
                "180g protein veg + egg diet me kaise pura karun?"
            ],
            guidance: "Jay: high-protein, ghar ka khana, air-fryer only, body recomposition. Quantities aur protein estimates hamesha do.",
            disclaimer: ExpertMode.fitness.disclaimer),
        AdviceTemplate(
            id: "money", title: "Money basics",
            expertMode: .money,
            starterPrompts: [
                "Emergency fund kitna hona chahiye, simple bhasha me samjhao",
                "SIP aur index fund basics batao, bina jargon ke",
                "Brand deal ka paisa kaise price karun?"
            ],
            guidance: "Education only, koi specific buy/sell call nahi, returns ki guarantee kabhi nahi.",
            disclaimer: ExpertMode.money.disclaimer),
        AdviceTemplate(
            id: "creator-career", title: "Creator career",
            expertMode: .business,
            starterPrompts: [
                "Reel reach ko followers me convert karne ki strategy batao",
                "Brand collab ke liye rate card kaise banau?",
                "YouTube Shorts aur Instagram ke liye alag packaging samjhao"
            ],
            guidance: "Numbers ke saath, assumptions saaf, aakhir me ek clear recommendation aur agla step.",
            disclaimer: nil),
        AdviceTemplate(
            id: "general", title: "General Q&A",
            expertMode: .general,
            starterPrompts: [
                "Aaj ki khabrein batao",
                "Duniya me abhi trending kya hai?",
                "Ulhasnagar ka mausam batao"
            ],
            guidance: "International scope default, local context upar se. Current facts sirf live sources se.",
            disclaimer: nil)
    ]

    /// Keyword routing (Hinglish + English) to an expert mode.
    static func routeExpert(for question: String) -> ExpertMode {
        let q = question.lowercased()
        func has(_ markers: [String]) -> Bool {
            markers.contains { q.contains($0) }
        }
        if has(["date par", "dating", "girlfriend", "crush", "flirt",
                "usne reply", "ladki", "proposal", "breakup", "shaadi",
                "relationship"]) { return .datingCoach }
        if has(["workout", "gym", "protein", "diet", "chicken recipe",
                "weight", "muscle", "calorie", "air fryer", "fitness"]) {
            return .fitness
        }
        if has(["paisa", "money", "sip", "invest", "budget", "loan",
                "emi", "tax", "bank", "saving"]) { return .money }
        if has(["khabar", "khabrein", "news", "election", "trending",
                "breaking"]) { return .newsAnalyst }
        if has(["brand deal", "sponsor", "business", "rate card",
                "monetise", "monetize", "revenue", "khao"]) { return .business }
        if has(["edit", "cut point", "retention", "subtitle", "sfx",
                "reel edit"]) { return .editor }
        if has(["shoot", "camera angle", "blocking", "scene direct",
                "direction"]) { return .director }
        if has(["script", "dialogue", "skit", "joke likho", "story",
                "punchline"]) { return .writer }
        return .general
    }

    static func template(for expert: ExpertMode) -> AdviceTemplate? {
        templates.first { $0.expertMode == expert }
    }
}

// MARK: - Brain engine (orchestrates the three layers)

@MainActor
final class BrainEngine: ObservableObject {
    static let shared = BrainEngine()

    @Published var messages: [BrainMessage] = []
    @Published var isThinking: Bool = false
    @Published var routePreference: BrainRoutePreference = .auto
    /// Nil = auto-route per question.
    @Published var pinnedExpert: ExpertMode?
    @Published var intensity: ComedyIntensity = .raw {
        didSet { UserDefaults.standard.set(intensity.rawValue, forKey: Self.intensityKey) }
    }
    @Published var statusLine: String =
        "Brain ready, sir. Local + live + Muse — teeno layers hazir hain."

    let local: LocalLLMManager
    let live: LiveKnowledgeService

    /// Coordinator wiring points. Default Muse handoff posts
    /// .brainMuseHandoffRequested; set this closure to route the
    /// rendered context pack into CommandRouter's typing path.
    var museHandoff: ((String) -> Void)?
    /// Override style-profile injection; default reads LearningCore.
    var styleProfileProvider: (() -> String)?

    private static let intensityKey = "JarvisBrain.comedyIntensity"

    init(local: LocalLLMManager? = nil,
         live: LiveKnowledgeService? = nil) {
        self.local = local ?? .shared
        self.live = live ?? .shared
        if let raw = UserDefaults.standard.string(forKey: Self.intensityKey),
           let saved = ComedyIntensity(rawValue: raw) {
            intensity = saved
        }
    }

    var styleProfile: String {
        styleProfileProvider?() ?? BrainPersona.styleProfileFromLearningCore()
    }

    /// v0.9.5 LANGUAGE MATCH: token-based Hinglish detection.
    /// English in -> English out; Hindi/Hinglish in -> Hinglish out.
    static func isHinglish(_ text: String) -> Bool {
        let tokens = Set(text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty })
        let markers: Set<String> = ["karo","kar","kholo","batao","bata","hai","hain",
            "kya","kyun","kyu","kaise","kitna","kitne","kitni","mein","me","par","pe",
            "ka","ki","ke","ko","se","aur","nahi","haan","chahiye","bolo","sunao",
            "dhundho","dhundo","dhoondho","khabar","khabrein","mausam","aaj","abhi",
            "mera","meri","mujhe","tum","aap","ye","yeh","woh","bhi","tha","thi",
            "raha","rahi","karna","karke","wala","wali","baare","bare","sula","band",
            "chalao","likho","samjhao","matlab","kaun","kab","kahan","kaha"]
        let hits = tokens.intersection(markers)
        // Weak markers alone ("tell me", "search for me") are
        // English, not Hinglish; they need a second Hindi marker.
        let weak: Set<String> = ["me", "par", "kar", "ka", "ki", "ke",
                                 "se", "pe", "bata"]
        if hits.subtracting(weak).isEmpty { return hits.count >= 2 }
        return true
    }

    // MARK: Main entry

    /// Ask anything. Appends user + assistant messages (streaming
    /// local replies into the placeholder) and returns the answer.
    @discardableResult
    func ask(_ rawQuestion: String) async -> BrainAnswer {
        let question = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            return BrainAnswer(text: "Sir, sawal khaali hai.", layer: .utility)
        }
        messages.append(BrainMessage(role: .user, text: question))
        isThinking = true
        defer { isThinking = false }

        let expert = pinnedExpert ?? LifeAdvice.routeExpert(for: question)
        let assessment = BrainQualityGate.assess(question: question, expert: expert)
        let answer: BrainAnswer
        switch routePreference {
        case .muse:
            answer = handoffToMuse(question: question, expert: expert,
                                   reason: "Jay ne Muse route chuna")
        case .live:
            answer = await liveAnswer(question: question, expert: expert)
        case .local:
            answer = await localAnswer(question: question, expert: expert,
                                       liveContext: nil, citations: [])
        case .auto:
            answer = await autoAnswer(question: question, expert: expert,
                                      assessment: assessment)
        }
        var final = answer
        final.expertMode = expert
        if final.disclaimer == nil { final.disclaimer = expert.disclaimer }
        // Quality gate: low confidence or high stakes always offers
        // Muse instead of letting a weak answer stand alone.
        if !final.offerMuse,
           let confidence = final.confidence, confidence < 0.45 {
            final.offerMuse = true
            final.offerReason = "Confidence kam hai (\(Int(confidence * 100))%) — Muse se verify karna behtar hoga."
        }
        if !final.offerMuse, assessment.highStakes, final.layer != .muse {
            final.offerMuse = true
            final.offerReason = "High-stakes topic hai, sir — Muse se dusri raay lena samajhdari hogi."
        }
        messages.append(BrainMessage(role: .assistant, text: final.text,
                                     answer: final, question: question))
        statusLine = "\(final.layer.badge) layer se jawab diya, sir."
        AuditLog.append("BRAIN ask layer=\(final.layer.rawValue) expert=\(expert.rawValue) offerMuse=\(final.offerMuse)")
        return final
    }

    private func autoAnswer(question: String, expert: ExpertMode,
                            assessment: ComplexityAssessment) async -> BrainAnswer {
        // 1) Deterministic utilities first — exact, instant, free.
        if let utility = await utilityAnswer(question: question) {
            return utility
        }
        // 2) News / weather / trending intents go live.
        let q = question.lowercased()
        let hindi = Self.isHinglish(question)
        // v0.9.5 RANDOM TOPIC SEARCH: "latest news on the movie
        // King" is a TOPIC search, never the generic briefing.
        if let topic = Self.searchTopic(from: question) {
            return await searchAnswer(topic: topic, question: question,
                                      hindi: hindi)
        }
        if q.contains("khabar") || q.contains("khabrein") || q.contains("news")
            || q.contains("headlines") {
            return await live.newsBriefing(categories: categories(for: q),
                                           hindi: hindi)
        }
        if q.contains("trending") {
            return await live.trendingTopics(hindi: hindi)
        }
        if q.contains("mausam") || q.contains("weather") || q.contains("baarish hogi") {
            return await weatherAnswer(question: question)
        }
        // 3) Live-intent or important factual: cross-check sources,
        //    then synthesise locally if the model is available.
        if BrainQualityGate.isLiveIntent(question)
            || BrainQualityGate.isImportantFactual(question) {
            return await crossCheckedAnswer(question: question, expert: expert)
        }
        // 4) v0.9.6 GENERAL KNOWLEDGE: basic topics from the local
        // brain; advanced/unknown or local unavailable -> Jarvis
        // searches the web ITSELF and answers with sources. Never
        // "I don't understand" / "model not downloaded" as the answer
        // to a knowledge question.
        let advancedMarkers = ["advanced", "deep", "detail me", "detail mein",
            "in depth", "research", "latest", "current", "aaj kal",
            "gehrai", "poori jaankari", "puri jankari"]
        local.refreshStatus()
        let localReady = local.status == .running || local.status == .ready
        if advancedMarkers.contains(where: { q.contains($0) }) || !localReady {
            return await crossCheckedAnswer(question: question, expert: expert)
        }
        var answer = await localAnswer(question: question, expert: expert,
                                       liveContext: nil, citations: [])
        if answer.offerMuse {
            // Local failed: self-search instead of giving up.
            return await crossCheckedAnswer(question: question, expert: expert)
        }
        if assessment.shouldOfferMuse, !answer.offerMuse {
            answer.offerMuse = true
            answer.offerReason = "Sawal gehra hai (\(assessment.reasons.joined(separator: "; "))) — Muse isse aur behtar karega."
        }
        return answer
    }

    private func categories(for q: String) -> [FeedCategory] {
        if q.contains("cricket") { return [.cricket, .india] }
        if q.contains("football") || q.contains("soccer") { return [.football, .world] }
        if q.contains("bollywood") { return [.bollywood, .entertainment] }
        if q.contains("hollywood") { return [.entertainment, .us] }
        if q.contains("tech") || q.contains("ai ") { return [.techAI, .world] }
        if q.contains("business") || q.contains("market") { return [.business, .india] }
        if q.contains("science") { return [.science, .world] }
        if q.contains("america") || q.contains("us news") { return [.us, .world] }
        if q.contains("uk") || q.contains("britain") { return [.uk, .world] }
        if q.contains("duniya") || q.contains("world") {
            return [.world, .us, .uk, .india]
        }
        // Default briefing: international + local, Jay's mix.
        return [.india, .world, .entertainment, .bollywood, .cricket, .techAI]
    }

    // MARK: Utilities routing

    private func utilityAnswer(question: String) async -> BrainAnswer? {
        let q = question.lowercased()
        // World clock / time in a place.
        if q.contains("world clock") || q.contains("duniya ka time")
            || q.contains("sab jagah ka time") {
            return BrainUtilities.worldClockAnswer()
        }
        if (q.contains("time kya") || q.contains("time hai")
            || q.contains("baje hain") || q.contains("what time")),
           let place = BrainUtilities.timeZone(forPlace: q) {
            let now = Date()
            let ist = TimeZone(identifier: "Asia/Kolkata")!
            return BrainAnswer(
                text: "\(place.name) me abhi \(BrainUtilities.format(now, in: place.zone)) hai, sir. (India: \(BrainUtilities.format(now, in: ist)) IST)",
                layer: .utility, confidence: 0.99)
        }
        // Currency: "100 dollar kitne rupee", "convert 50 usd to inr"
        if let currency = parseCurrency(question: q) {
            if let result = await BrainUtilities.convertCurrency(
                amount: currency.amount, from: currency.from, to: currency.to) {
                return BrainAnswer(
                    text: result.summary, layer: result.live ? .live : .utility,
                    citations: result.live ? [BrainCitation(
                        title: "ECB reference rates via Frankfurter",
                        source: "Frankfurter / ECB",
                        urlString: "https://api.frankfurter.app",
                        publishedAt: nil, retrievedAt: Date())] : [],
                    staleWarning: result.live ? nil
                        : "Offline approximate rate hai — exact ke liye internet par live rate check kijiye.",
                    confidence: result.live ? 0.9 : 0.4)
            }
        }
        // Units: "5 km in miles", "100 fahrenheit to celsius"
        if let unit = parseUnit(question: q),
           let converted = BrainUtilities.convertUnit(
               value: unit.value, from: unit.from, to: unit.to) {
            return BrainAnswer(
                text: "\(BrainUtilities.number(unit.value)) \(converted.from) = \(BrainUtilities.number(converted.value)) \(converted.to), sir.",
                layer: .utility, confidence: 0.99)
        }
        return nil
    }

    private func parseCurrency(question q: String)
        -> (amount: Double, from: String, to: String)? {
        let codes: [String: String] = [
            "dollar": "USD", "usd": "USD", "euro": "EUR", "eur": "EUR",
            "pound": "GBP", "gbp": "GBP", "dirham": "AED", "aed": "AED",
            "rupee": "INR", "rupees": "INR", "rupaye": "INR", "inr": "INR",
            "yen": "JPY", "jpy": "JPY", "aud": "AUD", "cad": "CAD",
            "sgd": "SGD", "franc": "CHF", "yuan": "CNY"
        ]
        guard q.contains("kitne") || q.contains("convert") || q.contains("rate")
            || q.contains(" in ") || q.contains(" to ") else { return nil }
        let amount = firstNumber(in: q) ?? 1
        var found: [String] = []
        for token in q.components(separatedBy: CharacterSet.alphanumerics.inverted) {
            if let code = codes[token], !found.contains(code) {
                found.append(code)
            }
        }
        // "dollar kitne rupee" -> USD->INR; single code defaults to INR pair.
        if found.count >= 2 { return (amount, found[0], found[1]) }
        if found.count == 1, found[0] != "INR" { return (amount, found[0], "INR") }
        return nil
    }

    private func parseUnit(question q: String)
        -> (value: Double, from: String, to: String)? {
        let units = ["km", "mile", "miles", "metre", "meter", "cm", "mm",
                     "foot", "feet", "ft", "inch", "inches", "yard",
                     "kg", "gram", "lb", "lbs", "pound", "pounds",
                     "ounce", "oz", "litre", "liter", "ml", "gallon",
                     "gallons", "mph", "celsius", "fahrenheit", "kelvin",
                     "acre", "hectare", "sqft"]
        guard let value = firstNumber(in: q) else { return nil }
        var found: [String] = []
        for token in q.components(separatedBy: CharacterSet.alphanumerics.inverted) {
            if units.contains(token), !found.contains(token) {
                found.append(token)
            }
        }
        guard found.count >= 2 else { return nil }
        return (value, found[0], found[1])
    }

    private func firstNumber(in text: String) -> Double? {
        guard let regex = try? NSRegularExpression(
            pattern: #"(\d+(?:\.\d+)?)"#),
              let match = regex.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Double(text[range])
    }

    // MARK: Weather

    private func weatherAnswer(question: String) async -> BrainAnswer {
        let q = question.lowercased()
        let place = q.contains("mumbai")
            ? LiveKnowledgeService.mumbai
            : LiveKnowledgeService.ulhasnagar
        guard let report = await live.weather(place: place) else {
            let hindi = Self.isHinglish(question)
            return BrainAnswer(
                text: hindi
                    ? "Sir, \(place.name) ka mausam abhi fetch nahi ho paya. Internet check karke dobara puchiye — main purana mausam live bolke nahi dunga."
                    : "Sir, I could not fetch the weather for \(place.name) just now. Please check the internet and ask again — I will not pass off old weather as live.",
                layer: .live, offerMuse: false)
        }
        return BrainAnswer(
            text: report.summary(hindi: Self.isHinglish(question)), layer: .live,
            citations: [BrainCitation(
                title: "\(place.name) weather", source: "Open-Meteo",
                urlString: "https://open-meteo.com",
                publishedAt: report.observedAt, retrievedAt: report.retrievedAt)],
            confidence: 0.9)
    }

    // MARK: Live / cross-checked answers

    private func liveAnswer(question: String, expert: ExpertMode) async -> BrainAnswer {
        if let utility = await utilityAnswer(question: question) { return utility }
        let q = question.lowercased()
        let hindi = Self.isHinglish(question)
        if let topic = Self.searchTopic(from: question) {
            return await searchAnswer(topic: topic, question: question,
                                      hindi: hindi)
        }
        if q.contains("khabar") || q.contains("news") || q.contains("headlines") {
            return await live.newsBriefing(categories: categories(for: q),
                                           hindi: hindi)
        }
        if q.contains("trending") { return await live.trendingTopics(hindi: hindi) }
        if q.contains("mausam") || q.contains("weather") {
            return await weatherAnswer(question: question)
        }
        return await crossCheckedAnswer(question: question, expert: expert)
    }

    /// v0.9.5: extract a search topic from random-search phrasing.
    /// "fetch the latest news on the movie King" -> "the movie King";
    /// "search Shah Rukh Khan" -> "Shah Rukh Khan";
    /// "King film ke baare me batao" -> "King film".
    /// Generic news ("aaj ki khabrein") returns nil -> briefing.
    static func searchTopic(from raw: String) -> String? {
        let q = raw.lowercased()
        let markers = ["latest news on ", "latest news about ",
                       "news on ", "news about ", "khabar batao ",
                       "ke baare me batao", "ke bare me batao",
                       "ke baare mein batao", "about batao",
                       "search karo ", "search kar ", "search for ",
                       "search ", "google karo ", "google kar ",
                       "google ", "look up ", "lookup ",
                       "find out about ", "find out ",
                       "fetch karo ", "fetch kar ", "fetch ",
                       "dhundho ", "dhundo ", "dhoondho ",
                       "pata karo ", "pata kar "]
        for marker in markers {
            if marker.hasPrefix("ke baare") || marker.hasPrefix("ke bare")
                || marker == "about batao" {
                if let range = q.range(of: marker) {
                    let topic = String(raw[..<range.lowerBound])
                        .trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?"))
                    if topic.split(separator: " ").count >= 1, !topic.isEmpty {
                        return topic
                    }
                }
                continue
            }
            if let range = q.range(of: marker) {
                var topic = String(raw[range.upperBound...])
                    .trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?"))
                for suffix in [" ke baare me", " ke bare me", " batao",
                               " please", " kar do", " karo"] {
                    if topic.lowercased().hasSuffix(suffix) {
                        topic = String(topic.dropLast(suffix.count))
                            .trimmingCharacters(in: .whitespaces)
                    }
                }
                // Strip leading filler so "fetch the latest news on
                // the movie King" (fetch matched first) still lands
                // on the topic, and generic news stays generic.
                let lowerTopic = topic.lowercased()
                if lowerTopic.hasPrefix("the latest news on ")
                    || lowerTopic.hasPrefix("latest news on ")
                    || lowerTopic.hasPrefix("the news on ")
                    || lowerTopic.hasPrefix("news on ") {
                    if let inner = searchTopic(from: topic) { return inner }
                }
                let generic: Set<String> = ["news", "khabrein", "khabar",
                    "headlines", "the news", "latest news", "aaj ki khabrein"]
                if !topic.isEmpty, !generic.contains(lowerTopic) {
                    return topic
                }
            }
        }
        return nil
    }

    /// v0.9.5: Jarvis searches ITSELF (web + Wikipedia + RSS) and
    /// reports on the HUD. Never tells Jay to open Chrome first.
    func searchAnswer(topic: String, question: String,
                      hindi: Bool) async -> BrainAnswer {
        let wantsNews = question.lowercased().contains("news")
            || question.lowercased().contains("khabar")
            || question.lowercased().contains("latest")
        let query = wantsNews ? "\(topic) latest news" : topic
        return await crossCheckedAnswer(
            question: question, expert: .newsAnalyst,
            hindi: hindi, searchQuery: query)
    }

    /// Multi-source cross-check for important/current questions:
    /// Wikipedia + DuckDuckGo + matching RSS headlines, independent
    /// domains counted, confidence computed from that — then the
    /// local model synthesises WITH citations if available, else an
    /// honest extractive digest. Disagreement/thin sourcing lowers
    /// confidence and triggers the Muse offer via the quality gate.
    func crossCheckedAnswer(question: String, expert: ExpertMode, hindi: Bool? = nil, searchQuery: String? = nil) async -> BrainAnswer {
        let hindi = hindi ?? Self.isHinglish(question)
        let query = searchQuery ?? question
        async let wikiTask = live.wikipediaSummary(query: query)
        async let webTask = live.webSearch(query: query)
        async let newsTask = live.fetchNews(
            categories: [.india, .world, .us, .uk, .entertainment,
                         .bollywood, .cricket, .football, .techAI,
                         .business, .science],
            limitPerFeed: 8)
        let (wiki, web, news) = await (wikiTask, webTask, newsTask)

        let keywords = Set(query.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 3 })
        let matchingNews = news.items.filter { item in
            let titleWords = Set(item.title.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted))
            return titleWords.intersection(keywords).count >= 2
        }.prefix(5)

        var citations: [BrainCitation] = []
        var sourceBlocks: [String] = []
        var domains = Set<String>()
        if let wiki {
            citations.append(BrainCitation(
                title: wiki.title, source: "Wikipedia (\(wiki.language))",
                urlString: wiki.urlString, publishedAt: nil,
                retrievedAt: wiki.retrievedAt))
            sourceBlocks.append("[\(citations.count)] Wikipedia — \(wiki.title): \(wiki.extract)")
            domains.insert("wikipedia.org")
        }
        for result in web.prefix(4) {
            citations.append(BrainCitation(
                title: result.title, source: result.domain,
                urlString: result.urlString, publishedAt: nil,
                retrievedAt: Date()))
            sourceBlocks.append("[\(citations.count)] \(result.domain) — \(result.title): \(result.snippet)")
            domains.insert(result.domain)
        }
        for item in matchingNews {
            citations.append(item.citation)
            let when = item.publishedAt.map { BrainText.istString($0) } ?? (hindi ? "date nahi di" : "no date given")
            sourceBlocks.append("[\(citations.count)] \(item.source) (\(when)) — \(item.title). \(item.summary)")
            domains.insert(item.source)
        }

        guard !citations.isEmpty else {
            return BrainAnswer(
                text: hindi
                    ? "Sir, is topic par live sources se kuch verify nahi ho paya — Wikipedia, web search, headlines, teeno khaali aaye. Main guess nahi karunga."
                    : "Sir, I could not verify anything on this topic from live sources — Wikipedia, web search and headlines all came back empty. I will not guess.",
                layer: .live, confidence: 0.15, offerMuse: true,
                offerReason: "No live source could verify this.")
        }

        let newest = citations.compactMap(\.publishedAt).max()
        let confidence = LiveKnowledgeService.confidence(
            sourceCount: domains.count, newest: newest,
            fromCache: news.fromCache && !matchingNews.isEmpty)
        let stale = (news.fromCache && !matchingNews.isEmpty)
            ? (hindi ? "Headlines cached hain (\(BrainText.istString(news.fetchedAt))) — baaki sources abhi fetch hue hain."
                     : "Headlines are cached (\(BrainText.istString(news.fetchedAt))) — the other sources were fetched just now.")
            : nil

        // Prefer local synthesis over the gathered sources.
        local.refreshStatus()
        if local.status == .running || local.status == .ready {
            let context = sourceBlocks.joined(separator: "\n")
            let synthesised = await localAnswer(
                question: question, expert: expert,
                liveContext: context, citations: citations, hindi: hindi)
            if synthesised.layer == .localLLM {
                var answer = synthesised
                answer.layer = .live   // facts are live; model only wrote it up
                answer.citations = citations
                answer.confidence = confidence
                answer.staleWarning = stale
                return answer
            }
        }
        // Extractive digest — no model, no invention.
        var lines = [hindi
            ? "Sir, sources cross-check karke ye mila (\(domains.count) independent sources):"
            : "Sir, here is what cross-checking the sources found (\(domains.count) independent sources):"]
        for block in sourceBlocks { lines.append("• \(block)") }
        lines.append(hindi
            ? "Local brain available nahi hai, isliye ye raw source digest hai."
            : "The local brain is not available, so this is a raw source digest.")
        return BrainAnswer(text: lines.joined(separator: "\n"),
                           layer: .live, citations: citations,
                           staleWarning: stale, confidence: confidence,
                           offerMuse: confidence < 0.6,
                           offerReason: confidence < 0.6
                               ? (hindi ? "Sources patle hain — Muse se gehra jawab milega."
                                        : "Sources are thin — Muse would give a deeper answer.")
                               : nil)
    }

    // MARK: Local answers

    /// Streams into a placeholder message when called from ask();
    /// falls back to an honest not-installed message (never a fake
    /// reply) with the Muse offer attached.
    func localAnswer(question: String, expert: ExpertMode,
                     liveContext: String?,
                     citations: [BrainCitation],
                     hindi: Bool? = nil) async -> BrainAnswer {
        let system = BrainPersona.systemPrompt(
            expert: expert, intensity: intensity,
            styleProfile: styleProfile, liveContext: liveContext,
            hindi: hindi ?? Self.isHinglish(question))
        var turns = [BrainChatTurn(role: "system", content: system)]
        // Recent conversation for continuity, capped. ask() has
        // already appended the current question — do not send it twice.
        var history = Array(messages.suffix(6))
        if let last = history.last, last.role == .user, last.text == question {
            history.removeLast()
        }
        for message in history {
            turns.append(BrainChatTurn(
                role: message.role == .user ? "user" : "assistant",
                content: String(message.text.prefix(1500))))
        }
        turns.append(BrainChatTurn(role: "user", content: question))

        let temperature = (expert == .writer || expert == .datingCoach) ? 0.85 : 0.6
        do {
            var collected = ""
            let placeholder = BrainMessage(role: .assistant, text: "…",
                                           question: question)
            messages.append(placeholder)
            do {
                for try await delta in local.chatStream(
                    turns: turns, temperature: temperature) {
                    collected += delta
                    if let index = messages.firstIndex(where: { $0.id == placeholder.id }) {
                        messages[index].text = collected
                    }
                }
            } catch {
                messages.removeAll { $0.id == placeholder.id }
                throw error
            }
            messages.removeAll { $0.id == placeholder.id }
            let text = collected.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw LocalLLMError.emptyReply }
            return BrainAnswer(text: text, layer: .localLLM,
                               citations: citations)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            return BrainAnswer(
                text: message + "\n\nChaahein to yehi sawal Muse ko context ke saath bhej dun — neeche \"Muse ko bhejo\" dabaiye. Ya Setup Centre se \(local.selectedModel.displayName) download kar lijiye, phir main offline bhi jawab dunga.",
                layer: .localLLM, offerMuse: true,
                offerReason: "Local brain unavailable: \(local.status.label)")
        }
    }

    /// Comparison / decision format: options, pros/cons, one clear
    /// recommendation. Uses local model when present; otherwise an
    /// honest skeleton + Muse offer (never invented pros/cons).
    func compareOptions(question: String, options: [String]) async -> BrainAnswer {
        let expert = pinnedExpert ?? .business
        let prompt = """
        \(question)
        Options: \(options.joined(separator: ", "))
        Format exactly: har option ke liye "Option — Pros: … Cons: … Cost/Risk: …", phir "MERI RECOMMENDATION: …" ek saaf chunav ke saath aur kyun, phir "Galat sabit hone ki shart: …". Numbers jahan ho sakein. Guess ko fact mat bano.
        """
        let answer = await localAnswer(question: prompt, expert: expert,
                                       liveContext: nil, citations: [])
        if answer.layer == .localLLM, !answer.offerMuse { return answer }
        var skeleton = "Sir, comparison ka frame taiyaar hai, lekin bharne ke liye ya local model chahiye ya Muse:\n"
        for option in options {
            skeleton += "\n\(option)\n  Pros: ?\n  Cons: ?\n  Cost/Risk: ?"
        }
        skeleton += "\n\nMERI RECOMMENDATION: (Muse route se bhara jayega — main khaali khaane me guess nahi bharunga.)"
        return BrainAnswer(text: skeleton, layer: .utility,
                           confidence: 0.2, offerMuse: true,
                           offerReason: "Comparison needs the local model or Muse.")
    }

    // MARK: Muse handoff

    func buildContextPack(question: String, expert: ExpertMode,
                          reason: String,
                          localDraft: String? = nil,
                          citations: [BrainCitation] = []) -> MuseContextPack {
        MuseContextPack(
            question: question, expertMode: expert, intensity: intensity,
            styleProfile: styleProfile,
            recentConversation: messages.suffix(6).map {
                ($0.role == .user ? "Jay: " : "Jarvis: ")
                    + String($0.text.prefix(600))
            },
            liveSources: citations, localDraft: localDraft, reason: reason)
    }

    /// Hands the pack to Muse via the injected closure, else the
    /// notification the coordinator observes. The returned answer is
    /// honest that Muse has not answered yet — Jay presses Enter
    /// unless he enabled auto-send in Settings (existing behaviour).
    @discardableResult
    func handoffToMuse(question: String, expert: ExpertMode,
                        reason: String,
                        localDraft: String? = nil,
                        citations: [BrainCitation] = []) -> BrainAnswer {
        let pack = buildContextPack(question: question, expert: expert,
                                    reason: reason, localDraft: localDraft,
                                    citations: citations)
        if let museHandoff {
            museHandoff(pack.renderedText)
        } else {
            NotificationCenter.default.post(
                name: .brainMuseHandoffRequested, object: self,
                userInfo: ["text": pack.renderedText, "question": question])
        }
        AuditLog.append("BRAIN Muse handoff reason=\(reason)")
        return BrainAnswer(
            text: "Sir, sawal Muse ko context pack ke saath bhej diya hai (\(reason)). Muse khulega aur text type ho jayega — ready ho to Enter daba dijiyega. Muse ka jawab wahi milega; main use apna jawab bolke nahi dunga.",
            layer: .muse, citations: citations)
    }

    /// UI button: escalate an existing assistant message to Muse.
    func escalateToMuse(message: BrainMessage) {
        guard let question = message.question else { return }
        let expert = message.answer?.expertMode ?? .general
        let answer = handoffToMuse(
            question: question, expert: expert,
            reason: message.answer?.offerReason ?? "Jay ne Muse route chuna",
            localDraft: message.answer?.layer == .localLLM ? message.text : nil,
            citations: message.answer?.citations ?? [])
        messages.append(BrainMessage(role: .assistant, text: answer.text,
                                     answer: answer, question: question))
    }


    // MARK: v0.9.7 literally-everything knowledge

    /// Domains Jay named: AI progressions, space/astronomy, earth,
    /// riots/news, business launches/inventions, medical/first aid.
    /// Basic answer immediately; latest/advanced via self-search.
    static func isKnowledgeDomain(_ raw: String) -> Bool {
        let q = raw.lowercased()
        let markers = ["ai me kya", "ai mein kya", "ai progression",
            "ai progress", "artificial intelligence", "space me",
            "space mein", "astronomy", "astronomical", "astrology",
            "grah", "planet", "nasa", "isro", "rocket", "chand",
            "moon mission", "earth par", "dharti", "riot", "danga",
            "protest", "business launch", "naya business",
            "invent", "invention", "startup", "symptom", "lakshan",
            "bukhar", "fever", "dard", "pain", "cut lag", "kat gaya",
            "knife", "chaku", "jal gaya", "burn", "first aid",
            "doctor", "bimari", "beemar", "sardi", "khansi",
            "headache", "sar dard", "pet dard", "ulti", "vomit",
            "implement kiya", "implemented", "aur kya kar sakte",
            "what else can we", "doable",
            // v0.9.8 literally every domain
            "finance", "banking", "bank account", "stock market",
            "share market", "mutual fund", " sip ", "sip kya", "sip me", "nifty", "sensex",
            "shares", "investment", "invest kar", "paisa invest",
            " ngo ", "ngo kya", "ngo kaise", "social sector", "charity", "samaj seva",
            "engineering", "technology", "conspiracy", "multiverse",
            "universe", "brahmand", "sun sign", "moon sign", "rashi",
            "kundli", "horoscope", "numerology", "ank jyotish",
            "jyotish", "random baat", "random discussion",
            "random shit", "flat earth", "illuminati", "area 51",
            "bermuda triangle", "moon landing"]
        return markers.contains { q.contains($0) }
    }

    func knowledgeAnswer(question: String, hindi: Bool) async -> BrainAnswer {
        let q = question.lowercased()
        // Implemented / roadmap: honest deterministic answer.
        if q.contains("implement kiya") || q.contains("implemented")
            || q.contains("aur kya kar sakte") || q.contains("what else can we")
            || q.contains("doable") {
            return BrainAnswer(text: hindi ? Self.roadmapHI : Self.roadmapEN,
                               layer: .utility, confidence: 0.95)
        }
        // Medical / first aid: immediate safe guidance, no search delay.
        if let medical = Self.medicalAnswer(q: q, hindi: hindi) {
            return medical
        }
        // v0.9.8 every-domain basics: immediate deterministic
        // answer, honest labels; latest/advanced self-search.
        if let domain = await Self.domainBasicsAnswer(
            q: q, question: question, hindi: hindi, engine: self) {
            return domain
        }
        // AI progression advisor: latest via search + integration advice.
        if q.contains("ai") && (q.contains("progression") || q.contains("progress")
            || q.contains("naya") || q.contains("new") || q.contains("useful")
            || q.contains("integrate") || q.contains("beneficial")) {
            var answer = await searchAnswer(
                topic: "latest AI developments useful for creators",
                question: question, hindi: hindi)
            answer.text += hindi
                ? "\n\nHamare liye matlab, sir: jo cheez voice quality, Hinglish samajh, video edit speed ya script quality badhaye wahi Jarvis me integrate karne layak hai. Naya model tabhi jab free ho, Mac par smooth chale, aur purana kaam tode nahi. Koi ek progression chuno to main integration plan bana dunga — fayda, risk aur test ke saath."
                : "\n\nWhat it means for us, sir: only what improves voice quality, Hinglish understanding, edit speed or script quality is worth integrating into Jarvis. A new model only if it is free, runs smoothly on your Mac, and breaks nothing existing. Pick one progression and I will make an integration plan — benefit, risk and test included."
            return answer
        }
        // Domain latest/basic: tailored search query, sources cited.
        let topic: String
        if q.contains("space") || q.contains("nasa") || q.contains("isro")
            || q.contains("astronomy") || q.contains("grah") || q.contains("planet") {
            topic = "space astronomy latest developments"
        } else if q.contains("riot") || q.contains("danga") || q.contains("protest") {
            topic = "riots protests latest news world India"
        } else if q.contains("business") || q.contains("startup")
            || q.contains("invent") {
            topic = "business launches inventions latest news"
        } else if q.contains("earth") || q.contains("dharti") {
            topic = "earth environment latest news"
        } else if q.contains(" ngo ") || q.contains("ngo kya") || q.contains("social sector")
            || q.contains("charity") {
            topic = "NGO social sector India latest developments"
        } else if q.contains("engineering") {
            topic = "engineering latest developments explained"
        } else if q.contains("technology") || q.contains("tech") {
            topic = "technology latest developments explained"
        } else if q.contains("finance") || q.contains("banking")
            || q.contains("stock") || q.contains("mutual fund") {
            topic = "finance banking stock market mutual funds India latest"
        } else {
            topic = question
        }
        return await searchAnswer(topic: topic, question: question, hindi: hindi)
    }

    static let roadmapHI = """
    Sir, ab tak implement hai: wake-session voice, stop/mute/pause-continue, ek constant voice, language match, random search khud karke, news/weather, general knowledge self-search ke saath, teaching ek-topic 5-sawaal gate ke saath, training modules, Mac control apps kholna-band karna sleep/lock, fuzzy file finder, edit/photo delegation Final Cut/DaVinci/Photos me, creative discussion, calendar/reminders, health sirf puchne par.
    Aur doable hai: behtar Hindi voice model jab free mile, voiceprint enforcement, simulator bridge gehra, iPhone companion, website/WordPress help, proactive useful AI updates briefing me.
    Not doable honestly: Muse ke tokens app me plug karna, pre-login unlock, paid cheez free bolna, doctor ki jagah diagnosis, bina permission kuch bhejna/delete karna.
    Meri salah: pehle voice basics perfect, phir voiceprint, phir simulator bridge.
    """
    static let roadmapEN = """
    Sir, implemented so far: wake-session voice, stop/mute/pause-continue, one constant voice, language match, self-search on any topic, news/weather, general knowledge with sources, one-topic teaching with a 5-question gate, training modules, Mac control including closing apps and sleep/lock, fuzzy file finder, edit/photo delegation to Final Cut/DaVinci/Photos, creative discussion, calendar/reminders, health only when asked.
    Still doable: a better Hindi voice model when a free one fits, voiceprint enforcement, a deeper simulator bridge, an iPhone companion, website/WordPress help, proactive useful AI updates in the briefing.
    Honestly not doable: plugging Muse tokens into the app, pre-login unlock, calling paid things free, replacing a doctor's diagnosis, sending or deleting anything without permission.
    My advice: voice basics perfect first, then voiceprint, then the simulator bridge.
    """

    /// Safe medical/first-aid guidance. Never a definitive
    /// diagnosis; red flags urge doctor/emergency immediately.
    static func medicalAnswer(q: String, hindi: Bool) -> BrainAnswer? {
        let emergency = ["chest pain", "seene me dard", "saans nahi",
            "breathing difficulty", "behosh", "unconscious", "khoon band nahi",
            "bleeding not stopping", "stroke", "paralysis", "seizure",
            "daura", "suicide", "khud ko maar"]
        if emergency.contains(where: { q.contains($0) }) {
            return BrainAnswer(text: hindi
                ? "Sir, ye serious ho sakta hai — abhi turant emergency number 112 par call karo ya sabse paas ke hospital jao. Main diagnosis nahi de sakta aur wait karna risk hai. Kisi ko saath rakho, akele drive mat karo."
                : "Sir, this could be serious — call emergency 112 right now or go to the nearest hospital. I cannot diagnose, and waiting is a risk. Keep someone with you and do not drive yourself.",
                layer: .utility, confidence: 0.9)
        }
        if q.contains("cut") || q.contains("kat gaya") || q.contains("knife")
            || q.contains("chaku") {
            return BrainAnswer(text: hindi
                ? "Sir, chhota cut hai to: saaf paani se dho lo, saaf kapde/gauze se 10-15 minute dabakar rakho khoon rokne ke liye, phir antiseptic aur bandage. Doctor ke paas jao agar khoon 15 minute me na ruke, cut gehra/khula ho, ungli hilane me dikkat ho, ya tetanus ka teeka 5 saal se purana ho. Ye first aid hai, diagnosis nahi."
                : "Sir, for a small cut: rinse with clean water, press a clean cloth or gauze for 10-15 minutes to stop bleeding, then antiseptic and a bandage. See a doctor if bleeding does not stop in 15 minutes, the cut is deep or gaping, finger movement is affected, or your tetanus shot is over 5 years old. This is first aid, not a diagnosis.",
                layer: .utility, confidence: 0.85)
        }
        if q.contains("jal gaya") || q.contains("burn") {
            return BrainAnswer(text: hindi
                ? "Sir, jale hue hisse ko 10-20 minute thande behte paani ke neeche rakho, barf ya toothpaste mat lagao, saaf kapde se dhako. Doctor ke paas jao agar chhaale bade hon, chehra/haath/jod jala ho, ya dard zyada ho. Ye first aid hai, diagnosis nahi."
                : "Sir, cool the burn under running water for 10-20 minutes, no ice or toothpaste, cover with a clean cloth. See a doctor if blisters are large, face/hands/joints are burnt, or pain is severe. This is first aid, not a diagnosis.",
                layer: .utility, confidence: 0.85)
        }
        let symptoms = ["symptom", "lakshan", "bukhar", "fever", "dard",
            "pain", "sardi", "khansi", "headache", "sar dard",
            "pet dard", "ulti", "vomit", "bimari", "beemar", "doctor"]
        if symptoms.contains(where: { q.contains($0) }) {
            return BrainAnswer(text: hindi
                ? "Sir, basic idea de sakta hoon, pakka diagnosis nahi — wo doctor hi karega. Aam taur par bukhar/sardi/khansi viral infection se hote hain: aaram, paani zyada, bukhar ki dawa label ke hisaab se. Doctor zaroor dikhao agar bukhar 3 din se zyada rahe, saans me dikkat, seene me dard, lagataar ulti, ya kamzori badhe. Apne exact symptoms batao to main seriousness ka basic andaza aur red flags bata dunga."
                : "Sir, I can give a basic idea, not a definite diagnosis — only a doctor can do that. Fever, cold and cough are commonly viral: rest, fluids, fever medicine as per the label. Definitely see a doctor if fever lasts over 3 days, or there is breathing difficulty, chest pain, repeated vomiting, or growing weakness. Tell me your exact symptoms and I will outline likely seriousness and red flags.",
                layer: .utility, confidence: 0.7)
        }
        return nil
    }


    // MARK: v0.9.8 every-domain basics + random discussion

    /// Deterministic basic answers for the domains Jay named, with
    /// honest labels. Returns nil for topics that should go to
    /// self-search (latest rates/prices/news, NGO/engineering/tech
    /// developments) — knowledgeAnswer handles those with sources.
    static func domainBasicsAnswer(q: String, question: String,
                                   hindi: Bool,
                                   engine: BrainEngine) async -> BrainAnswer? {
        let latest = ["latest", "aaj", "today", "abhi", "current",
                      "rate", "price", "bhav", "news", "khabar"]
            .contains { q.contains($0) }
        // Conspiracy: claims vs evidence, labelled unverified.
        if q.contains("conspiracy") || q.contains("flat earth")
            || q.contains("illuminati") || q.contains("area 51")
            || q.contains("bermuda") || q.contains("moon landing") {
            if latest {
                var answer = await engine.searchAnswer(
                    topic: question, question: question, hindi: hindi)
                answer.text += hindi
                    ? "\n\nLabel saaf hai, sir: ye conspiracy claims hain — unverified. Upar jo evidence mila wahi sach ke paas hai; claim ko fact mat samjho. Discuss karna hai to bolo, maza aayega, bas label yaad rakhenge."
                    : "\n\nClear label, sir: these are conspiracy claims — unverified. The evidence above is what is closest to fact; do not take the claim as fact. Say the word and we will discuss it for fun, label intact."
                return answer
            }
            return BrainAnswer(text: hindi ? Self.conspiracyHI(q)
                                           : Self.conspiracyEN(q),
                               layer: .utility, confidence: 0.8)
        }
        // Universe / multiverse.
        if q.contains("multiverse") || q.contains("universe")
            || q.contains("brahmand") {
            return BrainAnswer(text: hindi ? Self.universeHI
                                           : Self.universeEN,
                               layer: .utility, confidence: 0.85)
        }
        // Astrology / numerology: concepts, belief/entertainment label.
        if q.contains("astrology") || q.contains("jyotish")
            || q.contains("sun sign") || q.contains("moon sign")
            || q.contains("rashi") || q.contains("kundli")
            || q.contains("horoscope") || q.contains("numerology")
            || q.contains("ank jyotish") {
            return BrainAnswer(text: hindi ? Self.astrologyHI(q)
                                           : Self.astrologyEN(q),
                               layer: .utility, confidence: 0.8)
        }
        // Finance / banking / stock / mutual funds: education only.
        let finance = ["finance", "banking", "bank account",
            "stock market", "share market", "mutual fund", " sip ", "sip kya",
            "nifty", "sensex", "shares", "investment", "invest"]
        if finance.contains(where: { q.contains($0) }) {
            if latest {
                var answer = await engine.searchAnswer(
                    topic: "India finance banking stock market mutual funds latest",
                    question: question, hindi: hindi)
                answer.text += hindi
                    ? "\n\nNote, sir: ye jaankari education ke liye hai, personal investment advice nahi. Market me risk hota hai; paisa lagane se pehle apni research ya registered advisor se salah lo."
                    : "\n\nNote, sir: this is education, not personalised investment advice. Markets carry risk; do your own research or consult a registered advisor before investing."
                return answer
            }
            return BrainAnswer(text: hindi ? Self.financeHI(q)
                                           : Self.financeEN(q),
                               layer: .utility, confidence: 0.85)
        }
        return nil
    }

    static func conspiracyHI(_ q: String) -> String {
        if q.contains("flat earth") {
            return "Sir, claim: Dharti flat hai aur agencies sach chhupa rahi hain. Evidence: jahaz ke routes, time zones, taaron ka alag hemispheres me ulta ghoomna, aur khud ke photos — sab gol Dharti se match karte hain. Verdict: claim unverified aur evidence ke khilaf hai. Phir bhi discuss karne me maza hai — bolo, dono side rakh ke baat karte hain, label saaf rahega: theory, fact nahi."
        }
        if q.contains("moon landing") {
            return "Sir, claim: 1969 moon landing studio me shoot hui thi. Evidence: moon rocks jo duniya bhar ke scientists ne test kiye, laser reflectors jo aaj bhi kaam karte hain, aur dusre deshon ki tracking. Verdict: landing asli thi; conspiracy unverified hai. Discuss karna hai to har claim ek-ek karke evidence se tolte hain."
        }
        if q.contains("illuminati") {
            return "Sir, claim: ek secret group duniya control karta hai. Evidence: asal Illuminati 1776 ka ek chhota Bavarian group tha jo band ho gaya; aaj ke daave symbols aur coincidences par tike hain, documents par nahi. Verdict: unverified theory. Maza discussion me hai, bas use fact ka darja nahi denge."
        }
        if q.contains("area 51") {
            return "Sir, claim: Area 51 me aliens chhupaye hain. Evidence: ye ek asli secret military test base hai (U-2, stealth planes yahi test hue); alien bodies ka koi verified saboot nahi mila. Verdict: base asli, alien wala hissa unverified. Bolo to poori kahani kholte hain."
        }
        if q.contains("bermuda") {
            return "Sir, claim: Bermuda Triangle me jahaz/planes gayab hote hain kisi mystery se. Evidence: us area me traffic hi itna zyada hai; gayab hone ki dar duniya ke dusre busy samundron jaisi hi hai, mausam aur human error zyada tar cases samjhate hain. Verdict: mystery unverified. Phir bhi famous cases sunne me maza hai — bolo?"
        }
        return "Sir, conspiracy theories discuss karne ke liye hazir hoon — bas ek rule: claim aur evidence alag-alag rakhenge, unverified ko unverified bolenge. Flat earth, moon landing, Illuminati, Area 51, Bermuda Triangle — kis se shuru karein? Ya tum apni wali theory batao, main evidence wala side rakhunga."
    }

    static func conspiracyEN(_ q: String) -> String {
        if q.contains("flat earth") {
            return "Sir, the claim: Earth is flat and agencies hide it. The evidence: flight routes, time zones, stars rotating oppositely in the two hemispheres, and direct photos — all match a round Earth. Verdict: the claim is unverified and against the evidence. Still fun to discuss — say the word and we will weigh both sides, label intact: theory, not fact."
        }
        if q.contains("moon landing") {
            return "Sir, the claim: the 1969 moon landing was filmed in a studio. The evidence: moon rocks tested by scientists worldwide, laser reflectors still working today, and tracking by other countries. Verdict: the landing was real; the conspiracy is unverified. We can weigh each claim against the evidence one by one if you like."
        }
        if q.contains("illuminati") {
            return "Sir, the claim: a secret group controls the world. The evidence: the real Illuminati was a small Bavarian group from 1776 that disbanded; modern claims rest on symbols and coincidences, not documents. Verdict: unverified theory. Fun to discuss, without granting it the status of fact."
        }
        if q.contains("area 51") {
            return "Sir, the claim: aliens are hidden at Area 51. The evidence: it is a real secret military test base (U-2 and stealth aircraft were tested there); no verified evidence of alien bodies has ever surfaced. Verdict: base real, alien part unverified. Say the word and we will open the full story."
        }
        if q.contains("bermuda") {
            return "Sir, the claim: ships and planes vanish in the Bermuda Triangle by some mystery. The evidence: traffic there is simply very heavy; disappearance rates match other busy seas, and weather plus human error explain most cases. Verdict: mystery unverified. The famous cases are still fun to hear — shall I?"
        }
        return "Sir, I am ready to discuss conspiracy theories — one rule: claims and evidence stay separate, and unverified stays labelled unverified. Flat earth, moon landing, Illuminati, Area 51, Bermuda Triangle — where shall we start? Or give me your theory and I will hold the evidence side."
    }

    static let universeHI = """
    Sir, basic sach ye hai: jo universe hum dekh sakte hain (observable universe) uska diameter lagbhag 93 billion light-years hai, aur umar lagbhag 13.8 billion saal. Poora universe isse kahin bada ho sakta hai, shayad infinite bhi — pakka nahi pata.
    Multiverse ek hypothesis hai: kuch theories kehti hain hamara universe kai universes me se ek hai, har ek ke apne rules. Lekin abhi tak iska koi direct evidence nahi mila — ye science ki frontier wali soch hai, proven fact nahi.
    Matlab: ek universe pakka hai, baaki abhi kalpana aur maths me hain. Isi pe random discussion karein? Tum batao — agar dusra universe hota, wahan kya alag hota?
    """
    static let universeEN = """
    Sir, the basic facts: the universe we can see (the observable universe) is about 93 billion light-years across and about 13.8 billion years old. The whole universe may be far bigger, possibly infinite — nobody knows for certain.
    The multiverse is a hypothesis: some theories say our universe is one of many, each with its own rules. There is no direct evidence yet — it is frontier thinking, not proven fact.
    So: one universe is certain, the rest live in maths and imagination for now. Shall we discuss it randomly? Tell me — if another universe existed, what would be different there?
    """

    static func astrologyHI(_ q: String) -> String {
        if q.contains("numerology") || q.contains("ank") {
            return "Sir, numerology me numbers ko meaning diya jata hai — jaise date of birth ke digits jod-jod kar ek single number (life path number) nikalta hai, aur har number ka ek swabhav mana jata hai: 1 leader, 2 shaant, 3 creative, aise hi. Saaf label: ye belief/entertainment hai, science nahi — isse future pakka nahi hota. Apni birth date batao to life path nikal ke mazedaar reading deta hoon, entertainment samajh ke."
        }
        return "Sir, astrology basics: Sun sign wo rashi hai jisme janm ke time Suraj tha (jaise Mesh/Aries, Vrishabh/Taurus) — ye tumhari pehchan aur ego se joda jata hai. Moon sign janm ke time Chandrama ki rashi hai — mann aur emotions se joda jata hai, Vedic astrology me ye khaas important hai. Kundli janm ke exact time aur jagah se banta chart hai jisme saare grah kahan the ye dikhta hai. Saaf label: ye belief/entertainment hai, proven science nahi. Apni birth date, time aur jagah batao to sun/moon sign nikal ke deta hoon."
    }

    static func astrologyEN(_ q: String) -> String {
        if q.contains("numerology") || q.contains("ank") {
            return "Sir, numerology assigns meaning to numbers — for example, adding your birth-date digits down to one number (the life path number), each with a supposed nature: 1 the leader, 2 the calm one, 3 the creative, and so on. Clear label: this is belief and entertainment, not science — it does not fix your future. Give me your birth date and I will work out your life path for a fun reading, taken as entertainment."
        }
        return "Sir, astrology basics: your Sun sign is the zodiac sign the Sun was in at your birth (Aries, Taurus and so on) — linked to identity and ego. Your Moon sign is where the Moon was — linked to mind and emotions, especially important in Vedic astrology. A kundli is the full birth chart from your exact birth time and place, showing where every planet sat. Clear label: belief and entertainment, not proven science. Give me your birth date, time and place and I will work out your Sun and Moon signs."
    }

    static func financeHI(_ q: String) -> String {
        let note = " Note: ye education hai, personal investment advice nahi; market me risk hota hai."
        if q.contains("mutual fund") || q.contains("sip") {
            return "Sir, mutual fund matlab bahut saare logon ka paisa ek jagah jama hokar expert dwara shares/bonds me lagta hai — risk bant jata hai. SIP matlab har mahine fixed chhoti rakam automatically invest hona, taaki market upar-neeche ka average ban jaye. Equity fund zyada return ki ummeed, zyada risk; debt fund shaant, kam return. Lambi muddat aur apna goal dekh ke chuna jata hai." + note
        }
        if q.contains("stock") || q.contains("share") || q.contains("nifty")
            || q.contains("sensex") {
            return "Sir, stock/share matlab kisi company me chhoti hissedari — company badhe to share ki keemat aam taur par badhti hai, ghate to ulta. Nifty 50 badi companies ka index hai, Sensex 30 ka — ye market ka mood dikhate hain. Share kharidna matlab business me partner banna, lottery nahi; company ke numbers aur lambi soch kaam aati hai." + note
        }
        if q.contains("bank") {
            return "Sir, banking basics: savings account paisa surakshit rakhne aur len-den ke liye, FD fixed time ke liye pakka interest, loan matlab bank ka paisa udhaar jiska interest dena padta hai. Credit score tumhari udhaar wapas karne ki reputation hai — achha score matlab sasta loan. UPI/NEFT/IMPS paisa bhejne ke tareeke hain, speed aur limit alag-alag." + note
        }
        return "Sir, finance ka basic matlab hai paisa sambhalna: kamana, bachana, invest karna, risk samajhna. Pehle emergency fund (3-6 mahine ka kharcha), phir bima, phir lambi muddat ke liye investment — yahi aam samajhdari wala order hai. Banking, stock market, mutual fund — jis hisse pe bolo, detail me samjhata hoon." + note
    }

    static func financeEN(_ q: String) -> String {
        let note = " Note: this is education, not personalised investment advice; markets carry risk."
        if q.contains("mutual fund") || q.contains("sip") {
            return "Sir, a mutual fund pools many people's money and an expert invests it in shares or bonds, spreading the risk. An SIP invests a fixed small amount every month automatically, averaging out market ups and downs. Equity funds aim for higher returns with higher risk; debt funds are calmer with lower returns. The choice depends on your goal and time horizon." + note
        }
        if q.contains("stock") || q.contains("share") || q.contains("nifty")
            || q.contains("sensex") {
            return "Sir, a stock or share is a small ownership slice of a company — if the company grows, the share price usually rises, and vice versa. The Nifty tracks 50 large companies, the Sensex 30 — they show the market's mood. Buying shares means partnering in a business, not a lottery; company numbers and a long view matter." + note
        }
        if q.contains("bank") {
            return "Sir, banking basics: a savings account keeps money safe for transactions, an FD locks money for a fixed term at assured interest, and a loan is borrowed bank money you repay with interest. Your credit score is your repayment reputation — a good score means cheaper loans. UPI, NEFT and IMPS are ways to send money, differing in speed and limits." + note
        }
        return "Sir, finance at its core is handling money: earning, saving, investing, and understanding risk. The usual sensible order is an emergency fund first (3-6 months of expenses), then insurance, then long-term investing. Say the word — banking, stock market or mutual funds — and I will explain that part in detail." + note
    }

    /// Random discussion back-and-forth: conversational, claims vs
    /// evidence labelled, always ends with a question back to Jay.
    /// Factual/latest turns self-search first; opinions stay chat.
    func discussionAnswer(topic: String, utterance: String,
                          hindi: Bool, turn: Int) async -> BrainAnswer {
        let q = utterance.lowercased()
        let factual = ["latest", "news", "khabar", "sach kya", "proof",
                       "evidence", "saboot", "verify", "kitna", "kitne",
                       "how many", "how big", "kab hua", "when did"]
        let followUpsHI = [
            "Tumhe isme sabse ajeeb baat kya lagti hai, sir?",
            "Agar ye sach hota, to duniya me kya badal jata?",
            "Tum claim wale side pe ho ya evidence wale, sir?",
            "Isi topic pe aur gehra jayein, ya topic badlein?"
        ]
        let followUpsEN = [
            "What strikes you as the strangest part of this, sir?",
            "If this were true, what would change in the world?",
            "Are you on the claim side or the evidence side, sir?",
            "Shall we go deeper on this topic, or switch topics?"
        ]
        let followUp = (hindi ? followUpsHI : followUpsEN)[turn % 4]
        if factual.contains(where: { q.contains($0) }) {
            var answer = await searchAnswer(
                topic: "\(topic) \(utterance)", question: utterance,
                hindi: hindi)
            answer.text += "\n\n" + followUp
            return answer
        }
        // Local brain conversational turn when available.
        local.refreshStatus()
        if local.status == .running || local.status == .ready {
            let prompt = hindi
                ? "Random discussion chal raha hai, topic: \(topic). Jay ne kaha: \"\(utterance)\". Hinglish me dost ki tarah jawab do, 4-6 lines. Conspiracy/astrology ho to claim aur evidence alag rakho, unverified ko unverified bolo. Aakhir me ek sawaal Jay se poochho."
                : "A random discussion is going on, topic: \(topic). Jay said: \"\(utterance)\". Reply like a friend in English, 4-6 lines. For conspiracy or astrology keep claims and evidence separate and label unverified as unverified. End with one question back to Jay."
            let answer = await localAnswer(
                question: prompt, expert: .general, liveContext: nil,
                citations: [], hindi: hindi)
            if !answer.offerMuse { return answer }
        }
        // Deterministic conversational fallback — never a dead end.
        let openersHI = [
            "Interesting point, sir. Meri taraf se itna pakka hai: jo evidence se sabit hai wahi fact hai, baaki sochne ka maza hai.",
            "Ha, ye wala angle sochne layak hai. Claim apni jagah, evidence apni jagah — dono ko alag rakh ke hi maza aata hai.",
            "Sahi pakde ho, sir. Yahi wo jagah hai jahan kahani aur sach alag hone lagte hain."
        ]
        let openersEN = [
            "Interesting point, sir. From my side this much is certain: what evidence proves is fact, the rest is the fun of thinking.",
            "That angle is worth chewing on. The claim has its place, the evidence has its place — keeping them separate is where the fun is.",
            "You have put your finger on it, sir. This is exactly where the story and the truth start to part ways."
        ]
        let opener = (hindi ? openersHI : openersEN)[turn % 3]
        return BrainAnswer(text: opener + " " + followUp,
                           layer: .utility, confidence: 0.6)
    }

    /// One useful AI/tech line for the daily briefing, or nil when
    /// nothing relevant — proactive, never spam.
    func briefingAIline() async -> String? {
        let result = await live.fetchNews(categories: [.techAI], limitPerFeed: 6)
        let relevant = ["ai", "model", "voice", "video", "edit",
                        "apple", "openai", "google", "meta", "chip"]
        let item = result.items.first { item in
            let title = item.title.lowercased()
            return relevant.contains { title.contains($0) }
        }
        guard let item else { return nil }
        return "AI/tech useful update: \(item.title) — \(item.source). Jarvis ke liye fayda ho to boliye, integration plan bana dunga."
    }

    // MARK: Voice entry (coordinator routes transcripts here)

    /// Returns a spoken summary, or nil if this is not a brain
    /// command. Async because live/local answers take time; the
    /// coordinator speaks the returned text.
    func handleVoiceCommand(_ transcript: String) async -> String? {
        let q = transcript.lowercased()
        let brainMarkers = ["khabrein", "khabar", "news", "mausam",
                            "weather", "trending", "brain se", "search",
                            "google", "fetch", "look up", "ke baare me",
                            "ke bare me", "jarvis socho", "duniya ka time",
                            "world clock"]
        guard brainMarkers.contains(where: { q.contains($0) })
            || q.hasPrefix("brain ") else { return nil }
        let answer = await ask(transcript)
        // Spoken form: first ~600 chars, citations stay on screen.
        return String(answer.text.prefix(600))
    }
}

// MARK: - Brain chat view
//
// Self-contained SwiftUI, HUD palette. Coordinator drops it into a
// HUD mode:  BrainChatView(engine: .shared, accent: theme.primary)
// Accent is cyan in Jarvis theme, red in Ultron theme.

struct BrainChatView: View {
    @ObservedObject var engine: BrainEngine
    @ObservedObject var local: LocalLLMManager
    var accent: Color
    @State private var draft: String = ""
    @FocusState private var inputFocused: Bool

    private let background = Color(red: 0.01, green: 0.05, blue: 0.10)

    @MainActor
    init(engine: BrainEngine? = nil,
         accent: Color = Color(red: 0.20, green: 0.85, blue: 1.00)) {
        let resolved = engine ?? .shared
        _engine = ObservedObject(wrappedValue: resolved)
        _local = ObservedObject(wrappedValue: resolved.local)
        self.accent = accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            layerStatusBar
            controls
            conversation
            quickPrompts
            inputBar
            Text("Local = isi Mac par, offline. Live = abhi fetch kiye sources, citations ke saath. Muse = context pack ke saath handoff. Confidence kam ho to Jarvis guess nahi karta — Muse offer karta hai.")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .background(background)
        .foregroundStyle(.white)
        .onAppear { local.refreshStatus() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("BRAIN")
                .font(.system(size: 20, weight: .bold, design: .monospaced))
                .foregroundStyle(accent)
            Text(engine.statusLine)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    private var layerStatusBar: some View {
        HStack(spacing: 8) {
            statusChip(layer: .localLLM, text: local.status.label)
            statusChip(layer: .live, text: engine.live.statusLine)
            statusChip(layer: .muse, text: "Context-pack handoff ready")
            Spacer()
            Picker("Model", selection: $local.selectedModelID) {
                ForEach(BrainCatalog.models) { model in
                    Text(model.displayName).tag(model.id)
                }
            }
            .labelsHidden()
            .frame(width: 260)
            if local.status == .running {
                Button("Local band karo") { local.stop() }
                    .buttonStyle(.bordered).tint(accent)
            } else if local.status == .ready {
                Button("Local start karo") {
                    Task { try? await local.ensureRunning() }
                }
                .buttonStyle(.bordered).tint(accent)
            }
        }
        .font(.system(size: 11))
    }

    private func statusChip(layer: BrainLayer, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: layer.icon)
            Text(layer.badge).fontWeight(.bold)
            Text(text).lineLimit(1)
        }
        .font(.system(size: 10, design: .monospaced))
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(accent.opacity(0.10))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .stroke(accent.opacity(0.35), lineWidth: 1))
        .cornerRadius(6)
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Picker("Layer", selection: $engine.routePreference) {
                ForEach(BrainRoutePreference.allCases, id: \.self) { route in
                    Text(route.label).tag(route)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 280)

            Menu {
                Button("Auto (sawal se pehchano)") { engine.pinnedExpert = nil }
                ForEach(ExpertMode.allCases, id: \.self) { mode in
                    Button(mode.label) { engine.pinnedExpert = mode }
                }
            } label: {
                Label(engine.pinnedExpert?.label ?? "Expert: Auto",
                      systemImage: engine.pinnedExpert?.icon ?? "wand.and.stars")
            }
            .frame(width: 170)

            Menu {
                ForEach(ComedyIntensity.allCases, id: \.self) { level in
                    Button(level.label) { engine.intensity = level }
                }
            } label: {
                Label("Comedy: \(engine.intensity.label)",
                      systemImage: "theatermasks")
            }
            .frame(width: 190)
            Spacer()
        }
        .font(.system(size: 12))
        .tint(accent)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if engine.messages.isEmpty {
                        Text("Sir, kuch bhi puchiye — khabrein, mausam, script, dating, paisa, duniya bhar ki baatein. Jawab kis layer se aaya, badge bata dega.")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.7))
                            .padding(.vertical, 24)
                    }
                    ForEach(engine.messages) { message in
                        messageBubble(message).id(message.id)
                    }
                    if engine.isThinking {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Soch raha hoon, sir…")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            .onChange(of: engine.messages.count) { _, _ in
                if let last = engine.messages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(accent.opacity(0.04))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .stroke(accent.opacity(0.25), lineWidth: 1))
        .cornerRadius(10)
    }

    @ViewBuilder
    private func messageBubble(_ message: BrainMessage) -> some View {
        HStack(alignment: .top) {
            if message.role == .user { Spacer(minLength: 60) }
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(message.role == .user ? "JAY" : "JARVIS")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(message.role == .user
                            ? Color(red: 0.55, green: 0.95, blue: 0.6)
                            : accent)
                    if let answer = message.answer {
                        badge(for: answer.layer)
                        if answer.expertMode != .general {
                            Text(answer.expertMode.label.uppercased())
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        Text(BrainText.istString(answer.generatedAt))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
                Text(message.text)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.92))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                if let answer = message.answer {
                    if let stale = answer.staleWarning {
                        Label(stale, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(red: 1.0, green: 0.8, blue: 0.25))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let label = answer.confidenceLabel,
                       let confidence = answer.confidence {
                        HStack(spacing: 8) {
                            ProgressView(value: confidence)
                                .frame(width: 110)
                                .tint(confidence >= 0.6 ? accent
                                      : Color(red: 1.0, green: 0.62, blue: 0.05))
                            Text(label)
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    }
                    if !answer.citations.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("SOURCES")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(accent.opacity(0.85))
                            ForEach(Array(answer.citations.enumerated()),
                                    id: \.element.id) { index, citation in
                                HStack(alignment: .top, spacing: 5) {
                                    Text("[\(index + 1)]")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.55))
                                    if let url = citation.url {
                                        Link(citationLine(citation), destination: url)
                                            .font(.system(size: 11))
                                    } else {
                                        Text(citationLine(citation))
                                            .font(.system(size: 11))
                                            .foregroundStyle(.white.opacity(0.75))
                                    }
                                }
                            }
                        }
                    }
                    if let disclaimer = answer.disclaimer {
                        Text(disclaimer)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if answer.offerMuse {
                        VStack(alignment: .leading, spacing: 5) {
                            if let reason = answer.offerReason {
                                Text(reason)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Button {
                                engine.escalateToMuse(message: message)
                            } label: {
                                Label("Muse ko bhejo (context ke saath)",
                                      systemImage: "sparkles")
                            }
                            .buttonStyle(.bordered)
                            .tint(accent)
                            .font(.system(size: 12, weight: .semibold))
                        }
                    }
                }
            }
            .padding(11)
            .background(message.role == .user
                        ? Color.white.opacity(0.07)
                        : accent.opacity(0.07))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(accent.opacity(message.role == .user ? 0.15 : 0.32),
                        lineWidth: 1))
            .cornerRadius(10)
            if message.role == .assistant { Spacer(minLength: 40) }
        }
        .padding(.horizontal, 10)
    }

    private func badge(for layer: BrainLayer) -> some View {
        HStack(spacing: 4) {
            Image(systemName: layer.icon)
            Text(layer.badge)
        }
        .font(.system(size: 9, weight: .bold, design: .monospaced))
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(accent.opacity(0.18))
        .cornerRadius(4)
        .help(layer.detail)
    }

    private func citationLine(_ citation: BrainCitation) -> String {
        var line = "\(citation.title) — \(citation.source)"
        if let published = citation.publishedAt {
            line += ", \(BrainText.istString(published))"
        }
        return line
    }

    private var quickPrompts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(quickPromptTexts, id: \.self) { prompt in
                    Button(prompt) { send(prompt) }
                        .buttonStyle(.bordered)
                        .tint(accent)
                        .font(.system(size: 11))
                        .disabled(engine.isThinking)
                }
            }
        }
    }

    private var quickPromptTexts: [String] {
        ["Aaj ki khabrein batao",
         "Duniya me trending kya hai?",
         "Ulhasnagar ka mausam batao",
         "World clock dikhao",
         "100 dollar kitne rupee?",
         "Ek raw Hinglish skit ka hook likho"]
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            TextField("Jarvis se kuch bhi puchiye, sir…", text: $draft,
                      axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1...4)
                .focused($inputFocused)
                .onSubmit { send(draft) }
                .padding(10)
                .background(Color.white.opacity(0.06))
                .overlay(RoundedRectangle(cornerRadius: 9)
                    .stroke(accent.opacity(inputFocused ? 0.8 : 0.35),
                            lineWidth: 1))
                .cornerRadius(9)
            Button {
                send(draft)
            } label: {
                Label("Puchho", systemImage: "paperplane.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(engine.isThinking
                      || draft.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !engine.isThinking else { return }
        draft = ""
        Task { await engine.ask(question) }
    }
}
