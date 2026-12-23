// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import SwiftUI
import AppKit

// MARK: - LearningCore
//
// Jay's local learning layer for Jarvis. Honest framing, up front: this is
// structured local memory plus simple pattern counting. It does NOT retrain
// a foundation model, it uses no paid API, and nothing leaves the Mac.
//
// What it learns:
//   - aliases Jay teaches ("mera editor matlab Final Cut Pro")
//   - corrections and feedback ("ye pasand aaya / nahi aaya")
//   - edit-style notes per profile
//   - routines: repeated Jarvis intents at similar times, and repeated
//     intent sequences, mined from Jarvis's OWN command log
//   - optionally, only when Jay turns it on, the name of the frontmost app
//
// What it never captures: keystrokes, passwords, screen or document
// content, window titles, clipboard, or anything typed into other apps.
// Passive front-app observation defaults OFF. Logging of Jarvis's own
// commands defaults ON, with an explicit toggle. Automations are only
// ever *proposed* here; nothing in this file runs an action, and an
// approved proposal still needs the integration layer (and Jay's yes at
// run time for anything consequential) before anything happens.
//
// Storage: structured JSON under
//   ~/Library/Application Support/JarvisMac/learning/
//     memory.json       memories + aliases + toggles
//     command-log.json  Jarvis's own commands, capped and aged out
//     proposals.json    automation proposals + dismissed signatures
// Everything is inspectable in the dashboard, forgettable per item,
// exportable as JSON, and deletable in one tap.

// MARK: - Memory types

struct MemoryItem: Identifiable, Codable {
    enum Kind: String, Codable, CaseIterable {
        case preference
        case alias
        case routine
        case feedback
        case editStyleNote
    }

    var id: UUID
    var kind: Kind
    var title: String
    var detail: String
    /// 0.0 ... 1.0. Rises with repetition; shown honestly as a bar,
    /// never presented as certainty.
    var confidence: Double
    var createdAt: Date
    var lastSeenAt: Date
    var count: Int

    init(id: UUID = UUID(),
         kind: Kind,
         title: String,
         detail: String,
         confidence: Double,
         createdAt: Date = Date(),
         lastSeenAt: Date = Date(),
         count: Int = 1) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.confidence = min(1.0, max(0.0, confidence))
        self.createdAt = createdAt
        self.lastSeenAt = lastSeenAt
        self.count = count
    }
}

struct AutomationProposal: Identifiable, Codable {
    var id: UUID
    var title: String
    var detail: String
    var triggerDescription: String
    var actionDescription: String
    var confidence: Double
    /// Approval records Jay's consent to the idea. It does not run
    /// anything by itself; execution belongs to the integration layer.
    var approved: Bool
    var createdAt: Date

    init(id: UUID = UUID(),
         title: String,
         detail: String,
         triggerDescription: String,
         actionDescription: String,
         confidence: Double,
         approved: Bool = false,
         createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.detail = detail
        self.triggerDescription = triggerDescription
        self.actionDescription = actionDescription
        self.confidence = min(1.0, max(0.0, confidence))
        self.approved = approved
        self.createdAt = createdAt
    }
}

// MARK: - On-disk shapes (private; the public surface stays small)

private struct CommandLogEntry: Codable {
    var id: UUID
    var text: String
    var intent: String
    var outcome: String
    var date: Date
}

private struct MemoryFile: Codable {
    var memories: [MemoryItem]
    var aliases: [String: String]
    var observationEnabled: Bool
    var commandLoggingEnabled: Bool
}

private struct ProposalsFile: Codable {
    var proposals: [AutomationProposal]
    /// Signatures of proposals Jay dismissed, so mining never nags
    /// him with the same idea twice.
    var dismissedSignatures: [String]
}

private struct ExportFile: Codable {
    var exportedAt: Date
    var note: String
    var memories: [MemoryItem]
    var aliases: [String: String]
    var proposals: [AutomationProposal]
    var commandLog: [CommandLogEntry]
    var observationEnabled: Bool
    var commandLoggingEnabled: Bool
}

// MARK: - LearningStore

@MainActor
final class LearningStore: ObservableObject {
    static let shared = LearningStore()

    @Published var memories: [MemoryItem] = []
    @Published var proposals: [AutomationProposal] = []
    /// Learned phrase (lowercased) -> what Jay means by it.
    @Published var aliases: [String: String] = [:]
    /// Passive front-app observation. Default OFF; Jay opts in.
    @Published var observationEnabled: Bool = false {
        didSet { if !isLoading { saveMemory() } }
    }
    /// Logging of Jarvis's OWN commands only. Default ON, explicit
    /// toggle in the dashboard; turning it off stops all command
    /// recording immediately.
    @Published var commandLoggingEnabled: Bool = true {
        didSet { if !isLoading { saveMemory() } }
    }
    @Published var statusLine: String = "Learning core ready, sir. Sab kuch local hai."

    /// Command log is capped by count and age so it can never grow
    /// into a surveillance archive.
    private static let commandLogCap = 1000
    private static let commandLogMaxAge: TimeInterval = 90 * 24 * 60 * 60
    /// A pattern needs at least this many occurrences, spread over at
    /// least `patternMinDistinctDays` distinct calendar days, before
    /// Jarvis even suggests an automation. One busy night (however
    /// many repeats) is never a "routine" — that produced nonsense
    /// proposals in v0.5.4.
    private static let patternThreshold = 5
    private static let patternMinDistinctDays = 3
    /// Unapproved proposals expire after this long; if the pattern
    /// still genuinely qualifies it is re-proposed with fresh
    /// evidence, otherwise it disappears instead of nagging forever.
    /// Approved proposals and dismissed signatures are unaffected.
    private static let proposalExpiry: TimeInterval = 14 * 24 * 60 * 60
    /// Adjacent intents count as a sequence only within this gap.
    private static let sequenceWindow: TimeInterval = 30 * 60

    private var commandLog: [CommandLogEntry] = []
    private var dismissedSignatures: Set<String> = []
    private var isLoading = false
    private var lastFrontAppName: String?
    private var lastFrontAppAt: Date?

    private let directoryURL: URL
    private var memoryURL: URL { directoryURL.appendingPathComponent("memory.json") }
    private var commandLogURL: URL { directoryURL.appendingPathComponent("command-log.json") }
    private var proposalsURL: URL { directoryURL.appendingPathComponent("proposals.json") }

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                                in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Application Support", isDirectory: true)
            self.directoryURL = base
                .appendingPathComponent("JarvisMac", isDirectory: true)
                .appendingPathComponent("learning", isDirectory: true)
        }
        load()
    }

    // MARK: Persistence

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directoryURL,
                                                 withIntermediateDirectories: true)
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func write<T: Encodable>(_ value: T, to url: URL) {
        ensureDirectory()
        do {
            let data = try makeEncoder().encode(value)
            try data.write(to: url, options: [.atomic])
        } catch {
            statusLine = "Learning save nahi ho paya, sir: \(error.localizedDescription)"
        }
    }

    private func load() {
        isLoading = true
        defer { isLoading = false }
        ensureDirectory()
        var problems: [String] = []

        if let data = try? Data(contentsOf: memoryURL) {
            if let file = try? makeDecoder().decode(MemoryFile.self, from: data) {
                memories = file.memories
                aliases = file.aliases
                observationEnabled = file.observationEnabled
                commandLoggingEnabled = file.commandLoggingEnabled
            } else {
                problems.append("memory.json padh nahi paya")
            }
        }
        if let data = try? Data(contentsOf: proposalsURL) {
            if let file = try? makeDecoder().decode(ProposalsFile.self, from: data) {
                proposals = file.proposals
                dismissedSignatures = Set(file.dismissedSignatures)
            } else {
                problems.append("proposals.json padh nahi paya")
            }
        }
        if let data = try? Data(contentsOf: commandLogURL) {
            if let entries = try? makeDecoder().decode([CommandLogEntry].self, from: data) {
                commandLog = entries
                pruneCommandLog()
            } else {
                problems.append("command-log.json padh nahi paya")
            }
        }

        // Drop stale / no-longer-qualifying unapproved proposals
        // (e.g. one-night routines proposed under the old 3x rule)
        // before anything is shown.
        pruneUnqualifiedProposals()

        if problems.isEmpty {
            statusLine = memories.isEmpty
                ? "Learning core ready, sir. Abhi kuch seekha nahi — alias ya feedback dijiye."
                : "Learning core ready, sir. \(memories.count) cheezein yaad hain, sab local."
        } else {
            // Corrupt files are left untouched on disk for inspection;
            // Jarvis starts empty rather than crashing or deleting.
            statusLine = "Sir, kuch learning files kharab lagti hain (\(problems.joined(separator: ", "))). Files waisi ki waisi rakhi hain, delete nahi ki."
        }
    }

    private func saveMemory() {
        write(MemoryFile(memories: memories,
                         aliases: aliases,
                         observationEnabled: observationEnabled,
                         commandLoggingEnabled: commandLoggingEnabled),
              to: memoryURL)
    }

    private func saveProposals() {
        write(ProposalsFile(proposals: proposals,
                            dismissedSignatures: Array(dismissedSignatures).sorted()),
              to: proposalsURL)
    }

    private func saveCommandLog() {
        write(commandLog, to: commandLogURL)
    }

    private func pruneCommandLog() {
        let cutoff = Date().addingTimeInterval(-Self.commandLogMaxAge)
        commandLog = commandLog.filter { $0.date >= cutoff }
        if commandLog.count > Self.commandLogCap {
            commandLog.removeFirst(commandLog.count - Self.commandLogCap)
        }
    }

    // MARK: Memory upsert

    /// One memory per (kind, title): repeats bump count, confidence
    /// and lastSeenAt instead of piling up duplicates.
    private func upsertMemory(kind: MemoryItem.Kind,
                              title: String,
                              detail: String,
                              confidence: Double) {
        let now = Date()
        if let index = memories.firstIndex(where: {
            $0.kind == kind && $0.title.caseInsensitiveCompare(title) == .orderedSame
        }) {
            memories[index].detail = detail
            memories[index].count += 1
            memories[index].lastSeenAt = now
            memories[index].confidence = min(0.98,
                                             max(memories[index].confidence, confidence)
                                                 + 0.02)
        } else {
            memories.append(MemoryItem(kind: kind,
                                       title: title,
                                       detail: detail,
                                       confidence: confidence,
                                       createdAt: now,
                                       lastSeenAt: now,
                                       count: 1))
        }
        memories.sort { $0.lastSeenAt > $1.lastSeenAt }
        saveMemory()
    }

    // MARK: Recording Jarvis's own commands

    /// Records one command Jay gave Jarvis. This is the only thing
    /// command logging ever stores: the command text, the routed
    /// intent, the outcome, and the time. No other app content.
    func recordCommand(_ text: String, intent: String, outcome: String) {
        guard commandLoggingEnabled else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        commandLog.append(CommandLogEntry(id: UUID(),
                                          text: trimmed,
                                          intent: intent.trimmingCharacters(in: .whitespaces),
                                          outcome: outcome,
                                          date: Date()))
        pruneCommandLog()
        saveCommandLog()
        let fresh = minePatterns()
        if fresh.isEmpty {
            statusLine = "Command note kar liya, sir. Pattern banta hai to proposal dunga — auto-run kabhi nahi."
        }
    }

    // MARK: Aliases

    /// Replaces learned alias phrases in a command with what Jay means,
    /// e.g. "mera editor kholo" -> "Final Cut Pro kholo". Longest
    /// phrases first, case-insensitive, whole-phrase boundaries.
    func resolveAlias(in text: String) -> String {
        var result = text
        let sorted = aliases.sorted { $0.key.count > $1.key.count }
        for (alias, target) in sorted {
            let pattern = "\\b" + NSRegularExpression.escapedPattern(for: alias) + "\\b"
            guard let regex = try? NSRegularExpression(pattern: pattern,
                                                       options: [.caseInsensitive])
            else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(
                in: result,
                range: range,
                withTemplate: NSRegularExpression.escapedTemplate(for: target))
        }
        return result
    }

    func learnAlias(_ alias: String, means target: String) {
        let cleanAlias = Self.cleanPhrase(alias).lowercased()
        let cleanTarget = Self.cleanPhrase(target)
        guard !cleanAlias.isEmpty, !cleanTarget.isEmpty,
              cleanAlias != cleanTarget.lowercased() else { return }
        aliases[cleanAlias] = cleanTarget
        upsertMemory(kind: .alias,
                     title: "\(cleanAlias) → \(cleanTarget)",
                     detail: "Jab aap “\(cleanAlias)” bolenge, main use \(cleanTarget) samjhunga, sir.",
                     confidence: 0.95)
        statusLine = "Yaad kar liya, sir: “\(cleanAlias)” matlab \(cleanTarget)."
    }

    /// Handles teaching sentences like:
    ///   "mera editor matlab Final Cut Pro"
    ///   "mera editor ka matlab hai Final Cut"
    ///   "my editor means Final Cut Pro"
    ///   "yaad rakho, Final Cut ko mera editor kaha karo"
    /// Returns true when an alias was learned.
    @discardableResult
    func parseAliasCommand(_ text: String) -> Bool {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("jarvis") {
            cleaned = String(cleaned.dropFirst("jarvis".count))
                .trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?"))
        }
        guard !cleaned.isEmpty else { return false }

        let prefix = #"(?:yaad rakho|remember|note karo|note kar lo)?[:,]?\s*"#
        // (pattern, reversed) — reversed means group 1 is the target
        // and group 2 is the alias ("Final Cut ko mera editor kaha karo").
        let patterns: [(String, Bool)] = [
            ("^" + prefix + #"(.+?)\s+ko\s+(.+?)\s+(?:kaha karo|kehte hain|bolte hain|bola karo)\.?$"#, true),
            ("^" + prefix + #"(.+?)\s+(?:ka\s+)?matlab\s+(?:hai\s+)?(.+?)(?:\s+hai)?\.?$"#, false),
            ("^" + prefix + #"(.+?)\s+means\s+(.+?)\.?$"#, false)
        ]

        for (pattern, reversed) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern,
                                                       options: [.caseInsensitive]),
                  let match = regex.firstMatch(
                      in: cleaned,
                      range: NSRange(cleaned.startIndex..., in: cleaned)),
                  match.numberOfRanges > 2,
                  let firstRange = Range(match.range(at: 1), in: cleaned),
                  let secondRange = Range(match.range(at: 2), in: cleaned)
            else { continue }

            let first = Self.cleanPhrase(String(cleaned[firstRange]))
            let second = Self.cleanPhrase(String(cleaned[secondRange]))
            let alias = reversed ? second : first
            let target = reversed ? first : second

            let aliasWords = alias.split(separator: " ").count
            let targetWords = target.split(separator: " ").count
            guard (1...5).contains(aliasWords),
                  (1...6).contains(targetWords),
                  !alias.lowercased().contains("matlab"),
                  !target.lowercased().contains("matlab"),
                  alias.lowercased() != target.lowercased()
            else { continue }

            learnAlias(alias, means: target)
            return true
        }
        return false
    }

    private static func cleanPhrase(_ raw: String) -> String {
        var phrase = raw.trimmingCharacters(
            in: CharacterSet(charactersIn: " \t\n\"'“”‘’.,:;!?"))
        if phrase.lowercased().hasSuffix(" hai") {
            phrase = String(phrase.dropLast(" hai".count))
                .trimmingCharacters(in: .whitespaces)
        }
        return phrase
    }

    // MARK: Corrections and feedback

    /// Jay correcting Jarvis. Alias-style corrections ("mera editor
    /// matlab Final Cut") teach an alias; anything else is stored as
    /// a feedback memory so the same mistake is visible and counted.
    func recordCorrection(original: String, corrected: String) {
        if parseAliasCommand(corrected) || parseAliasCommand(original) {
            return
        }
        let from = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let to = corrected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !from.isEmpty, !to.isEmpty else { return }
        upsertMemory(kind: .feedback,
                     title: "Correction: “\(from)” nahi",
                     detail: "Sir, aapne sudhara tha: “\(from)” ki jagah “\(to)”. Agli baar dhyaan rakhunga.",
                     confidence: 0.80)
        statusLine = "Correction note kar liya, sir. “\(to)” yaad rahega."
    }

    func recordFeedback(topic: String, liked: Bool, note: String) {
        let cleanTopic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTopic.isEmpty else { return }
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let verdict = liked ? "Pasand aaya" : "Pasand nahi aaya"
        upsertMemory(kind: .feedback,
                     title: cleanTopic,
                     detail: cleanNote.isEmpty ? verdict : "\(verdict): \(cleanNote)",
                     confidence: 0.75)
        statusLine = liked
            ? "Note kar liya, sir — “\(cleanTopic)” pasand hai."
            : "Note kar liya, sir — “\(cleanTopic)” pasand nahi. Sudharunga."
    }

    /// Edit-style taste per profile, e.g. profileName "reel-edit",
    /// note "tight cuts, subtitles off, hook text on".
    func recordEditFeedback(profileName: String, note: String, liked: Bool) {
        let profile = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profile.isEmpty else { return }
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let verdict = liked ? "Ye style pasand hai" : "Ye style pasand nahi"
        upsertMemory(kind: .editStyleNote,
                     title: "Edit style: \(profile)",
                     detail: cleanNote.isEmpty ? verdict : "\(verdict) — \(cleanNote)",
                     confidence: 0.80)
        statusLine = "Edit style note kar liya, sir (\(profile))."
    }

    // MARK: Passive observation (opt-in only)

    /// Records ONLY the frontmost app's name, and only when Jay has
    /// turned observation on. No window titles, no content, no keys.
    /// Consecutive repeats inside five minutes are ignored so a
    /// polling caller cannot inflate the count.
    func noteFrontApp(_ appName: String) {
        guard observationEnabled else { return }
        let name = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              name.caseInsensitiveCompare("Jarvis") != .orderedSame,
              name.caseInsensitiveCompare("JarvisMac") != .orderedSame
        else { return }
        if let lastFrontAppName, let lastFrontAppAt,
           lastFrontAppName.caseInsensitiveCompare(name) == .orderedSame,
           Date().timeIntervalSince(lastFrontAppAt) < 5 * 60 {
            return
        }
        lastFrontAppName = name
        lastFrontAppAt = Date()
        upsertMemory(kind: .routine,
                     title: "Front app: \(name)",
                     detail: "Observation on tha, sir — sirf app ka naam note kiya, andar ka kuch nahi.",
                     confidence: 0.60)
    }

    // MARK: Pattern mining

    /// Mines the command log for two real patterns:
    ///   1. the same intent recurring in the same 2-hour bucket
    ///   2. the same adjacent intent pair within 30 minutes
    /// Each needs >= 5 occurrences across >= 3 distinct calendar
    /// days. New patterns become proposals in Hinglish; existing
    /// proposals get their count/confidence refreshed; dismissed
    /// ones never come back; unapproved ones expire after 14 days
    /// and are dropped if their evidence no longer qualifies.
    /// Nothing here runs an automation — proposals wait for Jay's
    /// approval, and even approval only records consent.
    /// Returns only the newly created proposals.
    @discardableResult
    func minePatterns() -> [AutomationProposal] {
        let candidates = computeCandidates()
        pruneUnqualifiedProposals(candidates: candidates)

        // Merge: dedupe against existing and dismissed proposals.
        var fresh: [AutomationProposal] = []
        for candidate in candidates.sorted(by: { $0.confidence > $1.confidence }) {
            let signature = Self.signature(for: candidate)
            if dismissedSignatures.contains(signature) { continue }
            if let index = proposals.firstIndex(where: {
                Self.signature(for: $0) == signature
            }) {
                proposals[index].detail = candidate.detail
                proposals[index].confidence = candidate.confidence
            } else {
                proposals.append(candidate)
                fresh.append(candidate)
            }
        }
        if !candidates.isEmpty { saveProposals() }
        if let first = fresh.first {
            statusLine = fresh.count == 1
                ? "Ek pattern mila, sir: \(first.title). Proposal ready hai — approve aap hi karenge."
                : "\(fresh.count) naye patterns mile, sir. Proposals ready hain — approve aap hi karenge."
        }
        return fresh
    }

    /// Removes unapproved proposals that have expired or whose
    /// pattern no longer meets the >=5x / >=3-days bar. Approved
    /// proposals stay (Jay already consented); dismissed signatures
    /// stay dismissed.
    private func pruneUnqualifiedProposals(candidates: [AutomationProposal]? = nil) {
        let qualifying = Set((candidates ?? computeCandidates())
            .map { Self.signature(for: $0) })
        let now = Date()
        let before = proposals.count
        proposals.removeAll { proposal in
            guard !proposal.approved else { return false }
            if now.timeIntervalSince(proposal.createdAt) > Self.proposalExpiry {
                return true
            }
            return !qualifying.contains(Self.signature(for: proposal))
        }
        if proposals.count != before { saveProposals() }
    }

    private func computeCandidates() -> [AutomationProposal] {
        let usable = commandLog
            .filter { entry in
                let intent = entry.intent.lowercased()
                let outcome = entry.outcome.lowercased()
                return !intent.isEmpty
                    && intent != "unknown"
                    && intent != "unrecognised"
                    && intent != "unrecognized"
                    && !outcome.contains("fail")
                    && !outcome.contains("error")
                    && !outcome.contains("cancel")
            }
            .sorted { $0.date < $1.date }
        guard usable.count >= Self.patternThreshold else { return [] }

        var candidates: [AutomationProposal] = []
        let calendar = Calendar.current

        // 1) Intent + 2-hour bucket, counting distinct days.
        var bucketCounts: [String: (intent: String, bucketStart: Int,
                                    count: Int, days: Set<Date>)] = [:]
        for entry in usable {
            let hour = calendar.component(.hour, from: entry.date)
            let bucketStart = (hour / 2) * 2
            let key = "\(entry.intent.lowercased())|\(bucketStart)"
            let day = calendar.startOfDay(for: entry.date)
            if var existing = bucketCounts[key] {
                existing.count += 1
                existing.days.insert(day)
                bucketCounts[key] = existing
            } else {
                bucketCounts[key] = (entry.intent, bucketStart, 1, [day])
            }
        }
        for (_, group) in bucketCounts
        where group.count >= Self.patternThreshold
            && group.days.count >= Self.patternMinDistinctDays {
            let label = Self.bucketLabel(startHour: group.bucketStart)
            let display = Self.intentDisplay(group.intent)
            candidates.append(AutomationProposal(
                title: "Routine: \(display), \(label) ke aas-paas",
                detail: "Sir, aapne \(group.days.count) alag dinon me kul \(group.count) baar \(label) ke aas-paas \u{201C}\(display)\u{201D} use kiya hai — isliye ye ek raat ka coincidence nahi lagta. Chaahein to main us time par pehle poochh kar ye ready kar dun? Bina aapke approve kiye kuch auto-run nahi hoga, aur proposal 14 din me expire ho jayega agar aapne decide nahi kiya.",
                triggerDescription: "Roz \(label) ke aas-paas",
                actionDescription: "\u{201C}\(display)\u{201D} ke liye pehle aapse confirm karna, phir hi chalana",
                confidence: Self.confidence(forCount: group.count,
                                            distinctDays: group.days.count)))
        }

        // 2) Adjacent intent pairs within the sequence window,
        //    counting distinct days (day of the first intent).
        var pairCounts: [String: (first: String, second: String,
                                  count: Int, days: Set<Date>)] = [:]
        if usable.count > 1 {
            for index in 1..<usable.count {
                let previous = usable[index - 1]
                let current = usable[index]
                guard previous.intent.lowercased() != current.intent.lowercased(),
                      current.date.timeIntervalSince(previous.date) >= 0,
                      current.date.timeIntervalSince(previous.date) <= Self.sequenceWindow
                else { continue }
                let key = "\(previous.intent.lowercased())>\(current.intent.lowercased())"
                let day = calendar.startOfDay(for: previous.date)
                if var existing = pairCounts[key] {
                    existing.count += 1
                    existing.days.insert(day)
                    pairCounts[key] = existing
                } else {
                    pairCounts[key] = (previous.intent, current.intent, 1, [day])
                }
            }
        }
        for (_, pair) in pairCounts
        where pair.count >= Self.patternThreshold
            && pair.days.count >= Self.patternMinDistinctDays {
            let first = Self.intentDisplay(pair.first)
            let second = Self.intentDisplay(pair.second)
            candidates.append(AutomationProposal(
                title: "Sequence: \(first) ke baad \(second)",
                detail: "Sir, \(pair.days.count) alag dinon me kul \(pair.count) baar \u{201C}\(first)\u{201D} ke turant baad \u{201C}\(second)\u{201D} aaya hai. Chaahein to pehle ke baad dusra suggest kar dun? Chalega sirf aapke haan ke baad, aur proposal 14 din me expire ho jayega agar aapne decide nahi kiya.",
                triggerDescription: "Jab \u{201C}\(first)\u{201D} ho, uske 30 minute ke andar",
                actionDescription: "\u{201C}\(second)\u{201D} suggest karna aur aapke haan ke baad hi chalana",
                confidence: Self.confidence(forCount: pair.count,
                                            distinctDays: pair.days.count)))
        }
        return candidates
    }

    private static func confidence(forCount count: Int,
                                   distinctDays: Int) -> Double {
        // Honest, modest: the minimum qualifying pattern (5x over
        // 3 days) is only ~0.52 — a suggestion worth asking about,
        // not a certainty. Rises slowly with count and spread of
        // days, capped well below certainty.
        min(0.85, 0.30 + Double(count) * 0.02 + Double(distinctDays) * 0.04)
    }

    private static func signature(for proposal: AutomationProposal) -> String {
        // Trigger + action carry no counts, so the signature stays
        // stable as a pattern repeats.
        (proposal.triggerDescription + "|" + proposal.actionDescription)
            .lowercased()
    }

    private static func intentDisplay(_ intent: String) -> String {
        intent.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
    }

    private static func hourLabel(_ hour: Int) -> String {
        let h = ((hour % 24) + 24) % 24
        if h == 0 { return "12 AM" }
        if h < 12 { return "\(h) AM" }
        if h == 12 { return "12 PM" }
        return "\(h - 12) PM"
    }

    private static func bucketLabel(startHour: Int) -> String {
        "\(hourLabel(startHour))–\(hourLabel(startHour + 2))"
    }

    // MARK: Proposals, forgetting, export

    func approveProposal(_ id: UUID) {
        guard let index = proposals.firstIndex(where: { $0.id == id }) else { return }
        proposals[index].approved = true
        saveProposals()
        statusLine = "Approve kar diya, sir: \(proposals[index].title). Ye sirf aapki razamandi note hui hai — chalega tabhi jab aap bolenge."
    }

    func dismissProposal(_ id: UUID) {
        guard let index = proposals.firstIndex(where: { $0.id == id }) else { return }
        dismissedSignatures.insert(Self.signature(for: proposals[index]))
        proposals.remove(at: index)
        saveProposals()
        statusLine = "Proposal hata diya, sir. Ye wala dobara nahi launga."
    }

    func forget(_ id: UUID) {
        guard let index = memories.firstIndex(where: { $0.id == id }) else { return }
        let removed = memories.remove(at: index)
        if removed.kind == .alias,
           let aliasPart = removed.title.components(separatedBy: " → ").first {
            aliases.removeValue(forKey: aliasPart.lowercased())
        }
        saveMemory()
        statusLine = "Bhool gaya, sir: \(removed.title)"
    }

    /// Deletes everything learned: memories, aliases, proposals and
    /// the command log. Empty JSON is written back so nothing can
    /// resurrect on next launch, and observation is switched off.
    func forgetAll() {
        isLoading = true
        memories = []
        proposals = []
        aliases = [:]
        commandLog = []
        dismissedSignatures = []
        lastFrontAppName = nil
        lastFrontAppAt = nil
        observationEnabled = false
        isLoading = false
        saveMemory()
        saveProposals()
        saveCommandLog()
        statusLine = "Sab bhool gaya, sir. Learning bilkul saaf hai, observation bhi off."
    }

    /// Writes a human-readable JSON export next to the learning data
    /// and returns its URL (nil on failure, with statusLine saying so).
    func exportMemory() -> URL? {
        ensureDirectory()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = directoryURL.appendingPathComponent(
            "jarvis-learning-export-\(formatter.string(from: Date())).json")
        let export = ExportFile(
            exportedAt: Date(),
            note: "Jay's Jarvis local learning export. Structured memory and pattern counts only; no keystrokes, passwords or app content were ever captured.",
            memories: memories,
            aliases: aliases,
            proposals: proposals,
            commandLog: commandLog,
            observationEnabled: observationEnabled,
            commandLoggingEnabled: commandLoggingEnabled)
        do {
            let data = try makeEncoder().encode(export)
            try data.write(to: url, options: [.atomic])
            statusLine = "Export ready hai, sir: \(url.path)"
            return url
        } catch {
            statusLine = "Export nahi ban paya, sir: \(error.localizedDescription)"
            return nil
        }
    }
}

// MARK: - Learning dashboard (HUD panel)

private extension MemoryItem.Kind {
    var label: String {
        switch self {
        case .preference: return "PREFERENCE"
        case .alias: return "ALIAS"
        case .routine: return "ROUTINE"
        case .feedback: return "FEEDBACK"
        case .editStyleNote: return "EDIT STYLE"
        }
    }
}

/// Dark holographic panel matching the HUD palette. Original styling,
/// no Marvel assets. Everything Jay can see here he can also forget,
/// export or delete outright.
struct LearningDashboardView: View {
    @ObservedObject var store: LearningStore
    @State private var showForgetAllConfirmation = false

    private let cyan = Color(red: 0.20, green: 0.85, blue: 1.0)
    private let background = Color(red: 0.01, green: 0.05, blue: 0.10)

    init(store: LearningStore) {
        _store = ObservedObject(wrappedValue: store)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                honestFraming
                togglesPanel
                proposalsPanel
                memoriesPanel
                if !store.aliases.isEmpty {
                    aliasesPanel
                }
                actionsPanel
            }
            .padding(18)
        }
        .background(background)
        .foregroundStyle(.white)
        .alert("Saari learning delete karun, sir?",
               isPresented: $showForgetAllConfirmation) {
            Button("Delete All", role: .destructive) { store.forgetAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Memories, aliases, proposals aur command log — sab delete ho jayega. Ye wapas nahi aayega. Pehle export karna hai to Cancel karke Export dabaiye.")
        }
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("LEARNING CORE")
                .font(.system(size: 20, weight: .bold, design: .monospaced))
                .foregroundStyle(cyan)
            Text(store.statusLine)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var honestFraming: some View {
        panel {
            Text("Sir, sach ye hai: ye local memory aur pattern learning hai — koi foundation model retrain nahi ho raha, koi cloud ya paid API nahi hai. Main aliases, corrections, feedback aur aapke Jarvis commands ke repeated patterns note karta hoon, sab isi Mac par. Keystrokes, passwords ya app ke andar ka content kabhi capture nahi hota. Automation sirf propose hota hai; approve aap karte hain, auto-run kabhi nahi.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var togglesPanel: some View {
        panel {
            sectionTitle("OBSERVATION")
            Toggle(isOn: $store.commandLoggingEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Jarvis command logging")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Default ON. Sirf wo commands jo aap Jarvis ko dete hain — intent, outcome aur time ke saath. Pattern learning isi se hoti hai.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .tint(cyan)

            Toggle(isOn: $store.observationEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Passive front-app observation")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Default OFF. On karne par sirf frontmost app ka naam note hota hai — window title, content, keys ya passwords kabhi nahi.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .tint(cyan)

            Button("Patterns dhoondho") {
                _ = store.minePatterns()
            }
            .buttonStyle(.bordered)
            .tint(cyan)
        }
    }

    private var proposalsPanel: some View {
        panel {
            sectionTitle("AUTOMATION PROPOSALS")
            if store.proposals.isEmpty {
                Text("Abhi koi proposal nahi, sir. Ek hi kaam kam se kam 5 baar, 3 alag dinon me hoga tabhi pattern pakad kar proposal dunga — ek raat ke repeats routine nahi hote.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(store.proposals) { proposal in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top) {
                            Text(proposal.title)
                                .font(.system(size: 13, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            if proposal.approved {
                                Text("APPROVED")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(cyan)
                            }
                        }
                        Text(proposal.detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Trigger: \(proposal.triggerDescription)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(cyan.opacity(0.9))
                        Text("Action: \(proposal.actionDescription)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.7))
                            .fixedSize(horizontal: false, vertical: true)
                        if !proposal.approved {
                            Text("Proposal \(proposal.createdAt.addingTimeInterval(14 * 24 * 60 * 60).formatted(date: .abbreviated, time: .omitted)) ko expire ho jayega — Dismiss karne par ye dobara nahi aayega.")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        confidenceBar(proposal.confidence)
                        if !proposal.approved {
                            HStack(spacing: 10) {
                                Button("Approve") { store.approveProposal(proposal.id) }
                                    .buttonStyle(.borderedProminent)
                                    .tint(cyan)
                                Button("Dismiss") { store.dismissProposal(proposal.id) }
                                    .buttonStyle(.bordered)
                                    .tint(.white.opacity(0.7))
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    if proposal.id != store.proposals.last?.id {
                        Divider().background(cyan.opacity(0.25))
                    }
                }
            }
        }
    }

    private var memoriesPanel: some View {
        panel {
            sectionTitle("YAAD KIYA HUA (\(store.memories.count))")
            if store.memories.isEmpty {
                Text("Abhi kuch yaad nahi, sir. Boliye: “mera editor matlab Final Cut Pro” — wahi se shuruaat hogi.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(store.memories) { memory in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(memory.kind.label)
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(cyan)
                                Text(memory.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text(memory.detail)
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                            Text("\(memory.count)x dekha · last \(memory.lastSeenAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.5))
                            confidenceBar(memory.confidence)
                        }
                        Spacer()
                        Button {
                            store.forget(memory.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .tint(.white.opacity(0.7))
                        .help("Ye memory bhool jao")
                        .accessibilityLabel("Forget \(memory.title)")
                    }
                    .padding(.vertical, 6)
                    if memory.id != store.memories.last?.id {
                        Divider().background(cyan.opacity(0.25))
                    }
                }
            }
        }
    }

    private var aliasesPanel: some View {
        panel {
            sectionTitle("ALIASES")
            ForEach(store.aliases.sorted(by: { $0.key < $1.key }), id: \.key) { alias, target in
                HStack {
                    Text("“\(alias)”")
                        .font(.system(size: 12, weight: .semibold))
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10))
                        .foregroundStyle(cyan)
                    Text(target)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                }
            }
        }
    }

    private var actionsPanel: some View {
        panel {
            sectionTitle("YOUR DATA, YOUR CALL")
            HStack(spacing: 10) {
                Button("Export memory (JSON)") {
                    if let url = store.exportMemory() {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                .buttonStyle(.bordered)
                .tint(cyan)

                Button("Delete all learning", role: .destructive) {
                    showForgetAllConfirmation = true
                }
                .buttonStyle(.bordered)
                .tint(.red.opacity(0.85))
            }
            Text("Data yahin rehta hai: ~/Library/Application Support/JarvisMac/learning/ — memory.json, command-log.json (capped, 90 din), proposals.json. Har memory upar se alag se bhooli ja sakti hai.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Building blocks

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(cyan)
    }

    private func confidenceBar(_ confidence: Double) -> some View {
        HStack(spacing: 8) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(cyan)
                        .frame(width: geometry.size.width
                               * CGFloat(min(1.0, max(0.0, confidence))))
                }
            }
            .frame(height: 6)
            Text("\(Int((min(1.0, max(0.0, confidence)) * 100).rounded()))%")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 36, alignment: .trailing)
        }
    }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(cyan.opacity(0.35), lineWidth: 1)
        )
        .cornerRadius(10)
    }
}
