// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import SwiftUI
import AppKit

// MARK: - YouTube Learning (Phase 4)
//
// Jay pastes a YouTube link and says "ye video seekho". Jarvis fetches the
// video's own caption track (the same timed text YouTube serves to its
// player), turns it into structured personal learning notes, and stores
// ONLY the notes: summaries, lessons, keywords and short timestamped
// excerpts. The full transcript is used transiently in memory to build
// the notes and is never persisted, and the video/audio itself is never
// downloaded, ripped or redistributed. No paid API, no API key: the watch
// page's embedded player data + the caption track URL it advertises.
//
// References are tagged by category + country/region + creator so Jay can
// learn from best-in-world work at an international level and benchmark
// his own style against it (gaps + next actions). Caption preference is
// multi-language: a manual (human) track in the original language beats
// an auto-generated English one; English/Hindi are preferred among
// equals. Every lesson carries a quality/confidence label that says
// exactly how it was extracted. Deep questions escalate to Muse with a
// compact notes pack (summaries + short cited excerpts only).
//
// Honest limits, surfaced in the UI and docs/YOUTUBE_LEARNING.md:
//   - No captions on the video = nothing to learn from here; Jarvis says
//     so and offers manual transcript paste instead of faking it.
//   - Auto-generated captions contain recognition errors; lessons from
//     them are labelled lower-confidence.
//   - Visual-only content (a silent demo, on-screen text never spoken)
//     is missed. Jarvis learns the spoken logic, not the pictures.
//   - YouTube can change its page structure at any time; when parsing
//     breaks, Jarvis reports that plainly and falls back to manual paste.
//   - Without an injected LLM closure, summaries are extractive
//     (keyword / key-sentence selection) and are labelled as such.
//     Extractive notes are faithful but shallow; they do not "understand"
//     the video the way Muse would.

// MARK: - Tags: category, country/region, creator

/// What kind of craft a reference teaches. Jay picks it when learning a
/// video (the UI guesses from title keywords, Jay can override), so the
/// library stays organised by skill, not just by upload date.
enum YouTubeLessonCategory: String, Codable, CaseIterable, Identifiable {
    case editing
    case storytelling
    case comedy
    case hooksRetention
    case cinematography
    case soundDesign
    case thumbnailTitle
    case channelGrowth
    case actingPerformance
    case writing
    case other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .editing: return "Editing"
        case .storytelling: return "Storytelling"
        case .comedy: return "Comedy"
        case .hooksRetention: return "Hooks & Retention"
        case .cinematography: return "Cinematography"
        case .soundDesign: return "Sound Design"
        case .thumbnailTitle: return "Thumbnail & Title"
        case .channelGrowth: return "Channel Growth"
        case .actingPerformance: return "Acting / Performance"
        case .writing: return "Writing"
        case .other: return "Other"
        }
    }

    /// Rough title-keyword guess so Jay rarely has to pick by hand.
    /// A guess, labelled as one in the UI; Jay's choice always wins.
    static func guessed(fromTitle title: String) -> YouTubeLessonCategory {
        let t = title.lowercased()
        let rules: [(YouTubeLessonCategory, [String])] = [
            (.editing, ["edit", "cut", "premiere", "final cut", "davinci", "pacing"]),
            (.hooksRetention, ["hook", "retention", "watch time", "viral", "first 3 seconds"]),
            (.thumbnailTitle, ["thumbnail", "title", "ctr", "click"]),
            (.channelGrowth, ["grow", "subscriber", "algorithm", "channel", "views"]),
            (.cinematography, ["camera", "lighting", "cinematograph", "shot", "lens"]),
            (.soundDesign, ["sound", "audio", "music", "sfx", "mix"]),
            (.comedy, ["comedy", "funny", "joke", "sketch", "skit"]),
            (.actingPerformance, ["acting", "actor", "performance", "audition"]),
            (.writing, ["script", "writing", "screenplay", "dialogue"]),
            (.storytelling, ["story", "narrative", "structure"])
        ]
        for (category, words) in rules where words.contains(where: { t.contains($0) }) {
            return category
        }
        return .other
    }
}

/// How much Jay should trust an extracted lesson, and why. Never a fake
/// percentage: a label plus the reason, derived from caption quality and
/// extraction method.
enum YouTubeConfidence: String, Codable, CaseIterable {
    case high
    case medium
    case low

    var label: String {
        switch self {
        case .high: return "HIGH"
        case .medium: return "MEDIUM"
        case .low: return "LOW"
        }
    }
}

enum YouTubeCaptionKind: String, Codable {
    case manual          // human-written / creator-uploaded track
    case autoGenerated   // YouTube ASR; recognition errors expected
    case manualPaste     // Jay pasted the transcript himself
    case unknown

    var label: String {
        switch self {
        case .manual: return "manual captions"
        case .autoGenerated: return "auto-generated captions (errors possible)"
        case .manualPaste: return "transcript pasted by Jay"
        case .unknown: return "caption source unknown"
        }
    }
}

enum YouTubeSummaryMethod: String, Codable {
    case llm         // injected LLM closure summarised the chunks
    case extractive  // keyword / key-sentence selection, no LLM

    var label: String {
        switch self {
        case .llm: return "LLM summary"
        case .extractive: return "extractive summary (key sentences, no LLM)"
        }
    }
}

// MARK: - URL parsing

struct YouTubeVideoRef: Equatable {
    var videoID: String
    var isShort: Bool
    /// Start offset from a `t=` / `start=` parameter, if present.
    var startSeconds: Int?

    var canonicalURL: URL {
        // Force-unwrap is safe: the string is built from a validated ID.
        URL(string: "https://www.youtube.com/watch?v=\(videoID)")!
    }

    func deepLink(atSeconds seconds: Int) -> URL {
        URL(string: "https://www.youtube.com/watch?v=\(videoID)&t=\(max(0, seconds))s")!
    }
}

enum YouTubeURLParser {
    private static let idPattern = "^[A-Za-z0-9_-]{11}$"

    static func isValidVideoID(_ candidate: String) -> Bool {
        candidate.range(of: idPattern, options: .regularExpression) != nil
    }

    /// Parses watch / shorts / live / embed / youtu.be / music / mobile
    /// URLs. Also finds the first YouTube link inside free text, so a
    /// spoken "ye video seekho https://youtu.be/..." works as-is.
    static func parse(_ raw: String) -> YouTubeVideoRef? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let ref = parseURLString(trimmed) { return ref }
        // Free text: pull out anything that looks like a YouTube URL.
        let pattern = #"(?:https?://)?(?:www\.|m\.|music\.)?(?:youtube\.com|youtube-nocookie\.com|youtu\.be)/[^\s]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern,
                                                   options: [.caseInsensitive]),
              let match = regex.firstMatch(
                  in: trimmed,
                  range: NSRange(trimmed.startIndex..., in: trimmed)),
              let range = Range(match.range, in: trimmed)
        else { return nil }
        let candidate = String(trimmed[range])
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"'”’)"))
        return parseURLString(candidate)
    }

    private static func parseURLString(_ raw: String) -> YouTubeVideoRef? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.lowercased().hasPrefix("http://"),
           !text.lowercased().hasPrefix("https://") {
            text = "https://" + text
        }
        guard let components = URLComponents(string: text),
              let host = components.host?.lowercased()
        else { return nil }
        let isYouTubeHost = host == "youtu.be"
            || host.hasSuffix("youtube.com")
            || host.hasSuffix("youtube-nocookie.com")
        guard isYouTubeHost else { return nil }

        let query = Dictionary(
            (components.queryItems ?? []).compactMap { item -> (String, String)? in
                guard let value = item.value else { return nil }
                return (item.name.lowercased(), value)
            },
            uniquingKeysWith: { first, _ in first })
        let start = query["t"].flatMap(parseTimestampParameter)
            ?? query["start"].flatMap { Int($0) }

        let pathParts = components.path.split(separator: "/").map(String.init)
        var videoID: String?
        var isShort = false
        if host == "youtu.be" {
            videoID = pathParts.first
        } else if let first = pathParts.first {
            switch first.lowercased() {
            case "watch":
                videoID = query["v"]
            case "shorts":
                videoID = pathParts.count > 1 ? pathParts[1] : nil
                isShort = true
            case "live", "embed", "v":
                videoID = pathParts.count > 1 ? pathParts[1] : nil
            default:
                videoID = nil
            }
        }
        guard let id = videoID, isValidVideoID(id) else { return nil }
        return YouTubeVideoRef(videoID: id, isShort: isShort, startSeconds: start)
    }

    /// "90", "90s", "1m30s", "1h2m3s" -> seconds.
    static func parseTimestampParameter(_ raw: String) -> Int? {
        let text = raw.lowercased().trimmingCharacters(in: .whitespaces)
        if let plain = Int(text) { return plain }
        var total = 0
        var matched = false
        let pattern = #"(\d+)(h|m|s)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        for match in regex.matches(in: text,
                                   range: NSRange(text.startIndex..., in: text)) {
            guard let valueRange = Range(match.range(at: 1), in: text),
                  let unitRange = Range(match.range(at: 2), in: text),
                  let value = Int(text[valueRange]) else { continue }
            matched = true
            switch text[unitRange] {
            case "h": total += value * 3600
            case "m": total += value * 60
            default: total += value
            }
        }
        return matched ? total : nil
    }

    /// "12:34" / "1:02:03" -> seconds (description chapters, pasted text).
    static func parseClockTimestamp(_ raw: String) -> Int? {
        let parts = raw.split(separator: ":").map(String.init)
        guard (2...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) })
        else { return nil }
        let values = parts.compactMap { Int($0) }
        guard values.count == parts.count,
              values.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
        return values.reduce(0) { $0 * 60 + $1 }
    }

    static func clockLabel(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s >= 3600 {
            return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        }
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Errors (clear, with the way out)

enum YouTubeLearningError: LocalizedError {
    case invalidURL(String)
    case network(String)
    case httpStatus(Int)
    case pageStructureChanged
    case loginOrAgeGate(String)
    case videoUnavailable(String)
    case noCaptions(title: String)
    case captionsEmpty
    case emptyTranscriptPaste
    case alreadyWorking

    var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Sir, ye YouTube link samajh nahi aaya: “\(raw)”. Watch, Shorts ya youtu.be wala link dijiye."
        case .network(let detail):
            return "Sir, YouTube tak pahunch nahi paya (\(detail)). Internet check karke dobara try kijiye."
        case .httpStatus(let code):
            return "Sir, YouTube ne HTTP \(code) diya. Thodi der baad try kijiye, ya transcript manually paste kar dijiye."
        case .pageStructureChanged:
            return "Sir, YouTube ke page ka structure badal gaya lagta hai — caption data nahi mila. Ye mera parser purana pad gaya hai, video ki galti nahi. Tab tak transcript manually paste karke seekh sakta hoon."
        case .loginOrAgeGate(let reason):
            return "Sir, ye video login/age-gate ke peeche hai (\(reason)). Bina login ke captions nahi milenge — transcript paste kar dijiye to seekh lunga."
        case .videoUnavailable(let reason):
            return "Sir, ye video available nahi hai (\(reason)). Private, deleted ya region-locked ho sakta hai."
        case .noCaptions(let title):
            return "Sir, “\(title)” par captions hi nahi hain, to spoken logic seekhne ka koi raasta nahi mere paas. Transcript kahin se mile to paste kar dijiye."
        case .captionsEmpty:
            return "Sir, caption track mila par khaali nikla. Transcript manually paste kar dijiye to seekh lunga."
        case .emptyTranscriptPaste:
            return "Sir, paste kiya hua transcript khaali hai. Kuch text daaliye, phir seekhta hoon."
        case .alreadyWorking:
            return "Sir, ek video pehle se seekh raha hoon. Khatam hote hi dusra le lunga."
        }
    }
}

// MARK: - Persisted notes model
//
// What is stored is notes, not the video and not the transcript:
// summary, lessons, keywords, chapters, and per-section short excerpts
// (capped, timestamped) so Jay can jump back to the exact moment.

struct YouTubeChapter: Codable, Equatable {
    var startSeconds: Int
    var title: String
}

struct YouTubeLesson: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var text: String
    var category: YouTubeLessonCategory
    var confidence: YouTubeConfidence
    /// Why this confidence, e.g. "manual captions, LLM-extracted".
    var confidenceReason: String
    /// Where in the video this came from, when known.
    var startSeconds: Int?
    /// Short supporting excerpt (capped). Never a transcript dump.
    var excerpt: String
    /// Profiles Jay has applied this lesson to ("reel-edit", "creative-…").
    var appliedToProfiles: [String] = []
}

struct YouTubeNoteSection: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var heading: String
    var startSeconds: Int
    var endSeconds: Int
    var summary: String
    var keyPoints: [String]
    /// Short timestamped excerpt only (see excerpt cap in the builder).
    var excerpt: String
}

/// Jay's current style vs one reference's lessons: what to adopt, where
/// the gaps are, and concrete next actions. Built from Jay's own
/// LearningCore style notes; overlap is keyword-based unless an LLM
/// narrative is injected, and the method is labelled either way.
struct YouTubeBenchmark: Codable, Equatable {
    var comparedAt: Date
    var referenceTitle: String
    var creator: String
    var countryRegion: String
    var category: YouTubeLessonCategory
    /// Snapshot of Jay's style notes used for the comparison.
    var jayCurrentStyle: [String]
    /// Reference lessons Jay's notes already echo (keep doing).
    var alreadyAligned: [String]
    /// Reference lessons with no echo in Jay's notes (the gaps).
    var gaps: [String]
    var nextActions: [String]
    /// "keyword overlap" or "LLM narrative + keyword overlap".
    var method: String
    var narrative: String
}

struct YouTubeVideoNote: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var videoID: String
    var url: String
    var title: String
    /// Creator = channel name, as YouTube reports it.
    var creator: String
    var category: YouTubeLessonCategory
    /// Country/region of the reference, as tagged by Jay (YouTube does
    /// not reliably expose a creator's country, so Jarvis never guesses
    /// it). "Not set" until Jay tags it.
    var countryRegion: String
    var captionLanguage: String
    var captionKind: YouTubeCaptionKind
    /// Every caption language the video offered, for transparency.
    var availableCaptionLanguages: [String]
    var durationSeconds: Int?
    var learnedAt: Date
    var summary: String
    var summaryMethod: YouTubeSummaryMethod
    var keywords: [String]
    var chapters: [YouTubeChapter]
    var sections: [YouTubeNoteSection]
    var lessons: [YouTubeLesson]
    var benchmark: YouTubeBenchmark?

    var qualityLabel: String {
        "\(captionKind.label) · \(captionLanguage) · \(summaryMethod.label)"
    }

    func deepLink(atSeconds seconds: Int) -> URL {
        URL(string: "https://www.youtube.com/watch?v=\(videoID)&t=\(max(0, seconds))s")!
    }
}

struct YouTubeSearchHit: Identifiable {
    var id: String { "\(noteID.uuidString)-\(startSeconds)-\(snippet.hashValue)" }
    var noteID: UUID
    var videoTitle: String
    var creator: String
    var category: YouTubeLessonCategory
    var countryRegion: String
    var startSeconds: Int
    var snippet: String
    var deepLink: URL
    var score: Double
}

struct YouTubeAnswer {
    enum Method: String {
        case llm
        case extractive
        case escalatedToClaude
        case notInNotes
    }
    var text: String
    var citations: [YouTubeSearchHit]
    var method: Method
    /// True when Jarvis could not answer well from notes and Jay should
    /// (or did) escalate to Muse.
    var needsEscalation: Bool
}

/// Injected by the coordinator when a real LLM route exists. Prompt in,
/// completion out. Nil is a first-class state: extractive fallback runs
/// and is labelled as such. No paid API is assumed anywhere here.
typealias YouTubeLLMClosure = @Sendable (String) async throws -> String

// MARK: - Transient fetch types (never persisted as-is)

struct YouTubeCaptionTrack {
    var baseURL: String
    var languageCode: String
    var displayName: String
    var kind: YouTubeCaptionKind
}

struct YouTubeCaptionSegment {
    var startSeconds: Double
    var durationSeconds: Double
    var text: String
}

struct YouTubeVideoMetadata {
    var videoID: String
    var title: String
    var creator: String
    var durationSeconds: Int?
    /// Transient: used only to mine chapters, never stored whole.
    var description: String
    var captionTracks: [YouTubeCaptionTrack]
}

/// A slice of transcript used while building notes. Lives in memory
/// only; the persisted section keeps a summary + short excerpt.
struct YouTubeTranscriptChunk {
    var index: Int
    var startSeconds: Int
    var endSeconds: Int
    var chapterTitle: String?
    var text: String
}

// MARK: - Fetcher: watch page -> player response -> caption track

struct YouTubeCaptionFetcher {
    /// Preferred caption languages among equals. A manual original-
    /// language track still beats an auto-generated preferred one.
    var preferredLanguages: [String] = ["en", "hi"]
    var session: URLSession = .shared

    private func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent")
        request.setValue("en-IN,en;q=0.9,hi;q=0.8", forHTTPHeaderField: "Accept-Language")
        return request
    }

    private func fetchData(_ url: URL) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request(for: url))
            if let http = response as? HTTPURLResponse,
               !(200...299).contains(http.statusCode) {
                throw YouTubeLearningError.httpStatus(http.statusCode)
            }
            return data
        } catch let error as YouTubeLearningError {
            throw error
        } catch {
            throw YouTubeLearningError.network(error.localizedDescription)
        }
    }

    /// Fetches the watch page and extracts metadata + caption tracks
    /// from the embedded `ytInitialPlayerResponse` JSON.
    func fetchMetadata(videoID: String) async throws -> YouTubeVideoMetadata {
        let url = URL(string: "https://www.youtube.com/watch?v=\(videoID)&hl=en")!
        let data = try await fetchData(url)
        guard let html = String(data: data, encoding: .utf8) else {
            throw YouTubeLearningError.pageStructureChanged
        }
        guard let player = Self.extractPlayerResponse(fromHTML: html) else {
            throw YouTubeLearningError.pageStructureChanged
        }

        if let playability = player["playabilityStatus"] as? [String: Any],
           let status = playability["status"] as? String,
           status != "OK" {
            let reason = (playability["reason"] as? String)
                ?? "status \(status)"
            let lowered = reason.lowercased()
            if lowered.contains("sign in") || lowered.contains("age")
                || status == "LOGIN_REQUIRED" {
                throw YouTubeLearningError.loginOrAgeGate(reason)
            }
            throw YouTubeLearningError.videoUnavailable(reason)
        }

        guard let details = player["videoDetails"] as? [String: Any] else {
            throw YouTubeLearningError.pageStructureChanged
        }
        let title = (details["title"] as? String) ?? "Untitled video"
        let creator = (details["author"] as? String) ?? "Unknown creator"
        let duration = (details["lengthSeconds"] as? String).flatMap { Int($0) }
        let description = (details["shortDescription"] as? String) ?? ""

        var tracks: [YouTubeCaptionTrack] = []
        if let captions = player["captions"] as? [String: Any],
           let renderer = captions["playerCaptionsTracklistRenderer"] as? [String: Any],
           let rawTracks = renderer["captionTracks"] as? [[String: Any]] {
            for raw in rawTracks {
                guard let baseURL = raw["baseUrl"] as? String,
                      let language = raw["languageCode"] as? String
                else { continue }
                let kind: YouTubeCaptionKind =
                    (raw["kind"] as? String) == "asr" ? .autoGenerated : .manual
                var name = language
                if let nameDict = raw["name"] as? [String: Any] {
                    if let simple = nameDict["simpleText"] as? String {
                        name = simple
                    } else if let runs = nameDict["runs"] as? [[String: Any]] {
                        name = runs.compactMap { $0["text"] as? String }.joined()
                    }
                }
                tracks.append(YouTubeCaptionTrack(baseURL: baseURL,
                                                  languageCode: language,
                                                  displayName: name,
                                                  kind: kind))
            }
        }

        return YouTubeVideoMetadata(videoID: videoID,
                                    title: title,
                                    creator: creator,
                                    durationSeconds: duration,
                                    description: description,
                                    captionTracks: tracks)
    }

    /// Best-effort title/creator via oEmbed (no key needed). Used to
    /// label a manual-paste note when the watch page cannot be parsed.
    func fetchOEmbedTitleCreator(videoID: String) async -> (title: String, creator: String)? {
        let target = "https://www.youtube.com/watch?v=\(videoID)"
        var components = URLComponents(string: "https://www.youtube.com/oembed")!
        components.queryItems = [
            URLQueryItem(name: "url", value: target),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components.url,
              let data = try? await fetchData(url),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let title = json["title"] as? String
        else { return nil }
        return (title, (json["author_name"] as? String) ?? "Unknown creator")
    }

    /// Picks the best track: manual beats auto-generated; among equals,
    /// preferred languages (en, then hi) win; any manual original-
    /// language track still beats an auto-generated preferred one.
    func chooseTrack(from tracks: [YouTubeCaptionTrack]) -> YouTubeCaptionTrack? {
        func score(_ track: YouTubeCaptionTrack) -> Int {
            var value = track.kind == .manual ? 100 : 0
            let language = track.languageCode.lowercased()
            if let rank = preferredLanguages.firstIndex(where: {
                language == $0 || language.hasPrefix($0 + "-")
            }) {
                value += (preferredLanguages.count - rank) * 10
            }
            return value
        }
        return tracks.max(by: { score($0) < score($1) })
    }

    /// Downloads one caption track as timed text (JSON3 first, XML
    /// fallback). This is the caption file YouTube serves its player;
    /// the video itself is never fetched.
    func fetchSegments(track: YouTubeCaptionTrack) async throws -> [YouTubeCaptionSegment] {
        if let jsonURL = Self.timedTextURL(base: track.baseURL, format: "json3"),
           let data = try? await fetchData(jsonURL) {
            let segments = Self.parseJSON3(data)
            if !segments.isEmpty { return segments }
        }
        if let xmlURL = Self.timedTextURL(base: track.baseURL, format: "srv3"),
           let data = try? await fetchData(xmlURL),
           let xml = String(data: data, encoding: .utf8) {
            let segments = Self.parseTimedTextXML(xml)
            if !segments.isEmpty { return segments }
        }
        // Last resort: the base URL exactly as advertised.
        if let url = URL(string: track.baseURL),
           let data = try? await fetchData(url) {
            let jsonSegments = Self.parseJSON3(data)
            if !jsonSegments.isEmpty { return jsonSegments }
            if let xml = String(data: data, encoding: .utf8) {
                let xmlSegments = Self.parseTimedTextXML(xml)
                if !xmlSegments.isEmpty { return xmlSegments }
            }
        }
        throw YouTubeLearningError.captionsEmpty
    }

    static func timedTextURL(base: String, format: String) -> URL? {
        // String surgery, not URLComponents: caption URLs are signed,
        // and decode/re-encode round-trips can invalidate the signature.
        var text = base
        if let regex = try? NSRegularExpression(pattern: #"([?&])fmt=[^&]*"#) {
            text = regex.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text),
                withTemplate: "$1fmt=\(format)")
            if text.contains("fmt=\(format)") { return URL(string: text) }
        }
        let separator = text.contains("?") ? "&" : "?"
        return URL(string: text + separator + "fmt=" + format)
    }

    // MARK: Player-response extraction

    /// Finds `ytInitialPlayerResponse = { ... }` and returns the JSON
    /// object, scanning braces while respecting strings and escapes.
    /// Returns nil when the page shape has changed — the caller turns
    /// that into a clear error, never a silent empty note.
    static func extractPlayerResponse(fromHTML html: String) -> [String: Any]? {
        let marker = html.range(of: "ytInitialPlayerResponse = ")
            ?? html.range(of: "ytInitialPlayerResponse")
        guard let marker else { return nil }
        let tail = html[marker.upperBound...]
        guard let braceIndex = tail.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var index = braceIndex
        while index < tail.endIndex {
            let character = tail[index]
            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    let jsonText = String(tail[braceIndex...index])
                    guard let data = jsonText.data(using: .utf8),
                          let object = (try? JSONSerialization.jsonObject(with: data))
                            as? [String: Any]
                    else { return nil }
                    return object
                }
            }
            index = tail.index(after: index)
        }
        return nil
    }

    // MARK: Caption payload parsing

    static func parseJSON3(_ data: Data) -> [YouTubeCaptionSegment] {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let events = json["events"] as? [[String: Any]]
        else { return [] }
        var segments: [YouTubeCaptionSegment] = []
        for event in events {
            guard let startMs = (event["tStartMs"] as? NSNumber)?.doubleValue,
                  let segs = event["segs"] as? [[String: Any]]
            else { continue }
            let text = segs.compactMap { $0["utf8"] as? String }.joined()
            let cleaned = cleanCaptionText(text)
            guard !cleaned.isEmpty else { continue }
            let durationMs = (event["dDurationMs"] as? NSNumber)?.doubleValue ?? 2000
            segments.append(YouTubeCaptionSegment(startSeconds: startMs / 1000,
                                                  durationSeconds: durationMs / 1000,
                                                  text: cleaned))
        }
        return dedupeRolling(segments)
    }

    /// Handles both classic `<text start=".." dur="..">` and srv3
    /// `<p t=".." d=".."><s>..</s></p>` timed-text XML.
    static func parseTimedTextXML(_ xml: String) -> [YouTubeCaptionSegment] {
        var segments: [YouTubeCaptionSegment] = []

        let classicPattern = #"<text start="([\d.]+)"(?: dur="([\d.]+)")?[^>]*>(.*?)</text>"#
        for match in matches(of: classicPattern, in: xml) {
            guard let start = Double(match[1]) else { continue }
            let duration = match.count > 2 ? (Double(match[2]) ?? 2) : 2
            let text = cleanCaptionText(decodeHTMLEntities(stripTags(match[3])))
            guard !text.isEmpty else { continue }
            segments.append(YouTubeCaptionSegment(startSeconds: start,
                                                  durationSeconds: duration,
                                                  text: text))
        }
        if !segments.isEmpty { return dedupeRolling(segments) }

        let srv3Pattern = #"<p t="(\d+)"(?: d="(\d+)")?[^>]*>(.*?)</p>"#
        for match in matches(of: srv3Pattern, in: xml) {
            guard let startMs = Double(match[1]) else { continue }
            let durationMs = match.count > 2 ? (Double(match[2]) ?? 2000) : 2000
            let text = cleanCaptionText(decodeHTMLEntities(stripTags(match[3])))
            guard !text.isEmpty else { continue }
            segments.append(YouTubeCaptionSegment(startSeconds: startMs / 1000,
                                                  durationSeconds: durationMs / 1000,
                                                  text: text))
        }
        return dedupeRolling(segments)
    }

    /// Auto-generated tracks roll: each event repeats the previous line
    /// plus a word. Drop exact repeats and pure prefixes of the next
    /// line so chunking sees speech once, not three times.
    static func dedupeRolling(_ segments: [YouTubeCaptionSegment]) -> [YouTubeCaptionSegment] {
        var result: [YouTubeCaptionSegment] = []
        for segment in segments.sorted(by: { $0.startSeconds < $1.startSeconds }) {
            if let last = result.last {
                let lastText = last.text.lowercased()
                let thisText = segment.text.lowercased()
                if thisText == lastText { continue }
                if thisText.hasPrefix(lastText), segment.startSeconds - last.startSeconds < 4 {
                    result[result.count - 1] = YouTubeCaptionSegment(
                        startSeconds: last.startSeconds,
                        durationSeconds: segment.startSeconds - last.startSeconds
                            + segment.durationSeconds,
                        text: segment.text)
                    continue
                }
            }
            result.append(segment)
        }
        return result
    }

    static func cleanCaptionText(_ raw: String) -> String {
        var text = decodeHTMLEntities(raw)
        text = text.replacingOccurrences(of: "\n", with: " ")
        // Drop bracketed sound cues like [Music], [Applause].
        if let regex = try? NSRegularExpression(pattern: #"\[[^\]]{1,30}\]"#) {
            text = regex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: " ")
        }
        return text.split(separator: " ").joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    static func stripTags(_ raw: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<[^>]+>") else { return raw }
        return regex.stringByReplacingMatches(
            in: raw, range: NSRange(raw.startIndex..., in: raw), withTemplate: "")
    }

    static func decodeHTMLEntities(_ raw: String) -> String {
        var text = raw
        let named: [(String, String)] = [
            ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"),
            ("&nbsp;", " ")
        ]
        for (entity, replacement) in named {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        // Numeric entities: &#1234; and &#x1F600;
        let pattern = #"&#(x?[0-9A-Fa-f]+);"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var result = ""
        var lastEnd = text.startIndex
        for match in regex.matches(in: text,
                                   range: NSRange(text.startIndex..., in: text)) {
            guard let fullRange = Range(match.range, in: text),
                  let codeRange = Range(match.range(at: 1), in: text)
            else { continue }
            result += text[lastEnd..<fullRange.lowerBound]
            let code = String(text[codeRange])
            let value: UInt32?
            if code.lowercased().hasPrefix("x") {
                value = UInt32(code.dropFirst(), radix: 16)
            } else {
                value = UInt32(code)
            }
            if let value, let scalar = Unicode.Scalar(value) {
                result.append(Character(scalar))
            }
            lastEnd = fullRange.upperBound
        }
        result += text[lastEnd...]
        return result
    }

    /// Capture groups per match; group 0 is the whole match.
    static func matches(of pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.dotMatchesLineSeparators])
        else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .map { match in
                (0..<match.numberOfRanges).map { group in
                    guard let range = Range(match.range(at: group), in: text)
                    else { return "" }
                    return String(text[range])
                }
            }
    }
}

// MARK: - Chapters, chunking, extractive analysis

enum YouTubeTranscriptAnalysis {
    /// Excerpts stored in notes are capped hard: enough to recognise the
    /// moment and jump to it, never a transcript substitute.
    static let excerptCap = 280

    /// Chapters from description timestamps ("0:00 Intro" lines).
    /// Requires at least 3, ascending, first near zero — YouTube's own
    /// chapter rules — so random timestamps in prose don't become fake
    /// chapters.
    static func chapters(fromDescription description: String) -> [YouTubeChapter] {
        var found: [YouTubeChapter] = []
        let pattern = #"^\s*(?:[-–•]\s*)?(\d{1,2}:\d{2}(?::\d{2})?)\s*[-–—:.)]?\s+(.+?)\s*$"#
        for line in description.split(separator: "\n").map(String.init) {
            for match in YouTubeCaptionFetcher.matches(of: pattern, in: line) {
                guard match.count > 2,
                      let start = YouTubeURLParser.parseClockTimestamp(match[1])
                else { continue }
                let title = match[2].trimmingCharacters(in: .whitespaces)
                guard title.count >= 2, title.count <= 90 else { continue }
                found.append(YouTubeChapter(startSeconds: start, title: title))
            }
        }
        found.sort { $0.startSeconds < $1.startSeconds }
        // De-duplicate identical starts, keep the first title.
        var deduped: [YouTubeChapter] = []
        for chapter in found where deduped.last?.startSeconds != chapter.startSeconds {
            deduped.append(chapter)
        }
        guard deduped.count >= 3, let first = deduped.first,
              first.startSeconds <= 10 else { return [] }
        return deduped
    }

    /// Groups caption segments into ~90-second / ~1,200-character
    /// chunks, tagged with the chapter they fall in. Chunks exist only
    /// while notes are being built.
    static func chunk(segments: [YouTubeCaptionSegment],
                      chapters: [YouTubeChapter]) -> [YouTubeTranscriptChunk] {
        var chunks: [YouTubeTranscriptChunk] = []
        var currentText: [String] = []
        var currentStart: Double?
        var currentEnd: Double = 0
        var currentLength = 0

        func flush() {
            guard let start = currentStart, !currentText.isEmpty else { return }
            let startInt = Int(start.rounded(.down))
            let chapter = chapters.last(where: { $0.startSeconds <= startInt })?.title
            chunks.append(YouTubeTranscriptChunk(
                index: chunks.count,
                startSeconds: startInt,
                endSeconds: max(startInt, Int(currentEnd.rounded(.up))),
                chapterTitle: chapter,
                text: currentText.joined(separator: " ")))
            currentText = []
            currentStart = nil
            currentLength = 0
        }

        for segment in segments {
            if currentStart == nil { currentStart = segment.startSeconds }
            let wouldOverflow = currentLength + segment.text.count > 1200
                || (segment.startSeconds - (currentStart ?? segment.startSeconds)) > 90
            if wouldOverflow, !currentText.isEmpty {
                flush()
                currentStart = segment.startSeconds
            }
            currentText.append(segment.text)
            currentLength += segment.text.count + 1
            currentEnd = segment.startSeconds + segment.durationSeconds
        }
        flush()
        return chunks
    }

    /// Manual paste -> segments. Recognises "[12:34] text", "12:34 text"
    /// and YouTube's own transcript-panel copy ("12:34\ntext"). Without
    /// timestamps, paragraphs become segments at synthetic offsets and
    /// the note is labelled accordingly (timestamps approximate).
    static func segments(fromPastedTranscript raw: String)
        -> (segments: [YouTubeCaptionSegment], timestampsReal: Bool) {
        let lines = raw.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var segments: [YouTubeCaptionSegment] = []
        var pendingStart: Int?
        let linePattern = #"^\[?(\d{1,2}:\d{2}(?::\d{2})?)\]?\s*[-–—:]?\s*(.*)$"#

        for line in lines where !line.isEmpty {
            if let match = YouTubeCaptionFetcher.matches(of: linePattern, in: line).first,
               match.count > 2,
               let start = YouTubeURLParser.parseClockTimestamp(match[1]) {
                let rest = match[2].trimmingCharacters(in: .whitespaces)
                if rest.isEmpty {
                    pendingStart = start
                } else {
                    segments.append(YouTubeCaptionSegment(
                        startSeconds: Double(start), durationSeconds: 5, text: rest))
                    pendingStart = nil
                }
            } else if let start = pendingStart {
                segments.append(YouTubeCaptionSegment(
                    startSeconds: Double(start), durationSeconds: 5, text: line))
                pendingStart = nil
            }
        }
        if segments.count >= 3 {
            return (YouTubeCaptionFetcher.dedupeRolling(segments), true)
        }
        // No usable timestamps: paragraph segments, synthetic offsets.
        let paragraphs = raw.components(separatedBy: "\n\n")
            .map { $0.split(separator: " ").joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count > 20 }
        let fallback = (paragraphs.isEmpty
            ? [raw.trimmingCharacters(in: .whitespacesAndNewlines)]
            : paragraphs)
            .enumerated()
            .map { index, text in
                YouTubeCaptionSegment(startSeconds: Double(index * 60),
                                      durationSeconds: 60, text: text)
            }
            .filter { !$0.text.isEmpty }
        return (fallback, false)
    }

    // MARK: Tokenising / keywords / key sentences (extractive fallback)

    private static let stopwords: Set<String> = [
        // English
        "the", "a", "an", "and", "or", "but", "if", "then", "so", "of", "to",
        "in", "on", "at", "for", "with", "is", "are", "was", "were", "be",
        "been", "it", "its", "this", "that", "these", "those", "you", "your",
        "i", "we", "they", "he", "she", "them", "us", "me", "my", "our",
        "do", "does", "did", "have", "has", "had", "will", "would", "can",
        "could", "should", "just", "like", "get", "got", "going", "go",
        "know", "think", "really", "very", "much", "more", "what", "when",
        "where", "which", "who", "how", "all", "any", "one", "two", "out",
        "up", "down", "about", "into", "over", "after", "before", "because",
        "there", "here", "than", "too", "also", "now", "well", "yeah", "okay",
        "right", "thing", "things", "way", "lot", "bit", "make", "made",
        // Roman Hindi / Hinglish filler
        "hai", "hain", "tha", "thi", "the", "aur", "ya", "toh", "bhi", "hi",
        "nahi", "nahin", "kya", "kyun", "kaise", "kab", "kahan", "ye", "yeh",
        "wo", "woh", "is", "us", "mein", "me", "par", "se", "ko", "ka", "ki",
        "ke", "ek", "do", "teen", "bahut", "bohot", "matlab", "jaise", "aisa",
        "aisi", "aise", "hota", "hoti", "hote", "kar", "karke", "karna",
        "karo", "raha", "rahi", "rahe", "gaya", "gayi", "aap", "aapka",
        "mera", "meri", "hum", "tum", "main", "mai", "ne", "bhai", "sir",
        "accha", "acha", "theek", "bas", "phir", "abhi", "kabhi", "hamesha"
    ]

    static func tokens(in text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 && !stopwords.contains($0) }
    }

    static func keywords(in text: String, limit: Int = 12) -> [String] {
        var counts: [String: Int] = [:]
        for token in tokens(in: text) { counts[token, default: 0] += 1 }
        return counts
            .filter { $0.value >= 2 }
            .sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
            .prefix(limit)
            .map(\.key)
    }

    static func sentences(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if ".!?।".contains(character) {
                let sentence = current.trimmingCharacters(in: .whitespaces)
                if sentence.count >= 25 { result.append(sentence) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if tail.count >= 25 { result.append(tail) }
        // Caption text often has no punctuation at all; fall back to
        // fixed windows so key-sentence extraction still has material.
        if result.count < 2, text.count > 200 {
            result = stride(from: 0, to: text.count, by: 220).map { offset in
                let start = text.index(text.startIndex, offsetBy: offset)
                let end = text.index(start, offsetBy: min(220, text.count - offset))
                return String(text[start..<end]).trimmingCharacters(in: .whitespaces)
            }.filter { $0.count >= 25 }
        }
        return result
    }

    /// Cue phrases that mark a teachable claim rather than narration.
    private static let lessonCues = [
        "should", "always", "never", "important", "remember", "trick",
        "secret", "mistake", "avoid", "because", "rule", "key is",
        "make sure", "instead", "rather than", "the reason", "that's why",
        "chahiye", "hamesha", "kabhi mat", "kabhi nahi", "galti", "dhyaan",
        "yaad rakho", "isliye", "kyunki", "sabse important", "rule hai"
    ]

    static func keySentences(in text: String, keywordSet: Set<String>,
                             limit: Int) -> [String] {
        let all = sentences(in: text)
        guard !all.isEmpty else { return [] }
        let scored = all.enumerated().map { index, sentence -> (Int, Double, String) in
            let words = tokens(in: sentence)
            let keywordHits = words.filter { keywordSet.contains($0) }.count
            var score = Double(keywordHits) * 2.0
            let lowered = sentence.lowercased()
            if lessonCues.contains(where: { lowered.contains($0) }) { score += 3 }
            // Mild position bias: openings and closings carry the logic.
            if index == 0 || index == all.count - 1 { score += 0.5 }
            // Prefer readable lengths over fragments and rambles.
            if sentence.count > 240 { score -= 1 }
            return (index, score, sentence)
        }
        return scored
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .sorted { $0.0 < $1.0 }
            .map { $0.2 }
    }

    static func cappedExcerpt(_ text: String) -> String {
        let cleaned = text.split(separator: " ").joined(separator: " ")
        guard cleaned.count > excerptCap else { return cleaned }
        let cut = cleaned.prefix(excerptCap)
        if let lastSpace = cut.lastIndex(of: " ") {
            return String(cut[..<lastSpace]) + "…"
        }
        return String(cut) + "…"
    }

    /// Confidence for a lesson, from caption quality + method. Honest
    /// ladder: manual captions + LLM is the ceiling; ASR + extractive
    /// is the floor, and the reason says so.
    static func confidence(captionKind: YouTubeCaptionKind,
                           method: YouTubeSummaryMethod)
        -> (level: YouTubeConfidence, reason: String) {
        switch (captionKind, method) {
        case (.manual, .llm):
            return (.high, "manual captions, LLM-extracted")
        case (.manualPaste, .llm):
            return (.high, "transcript pasted by Jay, LLM-extracted")
        case (.manual, .extractive), (.manualPaste, .extractive):
            return (.medium, "\(captionKind.label), extractive key sentences — faithful wording, shallow selection")
        case (.autoGenerated, .llm):
            return (.medium, "auto-generated captions (recognition errors possible), LLM-extracted")
        case (.autoGenerated, .extractive):
            return (.low, "auto-generated captions (recognition errors possible), extractive key sentences — verify before applying")
        case (.unknown, _):
            return (.low, "caption source unknown — verify before applying")
        }
    }
}

// MARK: - Note builder (LLM when injected, extractive otherwise)

enum YouTubeNoteBuilder {
    /// Builds structured notes from chunks. With an LLM closure, chunks
    /// are summarised in batches and lessons parsed from its reply; any
    /// LLM failure falls back to extractive notes, labelled as such.
    /// The full transcript never leaves this function.
    static func build(metadata: YouTubeVideoMetadata,
                      track: YouTubeCaptionTrack?,
                      captionKind: YouTubeCaptionKind,
                      chunks: [YouTubeTranscriptChunk],
                      chapters: [YouTubeChapter],
                      category: YouTubeLessonCategory,
                      countryRegion: String,
                      llm: YouTubeLLMClosure?) async -> YouTubeVideoNote {
        let fullText = chunks.map(\.text).joined(separator: " ")
        let keywordList = YouTubeTranscriptAnalysis.keywords(in: fullText)
        let keywordSet = Set(keywordList)
        let language = track?.languageCode ?? "unknown"

        var method = YouTubeSummaryMethod.extractive
        var summary = ""
        var sections: [YouTubeNoteSection] = []
        var lessons: [YouTubeLesson] = []

        if let llm {
            do {
                let built = try await buildWithLLM(
                    metadata: metadata, chunks: chunks, category: category, llm: llm)
                summary = built.summary
                sections = built.sections
                lessons = built.lessons
                method = .llm
            } catch {
                // Fall through to extractive; the label will say so.
                summary = ""
            }
        }

        if method == .extractive {
            let built = buildExtractive(chunks: chunks, keywordSet: keywordSet,
                                        category: category)
            summary = built.summary
            sections = built.sections
            lessons = built.lessons
        }

        // Stamp confidence now that the method is known for certain.
        let confidence = YouTubeTranscriptAnalysis.confidence(
            captionKind: captionKind, method: method)
        for index in lessons.indices {
            lessons[index].confidence = confidence.level
            lessons[index].confidenceReason = confidence.reason
        }

        let trimmedCountry = countryRegion.trimmingCharacters(in: .whitespaces)
        return YouTubeVideoNote(
            videoID: metadata.videoID,
            url: "https://www.youtube.com/watch?v=\(metadata.videoID)",
            title: metadata.title,
            creator: metadata.creator,
            category: category,
            countryRegion: trimmedCountry.isEmpty ? "Not set" : trimmedCountry,
            captionLanguage: language,
            captionKind: captionKind,
            availableCaptionLanguages: metadata.captionTracks
                .map { "\($0.languageCode)\($0.kind == .autoGenerated ? " (auto)" : "")" },
            durationSeconds: metadata.durationSeconds,
            learnedAt: Date(),
            summary: summary,
            summaryMethod: method,
            keywords: keywordList,
            chapters: chapters,
            sections: sections,
            lessons: lessons,
            benchmark: nil)
    }

    private static func buildExtractive(
        chunks: [YouTubeTranscriptChunk],
        keywordSet: Set<String>,
        category: YouTubeLessonCategory
    ) -> (summary: String, sections: [YouTubeNoteSection], lessons: [YouTubeLesson]) {
        var sections: [YouTubeNoteSection] = []
        var lessons: [YouTubeLesson] = []
        var summarySentences: [String] = []

        for chunk in chunks {
            let keys = YouTubeTranscriptAnalysis.keySentences(
                in: chunk.text, keywordSet: keywordSet, limit: 3)
            let heading = chunk.chapterTitle
                ?? "Part \(chunk.index + 1) · \(YouTubeURLParser.clockLabel(chunk.startSeconds))"
            sections.append(YouTubeNoteSection(
                heading: heading,
                startSeconds: chunk.startSeconds,
                endSeconds: chunk.endSeconds,
                summary: keys.first ?? YouTubeTranscriptAnalysis.cappedExcerpt(chunk.text),
                keyPoints: Array(keys.dropFirst()),
                excerpt: YouTubeTranscriptAnalysis.cappedExcerpt(chunk.text)))
            if let first = keys.first, summarySentences.count < 5 {
                summarySentences.append(first)
            }
            // One lesson per chunk at most, from its strongest cue
            // sentence; narration without a cue is not dressed up as a
            // lesson.
            if let lessonSentence = keys.first(where: { sentence in
                let lowered = sentence.lowercased()
                return ["should", "always", "never", "important", "remember",
                        "mistake", "avoid", "make sure", "chahiye", "hamesha",
                        "galti", "dhyaan", "yaad rakho"]
                    .contains(where: { lowered.contains($0) })
            }) {
                lessons.append(YouTubeLesson(
                    text: lessonSentence,
                    category: category,
                    confidence: .low,  // restamped by caller
                    confidenceReason: "",
                    startSeconds: chunk.startSeconds,
                    excerpt: YouTubeTranscriptAnalysis.cappedExcerpt(lessonSentence)))
            }
        }

        let summary = summarySentences.isEmpty
            ? "Extractive notes only — key sentences per section below."
            : summarySentences.joined(separator: " ")
        return (summary, sections, lessons)
    }

    private static func buildWithLLM(
        metadata: YouTubeVideoMetadata,
        chunks: [YouTubeTranscriptChunk],
        category: YouTubeLessonCategory,
        llm: YouTubeLLMClosure
    ) async throws -> (summary: String, sections: [YouTubeNoteSection],
                        lessons: [YouTubeLesson]) {
        // Batch chunks into ~6,000-character prompts so a long video is
        // a handful of calls, not one per minute.
        var batches: [[YouTubeTranscriptChunk]] = []
        var current: [YouTubeTranscriptChunk] = []
        var currentLength = 0
        for chunk in chunks {
            if currentLength + chunk.text.count > 6000, !current.isEmpty {
                batches.append(current)
                current = []
                currentLength = 0
            }
            current.append(chunk)
            currentLength += chunk.text.count
        }
        if !current.isEmpty { batches.append(current) }

        var sections: [YouTubeNoteSection] = []
        var lessons: [YouTubeLesson] = []
        var batchSummaries: [String] = []

        for batch in batches {
            let transcript = batch.map { chunk in
                "[\(YouTubeURLParser.clockLabel(chunk.startSeconds))] \(chunk.text)"
            }.joined(separator: "\n")
            let prompt = """
            You are building personal study notes for Jay, an Indian \
            Hindi/Hinglish comedy creator, from the caption text of \
            "\(metadata.title)" by \(metadata.creator) (category: \
            \(category.label)). Summarise the LOGIC in your own words. Do \
            not reproduce the transcript; quote at most a short phrase \
            where the exact wording matters.

            Reply in exactly this shape:
            SUMMARY: <3-5 sentences on what this part teaches>
            KEY POINTS:
            - <point> [mm:ss]
            LESSONS:
            - <one actionable lesson Jay can apply to his own reels> [mm:ss]

            Caption text with timestamps:
            \(transcript)
            """
            let reply = try await llm(prompt)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !reply.isEmpty else { throw YouTubeLearningError.captionsEmpty }

            let parsed = parseLLMReply(reply)
            let first = batch[0]
            let last = batch[batch.count - 1]
            batchSummaries.append(parsed.summary)
            sections.append(YouTubeNoteSection(
                heading: first.chapterTitle
                    ?? "\(YouTubeURLParser.clockLabel(first.startSeconds))–\(YouTubeURLParser.clockLabel(last.endSeconds))",
                startSeconds: first.startSeconds,
                endSeconds: last.endSeconds,
                summary: parsed.summary,
                keyPoints: parsed.keyPoints,
                excerpt: YouTubeTranscriptAnalysis.cappedExcerpt(first.text)))
            for lesson in parsed.lessons {
                lessons.append(YouTubeLesson(
                    text: lesson.text,
                    category: category,
                    confidence: .low,  // restamped by caller
                    confidenceReason: "",
                    startSeconds: lesson.startSeconds ?? first.startSeconds,
                    excerpt: ""))
            }
        }

        let summary: String
        if batchSummaries.count == 1 {
            summary = batchSummaries[0]
        } else {
            // One consolidating pass; failure here keeps batch summaries.
            let prompt = """
            Combine these section summaries of "\(metadata.title)" into one \
            4-6 sentence summary of the video's full logic, in your own \
            words, for Jay's study notes. Reply with the summary only.

            \(batchSummaries.joined(separator: "\n\n"))
            """
            summary = (try? await llm(prompt))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                ?? batchSummaries.joined(separator: " ")
        }
        return (summary, sections, lessons)
    }

    /// Parses the SUMMARY / KEY POINTS / LESSONS shape. Tolerant of
    /// extra prose; a reply with no recognisable structure becomes the
    /// summary wholesale rather than being thrown away.
    static func parseLLMReply(_ reply: String)
        -> (summary: String, keyPoints: [String],
            lessons: [(text: String, startSeconds: Int?)]) {
        var summaryLines: [String] = []
        var keyPoints: [String] = []
        var lessons: [(String, Int?)] = []
        var mode = "summary"

        for rawLine in reply.split(separator: "\n").map(String.init) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let upper = line.uppercased()
            if upper.hasPrefix("SUMMARY:") {
                mode = "summary"
                let rest = String(line.dropFirst("SUMMARY:".count))
                    .trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { summaryLines.append(rest) }
            } else if upper.hasPrefix("KEY POINTS") {
                mode = "points"
            } else if upper.hasPrefix("LESSONS") {
                mode = "lessons"
            } else if line.hasPrefix("- ") || line.hasPrefix("• ") {
                let item = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                guard !item.isEmpty else { continue }
                if mode == "lessons" {
                    lessons.append(extractTimestamp(from: item))
                } else {
                    keyPoints.append(item)
                }
            } else if mode == "summary", !line.isEmpty {
                summaryLines.append(line)
            }
        }
        let summary = summaryLines.joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return (summary.isEmpty ? reply : summary, keyPoints, lessons)
    }

    /// Pulls a trailing [mm:ss] / [h:mm:ss] citation out of a line.
    static func extractTimestamp(from line: String) -> (text: String, startSeconds: Int?) {
        let pattern = #"\[(\d{1,2}:\d{2}(?::\d{2})?)\]\s*$"#
        guard let match = YouTubeCaptionFetcher.matches(of: pattern, in: line).first,
              match.count > 1,
              let seconds = YouTubeURLParser.parseClockTimestamp(match[1])
        else { return (line, nil) }
        let text = line.replacingOccurrences(of: "[\(match[1])]", with: "")
            .trimmingCharacters(in: .whitespaces)
        return (text, seconds)
    }
}

// MARK: - Store: persistence, learning, search, Q&A, benchmark, apply

@MainActor
final class YouTubeLearningStore: ObservableObject {
    static let shared = YouTubeLearningStore()

    @Published var notes: [YouTubeVideoNote] = []
    @Published var statusLine: String =
        "YouTube learning ready, sir. Link dijiye, “ye video seekho” boliye."
    @Published var isWorking: Bool = false
    /// 0...1 with a stage label, for the progress bar.
    @Published var progress: Double = 0
    @Published var progressStage: String = ""

    /// Coordinator injects a real LLM route here when one exists.
    /// Nil = extractive notes, labelled as such. Never a paid API
    /// assumption; Muse escalation below is the deep-answer path.
    var llm: YouTubeLLMClosure?
    /// Coordinator wires this to the Muse relay (CommandRouter's
    /// send-to-Muse path). Receives a ready-to-send notes pack.
    var onEscalateToClaude: ((String) -> Void)?

    private let directoryURL: URL
    private var notesURL: URL { directoryURL.appendingPathComponent("notes.json") }
    private var fetcher = YouTubeCaptionFetcher()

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
                .appendingPathComponent("youtube-learning", isDirectory: true)
        }
        load()
    }

    // MARK: Persistence

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directoryURL,
                                                 withIntermediateDirectories: true)
    }

    private func load() {
        ensureDirectory()
        guard let data = try? Data(contentsOf: notesURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([YouTubeVideoNote].self, from: data) {
            notes = decoded.sorted { $0.learnedAt > $1.learnedAt }
            if !notes.isEmpty {
                statusLine = "Sir, \(notes.count) video(s) ke notes yaad hain. “Us video me kya tha” poochhiye."
            }
        } else {
            // Corrupt file is left untouched for inspection, like the
            // learning core does; Jarvis starts empty and says so.
            statusLine = "Sir, notes.json padh nahi paya — file waisi ki waisi rakhi hai, delete nahi ki. Naye notes yahin se shuru honge."
        }
    }

    private func save() {
        ensureDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(notes)
            try data.write(to: notesURL, options: [.atomic])
        } catch {
            statusLine = "Notes save nahi ho paye, sir: \(error.localizedDescription)"
        }
    }

    private func setProgress(_ fraction: Double, _ stage: String) {
        progress = fraction
        progressStage = stage
    }

    // MARK: Learning a video

    /// Full pipeline: parse URL -> watch page -> caption track ->
    /// segments -> chapters/chunks -> structured notes -> store +
    /// LearningCore memory. Re-learning the same video replaces its
    /// note (applied-profile marks are carried over).
    @discardableResult
    func learn(urlString: String,
               category: YouTubeLessonCategory? = nil,
               countryRegion: String = "",
               preferredLanguages: [String] = ["en", "hi"]) async throws -> YouTubeVideoNote {
        guard !isWorking else { throw YouTubeLearningError.alreadyWorking }
        guard let ref = YouTubeURLParser.parse(urlString) else {
            throw YouTubeLearningError.invalidURL(urlString)
        }
        isWorking = true
        defer { isWorking = false; setProgress(0, "") }

        setProgress(0.1, "Video page khol raha hoon…")
        fetcher.preferredLanguages = preferredLanguages
        let metadata = try await fetcher.fetchMetadata(videoID: ref.videoID)

        setProgress(0.3, "Caption track dhoondh raha hoon…")
        guard let track = fetcher.chooseTrack(from: metadata.captionTracks) else {
            throw YouTubeLearningError.noCaptions(title: metadata.title)
        }
        let segments = try await fetcher.fetchSegments(track: track)
        guard !segments.isEmpty else { throw YouTubeLearningError.captionsEmpty }

        setProgress(0.55, "Chapters aur chunks bana raha hoon…")
        let chapters = YouTubeTranscriptAnalysis.chapters(
            fromDescription: metadata.description)
        let chunks = YouTubeTranscriptAnalysis.chunk(segments: segments,
                                                     chapters: chapters)
        guard !chunks.isEmpty else { throw YouTubeLearningError.captionsEmpty }

        setProgress(0.75, llm == nil
            ? "Extractive notes bana raha hoon (key sentences)…"
            : "LLM se structured notes banwa raha hoon…")
        let note = await YouTubeNoteBuilder.build(
            metadata: metadata,
            track: track,
            captionKind: track.kind,
            chunks: chunks,
            chapters: chapters,
            category: category ?? YouTubeLessonCategory.guessed(fromTitle: metadata.title),
            countryRegion: countryRegion,
            llm: llm)

        setProgress(0.95, "Notes save kar raha hoon…")
        let stored = store(note)
        statusLine = "Seekh liya, sir: “\(stored.title)” (\(stored.creator), \(stored.category.label), \(stored.countryRegion)). \(stored.lessons.count) lessons, \(stored.sections.count) sections — \(stored.qualityLabel)."
        return stored
    }

    /// Manual fallback when captions are absent or the page shape
    /// changed: Jay pastes a transcript (YouTube's own transcript panel
    /// copy works). Title/creator come from oEmbed when a link is
    /// given; timestamps are real only if the paste carries them.
    @discardableResult
    func learnFromManualTranscript(urlString: String,
                                   transcript: String,
                                   category: YouTubeLessonCategory = .other,
                                   countryRegion: String = "") async throws -> YouTubeVideoNote {
        guard !isWorking else { throw YouTubeLearningError.alreadyWorking }
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 40 else {
            throw YouTubeLearningError.emptyTranscriptPaste
        }
        isWorking = true
        defer { isWorking = false; setProgress(0, "") }
        setProgress(0.3, "Pasted transcript padh raha hoon…")

        let ref = YouTubeURLParser.parse(urlString)
        var title = "Pasted transcript"
        var creator = "Unknown creator"
        if let ref, let oembed = await fetcher.fetchOEmbedTitleCreator(videoID: ref.videoID) {
            title = oembed.title
            creator = oembed.creator
        }
        let parsed = YouTubeTranscriptAnalysis.segments(fromPastedTranscript: trimmed)
        guard !parsed.segments.isEmpty else {
            throw YouTubeLearningError.emptyTranscriptPaste
        }
        let chunks = YouTubeTranscriptAnalysis.chunk(segments: parsed.segments,
                                                     chapters: [])
        let metadata = YouTubeVideoMetadata(
            videoID: ref?.videoID ?? "manual-\(UUID().uuidString.prefix(8))",
            title: title, creator: creator, durationSeconds: nil,
            description: "", captionTracks: [])
        setProgress(0.7, "Notes bana raha hoon…")
        var note = await YouTubeNoteBuilder.build(
            metadata: metadata, track: nil, captionKind: .manualPaste,
            chunks: chunks, chapters: [], category: category,
            countryRegion: countryRegion, llm: llm)
        if !parsed.timestampsReal {
            note.summary += " (Note: pasted transcript me timestamps nahi the, section times approximate hain.)"
        }
        let stored = store(note)
        statusLine = "Pasted transcript se seekh liya, sir: “\(stored.title)”. \(stored.lessons.count) lessons note kiye."
        return stored
    }

    /// Upserts by videoID, carries applied marks across a re-learn, and
    /// writes one LearningCore memory so "kya seekha" surfaces it.
    private func store(_ note: YouTubeVideoNote) -> YouTubeVideoNote {
        var stored = note
        if let index = notes.firstIndex(where: { $0.videoID == note.videoID }) {
            let old = notes[index]
            stored.id = old.id
            for lessonIndex in stored.lessons.indices {
                if let match = old.lessons.first(where: { $0.text == stored.lessons[lessonIndex].text }) {
                    stored.lessons[lessonIndex].appliedToProfiles = match.appliedToProfiles
                }
            }
            if stored.countryRegion == "Not set" {
                stored.countryRegion = old.countryRegion
            }
            notes[index] = stored
        } else {
            notes.insert(stored, at: 0)
        }
        notes.sort { $0.learnedAt > $1.learnedAt }
        save()

        let topLessons = stored.lessons.prefix(3).map(\.text).joined(separator: " | ")
        LearningStore.shared.recordFeedback(
            topic: "YouTube seekha: \(stored.title)",
            liked: true,
            note: "\(stored.creator) · \(stored.category.label) · \(stored.countryRegion). "
                + (topLessons.isEmpty ? stored.summary : topLessons))
        return stored
    }

    func deleteNote(_ id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        let removed = notes.remove(at: index)
        save()
        statusLine = "Notes delete kar diye, sir: “\(removed.title)”."
    }

    func retag(noteID: UUID, category: YouTubeLessonCategory, countryRegion: String) {
        guard let index = notes.firstIndex(where: { $0.id == noteID }) else { return }
        notes[index].category = category
        let trimmed = countryRegion.trimmingCharacters(in: .whitespaces)
        notes[index].countryRegion = trimmed.isEmpty ? "Not set" : trimmed
        save()
    }

    // MARK: Search over notes (voice: "us video me kya tha")

    /// Full-text search over titles, creators, tags, keywords,
    /// summaries, sections and lessons. Hits carry timestamp deep
    /// links back into the video.
    func search(_ query: String, limit: Int = 12) -> [YouTubeSearchHit] {
        let queryTokens = YouTubeTranscriptAnalysis.tokens(in: query)
        let phrase = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !queryTokens.isEmpty || phrase.count >= 3 else { return [] }
        var hits: [YouTubeSearchHit] = []

        func score(text: String, weight: Double) -> Double {
            let lowered = text.lowercased()
            var value = 0.0
            for token in queryTokens where lowered.contains(token) {
                value += weight
            }
            if phrase.count >= 4, lowered.contains(phrase) { value += weight * 3 }
            return value
        }

        for note in notes {
            let headerScore = score(text: note.title, weight: 3)
                + score(text: note.creator, weight: 2)
                + score(text: note.category.label, weight: 2)
                + score(text: note.countryRegion, weight: 2)
                + score(text: note.keywords.joined(separator: " "), weight: 2)
                + score(text: note.summary, weight: 1.5)
            if headerScore > 0 {
                hits.append(YouTubeSearchHit(
                    noteID: note.id, videoTitle: note.title, creator: note.creator,
                    category: note.category, countryRegion: note.countryRegion,
                    startSeconds: 0,
                    snippet: YouTubeTranscriptAnalysis.cappedExcerpt(note.summary),
                    deepLink: note.deepLink(atSeconds: 0),
                    score: headerScore))
            }
            for section in note.sections {
                let value = score(text: section.heading + " " + section.summary
                                  + " " + section.keyPoints.joined(separator: " ")
                                  + " " + section.excerpt, weight: 1)
                guard value > 0 else { continue }
                hits.append(YouTubeSearchHit(
                    noteID: note.id, videoTitle: note.title, creator: note.creator,
                    category: note.category, countryRegion: note.countryRegion,
                    startSeconds: section.startSeconds,
                    snippet: YouTubeTranscriptAnalysis.cappedExcerpt(
                        section.summary.isEmpty ? section.excerpt : section.summary),
                    deepLink: note.deepLink(atSeconds: section.startSeconds),
                    score: value))
            }
            for lesson in note.lessons {
                let value = score(text: lesson.text, weight: 2)
                guard value > 0 else { continue }
                let start = lesson.startSeconds ?? 0
                hits.append(YouTubeSearchHit(
                    noteID: note.id, videoTitle: note.title, creator: note.creator,
                    category: note.category, countryRegion: note.countryRegion,
                    startSeconds: start,
                    snippet: "Lesson (\(lesson.confidence.label)): \(lesson.text)",
                    deepLink: note.deepLink(atSeconds: start),
                    score: value))
            }
        }
        return Array(hits.sorted { $0.score > $1.score }.prefix(limit))
    }

    /// Most recent note, optionally filtered — "us video" usually means
    /// the last one Jay taught Jarvis.
    func latestNote(category: YouTubeLessonCategory? = nil) -> YouTubeVideoNote? {
        notes.first(where: { category == nil || $0.category == category })
    }

    // MARK: Q&A over notes

    /// Retrieve-then-answer: top note sections/lessons are the only
    /// evidence. With an LLM, it answers from those excerpts with
    /// citations; without, the answer is assembled extractively from
    /// the matched key sentences and labelled. Deep/best-answer
    /// questions escalate to Muse with a notes pack instead.
    func answer(question: String, noteID: UUID? = nil) async -> YouTubeAnswer {
        if Self.isDeepQuestion(question), onEscalateToClaude != nil {
            let pack = claudeNotesPack(question: question, noteID: noteID)
            onEscalateToClaude?(pack)
            return YouTubeAnswer(
                text: "Sir, ye deep sawaal hai — notes pack ke saath Muse ko bhej diya hai, wahi best answer dega.",
                citations: Array(search(question, limit: 5)),
                method: .escalatedToClaude,
                needsEscalation: false)
        }

        var hits = search(question, limit: 8)
        if let noteID {
            hits = hits.filter { $0.noteID == noteID }
        }
        guard !hits.isEmpty else {
            return YouTubeAnswer(
                text: "Sir, seekhe hue notes me iska jawab nahi mila. Video seekh kar phir poochhiye, ya boliye to Muse ko bhej dun.",
                citations: [],
                method: .notInNotes,
                needsEscalation: true)
        }

        if let llm {
            let evidence = hits.prefix(6).map { hit in
                "- [\(hit.videoTitle) @ \(YouTubeURLParser.clockLabel(hit.startSeconds))] \(hit.snippet)"
            }.joined(separator: "\n")
            let prompt = """
            Answer Jay's question using ONLY these excerpts from his \
            YouTube study notes. Cite as [video title @ mm:ss]. If the \
            excerpts don't answer it, say so plainly. Answer in Hinglish, \
            briefly.

            Question: \(question)

            Note excerpts:
            \(evidence)
            """
            if let reply = try? await llm(prompt),
               !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return YouTubeAnswer(text: reply.trimmingCharacters(in: .whitespacesAndNewlines),
                                     citations: hits,
                                     method: .llm,
                                     needsEscalation: false)
            }
        }

        // Extractive answer: the matched sentences themselves, cited.
        let lines = hits.prefix(4).map { hit in
            "• \(hit.snippet) [\(hit.videoTitle) @ \(YouTubeURLParser.clockLabel(hit.startSeconds))]"
        }
        return YouTubeAnswer(
            text: "Sir, notes ke basis par (extractive — matched lines hi jawab hain):\n"
                + lines.joined(separator: "\n"),
            citations: hits,
            method: .extractive,
            needsEscalation: Self.isDeepQuestion(question))
    }

    /// Heuristic: strategy / comparison / why / best-answer questions
    /// deserve Muse, not keyword matching.
    static func isDeepQuestion(_ question: String) -> Bool {
        let lowered = question.lowercased()
        let cues = ["kyun", "why", "compare", "comparison", "versus", " vs ",
                    "best", "sabse achha", "sabse accha", "strategy",
                    "kaise apply", "apply kaise", "mere liye", "for my",
                    "analyse", "analyze", "deep", "detail me", "samjhao",
                    "difference", "farak", "benchmark", "gap"]
        if cues.contains(where: { lowered.contains($0) }) { return true }
        return question.split(separator: " ").count >= 14
    }

    /// Compact pack for Muse: question + relevant summaries, lessons
    /// and short cited excerpts only. Capped so escalation never ships
    /// a transcript.
    func claudeNotesPack(question: String, noteID: UUID? = nil) -> String {
        var relevant = search(question, limit: 6)
        if let noteID { relevant = relevant.filter { $0.noteID == noteID } }
        let scopedNotes: [YouTubeVideoNote]
        if let noteID, let note = notes.first(where: { $0.id == noteID }) {
            scopedNotes = [note]
        } else {
            var seen: Set<UUID> = []
            var orderedIDs: [UUID] = []
            for hit in relevant where !seen.contains(hit.noteID) {
                seen.insert(hit.noteID)
                orderedIDs.append(hit.noteID)
            }
            scopedNotes = orderedIDs.prefix(3).compactMap { id in
                notes.first(where: { $0.id == id })
            }
        }
        // Fallback: latest notes, so Muse still gets context.
        let packNotes = scopedNotes.isEmpty ? Array(notes.prefix(2)) : scopedNotes

        var lines: [String] = [
            "Jay ka sawaal: \(question)",
            "",
            "Neeche Jarvis ke YouTube study notes hain (summaries + short cited excerpts). Inhi ke basis par best answer do, timestamps cite karo, aur Jay ke Hinglish comedy reels par apply karke batao. Jo notes me nahi hai, use guess mat karo — saaf bolo.",
            ""
        ]
        for note in packNotes {
            lines.append("## \(note.title) — \(note.creator) · \(note.category.label) · \(note.countryRegion)")
            lines.append("Link: \(note.url) · Notes quality: \(note.qualityLabel)")
            lines.append("Summary: \(note.summary)")
            if !note.lessons.isEmpty {
                lines.append("Lessons:")
                for lesson in note.lessons.prefix(8) {
                    let stamp = lesson.startSeconds
                        .map { " [\(YouTubeURLParser.clockLabel($0))]" } ?? ""
                    lines.append("- (\(lesson.confidence.label)) \(lesson.text)\(stamp)")
                }
            }
            lines.append("")
        }
        if !relevant.isEmpty {
            lines.append("Sawaal se matched excerpts:")
            for hit in relevant.prefix(6) {
                lines.append("- [\(hit.videoTitle) @ \(YouTubeURLParser.clockLabel(hit.startSeconds))] \(hit.snippet)")
            }
        }
        var pack = lines.joined(separator: "\n")
        if pack.count > 9000 {
            pack = String(pack.prefix(9000)) + "\n…(pack capped)"
        }
        return pack
    }

    // MARK: Benchmark: Jay's style vs a reference

    /// Compares one reference's lessons against Jay's current style
    /// notes (LearningCore edit-style + feedback memories, or an
    /// explicit list from the coordinator). Keyword overlap decides
    /// aligned vs gap; an LLM, when present, adds a narrative. The
    /// method is labelled — overlap is not understanding.
    @discardableResult
    func benchmark(noteID: UUID, jayStyleNotes: [String]? = nil) async -> YouTubeBenchmark? {
        guard let index = notes.firstIndex(where: { $0.id == noteID }) else { return nil }
        let note = notes[index]
        let styleNotes = jayStyleNotes ?? Self.currentJayStyleNotes()
        let styleTokens = Set(styleNotes.flatMap {
            YouTubeTranscriptAnalysis.tokens(in: $0)
        })

        var aligned: [String] = []
        var gaps: [String] = []
        for lesson in note.lessons {
            let lessonTokens = Set(YouTubeTranscriptAnalysis.tokens(in: lesson.text))
            let overlap = lessonTokens.intersection(styleTokens).count
            if overlap >= 2 {
                aligned.append(lesson.text)
            } else {
                gaps.append(lesson.text)
            }
        }
        if note.lessons.isEmpty {
            gaps = note.sections.prefix(4).map(\.summary).filter { !$0.isEmpty }
        }

        var nextActions: [String] = gaps.prefix(4).map { gap in
            "Agli reel me try kijiye: \(YouTubeTranscriptAnalysis.cappedExcerpt(gap)) — phir Jarvis ko pasand/na-pasand bataiye, style note update ho jayega."
        }
        if styleNotes.isEmpty {
            nextActions.insert(
                "Sir, aapke current style notes khaali hain — pehle kuch edits par feedback dijiye, tabhi benchmark sach me compare karega.",
                at: 0)
        }
        if gaps.isEmpty, !aligned.isEmpty {
            nextActions = ["Sir, is reference ki lessons aapke style se already milti hain. Agla level: kisi aur country/category ke best creator se compare kijiye."]
        }

        var narrative = ""
        var method = "keyword overlap (Jay's style notes vs reference lessons)"
        if let llm {
            let prompt = """
            Benchmark Jay (Indian Hinglish comedy creator) against this \
            reference. Jay's current style notes: \
            \(styleNotes.joined(separator: " | ")). Reference: \
            "\(note.title)" by \(note.creator) (\(note.countryRegion), \
            \(note.category.label)). Its lessons: \
            \(note.lessons.map(\.text).joined(separator: " | ")). \
            In 4-6 Hinglish sentences: where Jay already matches, the \
            biggest gaps, and the single highest-leverage next step. \
            Base it only on the above; if Jay's style notes are empty, \
            say the comparison is one-sided.
            """
            if let reply = try? await llm(prompt),
               !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                narrative = reply.trimmingCharacters(in: .whitespacesAndNewlines)
                method = "LLM narrative + keyword overlap"
            }
        }

        let result = YouTubeBenchmark(
            comparedAt: Date(),
            referenceTitle: note.title,
            creator: note.creator,
            countryRegion: note.countryRegion,
            category: note.category,
            jayCurrentStyle: styleNotes,
            alreadyAligned: aligned,
            gaps: gaps,
            nextActions: nextActions,
            method: method,
            narrative: narrative)
        notes[index].benchmark = result
        save()
        statusLine = "Benchmark ready, sir: “\(note.title)” ke against \(gaps.count) gap(s), \(aligned.count) already aligned (\(method))."
        return result
    }

    /// Jay's current style, from the learning core's own memories.
    static func currentJayStyleNotes() -> [String] {
        LearningStore.shared.memories
            .filter { $0.kind == .editStyleNote || $0.kind == .feedback }
            .prefix(12)
            .map { "\($0.title): \($0.detail)" }
    }

    /// Library-level view: lessons per category/country, so Jay can
    /// see which international references he has actually studied.
    func libraryBreakdown() -> [(category: YouTubeLessonCategory, country: String, count: Int)] {
        var counts: [String: (YouTubeLessonCategory, String, Int)] = [:]
        for note in notes {
            let key = "\(note.category.rawValue)|\(note.countryRegion)"
            if var existing = counts[key] {
                existing.2 += 1
                counts[key] = existing
            } else {
                counts[key] = (note.category, note.countryRegion, 1)
            }
        }
        return counts.values
            .map { (category: $0.0, country: $0.1, count: $0.2) }
            .sorted { $0.count > $1.count }
    }

    // MARK: Apply a lesson to a profile

    /// Jay's explicit tap: writes the lesson into LearningCore as an
    /// edit-style (or creative-profile) note, so future edit plans and
    /// feedback loops carry it. Nothing auto-applies.
    func applyLesson(noteID: UUID, lessonID: UUID,
                     profileName: String, creative: Bool = false) {
        guard let noteIndex = notes.firstIndex(where: { $0.id == noteID }),
              let lessonIndex = notes[noteIndex].lessons.firstIndex(where: { $0.id == lessonID })
        else { return }
        let note = notes[noteIndex]
        let lesson = note.lessons[lessonIndex]
        let profile = profileName.trimmingCharacters(in: .whitespaces)
        let effectiveProfile = creative
            ? "creative-\(profile.isEmpty ? "general" : profile)"
            : (profile.isEmpty ? "reel-edit" : profile)
        LearningStore.shared.recordEditFeedback(
            profileName: effectiveProfile,
            note: "YouTube lesson (\(note.creator), \(note.countryRegion), \(lesson.confidence.label) confidence): \(lesson.text)",
            liked: true)
        if !notes[noteIndex].lessons[lessonIndex].appliedToProfiles.contains(effectiveProfile) {
            notes[noteIndex].lessons[lessonIndex].appliedToProfiles.append(effectiveProfile)
        }
        save()
        statusLine = "Lesson apply kar diya, sir — profile “\(effectiveProfile)” me note ho gaya."
    }

    // MARK: Voice intent ("ye video seekho" / "us video me kya tha")

    enum VoiceIntent {
        case learn(url: String)
        case recall(query: String)
        case question(String)
        case none
    }

    /// Classifies a transcript for the coordinator's router. Learn
    /// needs a link in the utterance (or the coordinator passes the
    /// clipboard link); recall/question work off stored notes.
    static func voiceIntent(from transcript: String) -> VoiceIntent {
        let lowered = transcript.lowercased()
        let learnCues = ["ye video seekho", "yeh video seekho", "video seekho",
                         "is video ko seekho", "learn this video",
                         "learn from this video", "video se seekho"]
        if learnCues.contains(where: { lowered.contains($0) }) {
            if let ref = YouTubeURLParser.parse(transcript) {
                return .learn(url: ref.canonicalURL.absoluteString)
            }
            return .learn(url: "")
        }
        let recallCues = ["us video me kya tha", "us video mein kya tha",
                          "video me kya tha", "video mein kya tha",
                          "seekhe hue video", "what was in that video",
                          "video ke notes"]
        if recallCues.contains(where: { lowered.contains($0) }) {
            // Whatever remains after the cue is the topic, if anything.
            var topic = lowered
            for cue in recallCues {
                topic = topic.replacingOccurrences(of: cue, with: " ")
            }
            topic = topic.replacingOccurrences(of: "jarvis", with: " ")
                .split(separator: " ").joined(separator: " ")
            return .recall(query: topic)
        }
        if lowered.contains("video") || lowered.contains("lesson") {
            return .question(transcript)
        }
        return .none
    }

    /// One-call handler for the router: returns the line Jarvis should
    /// speak. Learning with no link in the utterance asks for the link
    /// (coordinator may retry with a clipboard URL).
    func handleVoiceCommand(_ transcript: String,
                            clipboardURL: String? = nil) async -> String {
        switch Self.voiceIntent(from: transcript) {
        case .learn(let url):
            let target = url.isEmpty ? (clipboardURL ?? "") : url
            guard !target.isEmpty else {
                return "Sir, link bhej dijiye — paste karke “ye video seekho” boliye, main notes bana dunga."
            }
            do {
                let note = try await learn(urlString: target)
                return "Seekh liya, sir: “\(note.title)” by \(note.creator). \(note.lessons.count) lessons note kiye hain. Poochhiye, “us video me kya tha”."
            } catch {
                return (error as? LocalizedError)?.errorDescription
                    ?? "Sir, video seekh nahi paya: \(error.localizedDescription)"
            }
        case .recall(let query):
            if query.split(separator: " ").count >= 2 {
                let hits = search(query, limit: 3)
                if let top = hits.first {
                    return "Sir, “\(top.videoTitle)” me \(YouTubeURLParser.clockLabel(top.startSeconds)) par: \(top.snippet)"
                }
            }
            guard let latest = latestNote() else {
                return "Sir, abhi koi video seekha hi nahi hai. Link dijiye, pehle seekhta hoon."
            }
            let lessons = latest.lessons.prefix(2).map(\.text).joined(separator: " ")
            return "Sir, last seekha video “\(latest.title)” (\(latest.creator)) tha. \(latest.summary) \(lessons)"
        case .question(let question):
            let result = await answer(question: question)
            return result.text
        case .none:
            return ""
        }
    }
}

// MARK: - SwiftUI panel (HUD)
//
// Paste link -> seekho -> notes. Search and ask over notes, apply
// lessons to edit/creative profiles, benchmark against Jay's style,
// escalate deep questions to Muse. Palette matches LearningCore.

struct YouTubeLearningView: View {
    @ObservedObject var store: YouTubeLearningStore

    @State private var linkText: String = ""
    @State private var category: YouTubeLessonCategory = .other
    @State private var countryText: String = ""
    @State private var searchText: String = ""
    @State private var searchHits: [YouTubeSearchHit] = []
    @State private var questionText: String = ""
    @State private var answerText: String = ""
    @State private var manualTranscript: String = ""
    @State private var showManualPaste: Bool = false
    @State private var profileText: String = ""
    @State private var expandedNoteID: UUID?

    private let cyan = Color(red: 0.20, green: 0.85, blue: 1.0)
    private let background = Color(red: 0.01, green: 0.05, blue: 0.10)

    init(store: YouTubeLearningStore) {
        _store = ObservedObject(wrappedValue: store)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                learnPanel
                if store.isWorking {
                    progressPanel
                }
                searchPanel
                askPanel
                notesPanel
            }
            .padding(18)
        }
        .background(background)
        .foregroundStyle(.white)
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("YOUTUBE LEARNING")
                .font(.system(size: 20, weight: .bold, design: .monospaced))
                .foregroundStyle(cyan)
            Text(store.statusLine)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            Text("Sir, sach ye hai: main video ke captions se personal notes banata hoon — video download ya redistribute kabhi nahi hota, full transcript store nahi hota, sirf summaries, lessons aur chhote timestamped excerpts. Captions na hon ya sirf visual content ho to main saaf bol dunga.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var learnPanel: some View {
        panel {
            sectionTitle("YE VIDEO SEEKHO")
            TextField("YouTube link paste kijiye (watch / Shorts / youtu.be)",
                      text: $linkText)
                .textFieldStyle(.roundedBorder)
                .foregroundStyle(.black)
            HStack(spacing: 10) {
                Picker("Category", selection: $category) {
                    ForEach(YouTubeLessonCategory.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                .frame(maxWidth: 220)
                TextField("Country / region (e.g. USA, Japan, India)",
                          text: $countryText)
                    .textFieldStyle(.roundedBorder)
                    .foregroundStyle(.black)
            }
            Text("Category title se guess hoti hai agar aap Other chhod dein; country main guess nahi karta — best-in-world reference hai to tag aap hi kijiye.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Seekho") {
                    let link = linkText
                    let chosen = category
                    let country = countryText
                    Task { @MainActor in
                        do {
                            _ = try await store.learn(
                                urlString: link,
                                category: chosen == .other ? nil : chosen,
                                countryRegion: country)
                        } catch {
                            store.statusLine = (error as? LocalizedError)?
                                .errorDescription ?? error.localizedDescription
                            showManualPaste = true
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(cyan)
                .disabled(store.isWorking || linkText.isEmpty)

                Button(showManualPaste ? "Manual paste band karo"
                                       : "Captions nahi? Transcript paste karo") {
                    showManualPaste.toggle()
                }
                .buttonStyle(.bordered)
                .tint(cyan)
            }
            if showManualPaste {
                Text("YouTube video ke neeche “…more → Open transcript” se copy karke yahan paste kijiye. Timestamps saath aaye to deep links exact rahenge.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $manualTranscript)
                    .frame(minHeight: 110)
                    .foregroundStyle(.black)
                    .cornerRadius(6)
                Button("Pasted transcript se seekho") {
                    let link = linkText
                    let text = manualTranscript
                    let chosen = category
                    let country = countryText
                    Task { @MainActor in
                        do {
                            _ = try await store.learnFromManualTranscript(
                                urlString: link, transcript: text,
                                category: chosen, countryRegion: country)
                        } catch {
                            store.statusLine = (error as? LocalizedError)?
                                .errorDescription ?? error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(cyan)
                .disabled(store.isWorking || manualTranscript.isEmpty)
            }
        }
    }

    private var progressPanel: some View {
        panel {
            sectionTitle("SEEKH RAHA HOON…")
            ProgressView(value: store.progress)
                .tint(cyan)
            Text(store.progressStage)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    private var searchPanel: some View {
        panel {
            sectionTitle("NOTES ME DHOONDHO — “US VIDEO ME KYA THA”")
            HStack(spacing: 10) {
                TextField("Topic, creator, category ya country…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .foregroundStyle(.black)
                    .onSubmit { searchHits = store.search(searchText) }
                Button("Dhoondho") { searchHits = store.search(searchText) }
                    .buttonStyle(.bordered)
                    .tint(cyan)
            }
            ForEach(searchHits) { hit in
                HStack(alignment: .top, spacing: 8) {
                    Button(YouTubeURLParser.clockLabel(hit.startSeconds)) {
                        NSWorkspace.shared.open(hit.deepLink)
                    }
                    .buttonStyle(.bordered)
                    .tint(cyan)
                    .help("Video me exact moment kholo")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(hit.videoTitle) · \(hit.creator) · \(hit.category.label) · \(hit.countryRegion)")
                            .font(.system(size: 11, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(hit.snippet)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
            }
            if !searchText.isEmpty, searchHits.isEmpty {
                Text("Notes me kuch nahi mila, sir. Dusra shabd try kijiye ya video seekh kar phir poochhiye.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
            }
        }
    }

    private var askPanel: some View {
        panel {
            sectionTitle("NOTES SE SAWAAL")
            TextField("e.g. hook ke baare me kya seekha tha?", text: $questionText)
                .textFieldStyle(.roundedBorder)
                .foregroundStyle(.black)
            HStack(spacing: 10) {
                Button("Jawab do") {
                    let question = questionText
                    Task { @MainActor in
                        let result = await store.answer(question: question)
                        answerText = result.text
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(cyan)
                .disabled(questionText.isEmpty)
                Button("Deep answer Muse se") {
                    let question = questionText
                    if let escalate = store.onEscalateToClaude {
                        escalate(store.claudeNotesPack(question: question))
                        answerText = "Notes pack Muse ko bhej diya, sir — wahi deep answer dega."
                    } else {
                        answerText = "Sir, Muse route abhi wired nahi hai (coordinator integration pending). Notes pack ready hai, route judte hi bhej dunga."
                    }
                }
                .buttonStyle(.bordered)
                .tint(cyan)
                .disabled(questionText.isEmpty)
            }
            if !answerText.isEmpty {
                Text(answerText)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private var notesPanel: some View {
        panel {
            sectionTitle("SEEKHE HUE VIDEOS (\(store.notes.count))")
            if store.notes.isEmpty {
                Text("Abhi kuch nahi seekha, sir. Upar link paste karke “Seekho” dabaiye — best-in-world references se shuru kijiye, category aur country tag ke saath.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                let breakdown = store.libraryBreakdown()
                if !breakdown.isEmpty {
                    Text(breakdown.map {
                        "\($0.category.label) · \($0.country): \($0.count)"
                    }.joined(separator: "   "))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(cyan.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Text("Apply profile:")
                        .font(.system(size: 12))
                    TextField("reel-edit (default)", text: $profileText)
                        .textFieldStyle(.roundedBorder)
                        .foregroundStyle(.black)
                        .frame(maxWidth: 220)
                }
                ForEach(store.notes) { note in
                    noteRow(note)
                    if note.id != store.notes.last?.id {
                        Divider().background(cyan.opacity(0.25))
                    }
                }
            }
        }
    }

    private func noteRow(_ note: YouTubeVideoNote) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.title)
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(note.creator) · \(note.category.label) · \(note.countryRegion)"
                         + (note.durationSeconds.map {
                             " · \(YouTubeURLParser.clockLabel($0))"
                           } ?? ""))
                        .font(.system(size: 11))
                        .foregroundStyle(cyan.opacity(0.9))
                    Text(note.qualityLabel)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                Button(expandedNoteID == note.id ? "Band karo" : "Notes kholo") {
                    expandedNoteID = expandedNoteID == note.id ? nil : note.id
                }
                .buttonStyle(.bordered)
                .tint(cyan)
                Button {
                    store.deleteNote(note.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .tint(.white.opacity(0.7))
                .help("Ye notes delete karo")
                .accessibilityLabel("Delete notes for \(note.title)")
            }
            Text(note.summary)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)

            if expandedNoteID == note.id {
                expandedNote(note)
            }
        }
        .padding(.vertical, 6)
    }

    private func expandedNote(_ note: YouTubeVideoNote) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !note.keywords.isEmpty {
                Text("Keywords: \(note.keywords.joined(separator: ", "))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !note.chapters.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    sectionTitle("CHAPTERS")
                    ForEach(note.chapters, id: \.startSeconds) { chapter in
                        Button("\(YouTubeURLParser.clockLabel(chapter.startSeconds))  \(chapter.title)") {
                            NSWorkspace.shared.open(
                                note.deepLink(atSeconds: chapter.startSeconds))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(cyan)
                        .font(.system(size: 12))
                    }
                }
            }
            if !note.lessons.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    sectionTitle("LESSONS")
                    ForEach(note.lessons) { lesson in
                        lessonRow(note: note, lesson: lesson)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("SECTIONS")
                ForEach(note.sections) { section in
                    HStack(alignment: .top, spacing: 8) {
                        Button(YouTubeURLParser.clockLabel(section.startSeconds)) {
                            NSWorkspace.shared.open(
                                note.deepLink(atSeconds: section.startSeconds))
                        }
                        .buttonStyle(.bordered)
                        .tint(cyan)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(section.heading)
                                .font(.system(size: 12, weight: .semibold))
                            Text(section.summary)
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(section.keyPoints, id: \.self) { point in
                                Text("• \(point)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer()
                    }
                }
            }
            benchmarkBlock(note)
        }
        .padding(.leading, 4)
    }

    private func lessonRow(note: YouTubeVideoNote, lesson: YouTubeLesson) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                Text(lesson.confidence.label)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(lesson.confidence == .high ? cyan
                                     : lesson.confidence == .medium
                                        ? .yellow : .orange)
                Text(lesson.text)
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if let start = lesson.startSeconds {
                    Button(YouTubeURLParser.clockLabel(start)) {
                        NSWorkspace.shared.open(note.deepLink(atSeconds: start))
                    }
                    .buttonStyle(.bordered)
                    .tint(cyan)
                }
            }
            Text(lesson.confidenceReason)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.5))
            if !lesson.appliedToProfiles.isEmpty {
                Text("Applied: \(lesson.appliedToProfiles.joined(separator: ", "))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(cyan.opacity(0.9))
            }
            HStack(spacing: 8) {
                Button("Edit profile me apply") {
                    store.applyLesson(noteID: note.id, lessonID: lesson.id,
                                      profileName: profileText, creative: false)
                }
                .buttonStyle(.bordered)
                .tint(cyan)
                Button("Creative profile me apply") {
                    store.applyLesson(noteID: note.id, lessonID: lesson.id,
                                      profileName: profileText, creative: true)
                }
                .buttonStyle(.bordered)
                .tint(cyan)
            }
        }
        .padding(.vertical, 3)
    }

    private func benchmarkBlock(_ note: YouTubeVideoNote) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("BENCHMARK — JAY vs REFERENCE")
            Button(note.benchmark == nil ? "Mere style se compare karo"
                                         : "Benchmark refresh karo") {
                Task { @MainActor in _ = await store.benchmark(noteID: note.id) }
            }
            .buttonStyle(.borderedProminent)
            .tint(cyan)
            if let benchmark = note.benchmark {
                Text("Method: \(benchmark.method)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                if !benchmark.narrative.isEmpty {
                    Text(benchmark.narrative)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !benchmark.alreadyAligned.isEmpty {
                    Text("Already aligned:")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(cyan)
                    ForEach(benchmark.alreadyAligned, id: \.self) { item in
                        Text("• \(item)")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !benchmark.gaps.isEmpty {
                    Text("Gaps:")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                    ForEach(benchmark.gaps, id: \.self) { item in
                        Text("• \(item)")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !benchmark.nextActions.isEmpty {
                    Text("Next actions:")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(cyan)
                    ForEach(benchmark.nextActions, id: \.self) { item in
                        Text("→ \(item)")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: Building blocks

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(cyan)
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

// MARK: - Autonomous doubts + quiz-back (v0.5.0)
//
// After learning a video, Jarvis does not just file the notes and stay
// silent: it asks Jay 2–3 doubt/confirmation questions derived from
// the notes themselves — the least-confident lesson, how a lesson
// should apply to Jay's own next reel, and a benchmark gap when one
// exists. Jay's answers are saved back into the note as high-
// confidence lessons ("Jay ne confirm kiya"), because his judgement
// outranks extractive caption logic. Doubts live in doubts.json next
// to notes.json; the persisted YouTubeVideoNote shape is unchanged,
// so notes saved by older versions still decode.
//
// Honest framing: without an injected LLM these questions are built
// deterministically from the note's own lessons/summary — labelled as
// such, never dressed up as deep understanding. Quiz-back scoring is
// keyword overlap against the lesson text, also labelled; it checks
// recall, it does not grade Jay's craft.
//
// Public API (CommandRouter / ContextEngine / HUD):
//   let doubts = store.generateDoubts(for: note)        // after learn()
//   store.pendingDoubts()                               // unanswered
//   store.recordDoubtAnswer(doubtID:answer:) -> String  // spoken reply
//   store.handleDoubtUtterance(text) -> String?         // nil = not ours
//   let quiz = store.quizQuestion()                     // quiz-back
//   store.checkQuizAnswer(quiz, answer: text) -> String

struct YouTubeDoubt: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var noteID: UUID
    var videoTitle: String
    var question: String
    /// Which lesson/section prompted the doubt, for traceability.
    var basis: String
    var askedAt: Date = Date()
    var answer: String?
    var answeredAt: Date?
}

struct YouTubeQuizQuestion: Identifiable {
    var id: UUID = UUID()
    var noteID: UUID
    var videoTitle: String
    var question: String
    /// The lesson Jay is being quizzed on; shown after he answers.
    var expectedLesson: String
    var expectedKeywords: [String]
}

extension YouTubeLearningStore {

    private var doubtsURL: URL {
        directoryURL.appendingPathComponent("doubts.json")
    }

    private func loadDoubts() -> [YouTubeDoubt] {
        guard let data = try? Data(contentsOf: doubtsURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([YouTubeDoubt].self, from: data)) ?? []
    }

    private func saveDoubts(_ doubts: [YouTubeDoubt]) {
        ensureDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(doubts) {
            try? data.write(to: doubtsURL, options: [.atomic])
        }
    }

    /// Build 2–3 doubt/confirmation questions from a fresh note and
    /// persist them as pending. Re-learning the same video replaces
    /// its unanswered doubts instead of stacking duplicates.
    @discardableResult
    func generateDoubts(for note: YouTubeVideoNote) -> [YouTubeDoubt] {
        var questions: [(question: String, basis: String)] = []

        // 1. Least-confident lesson: confirm before it becomes "fact".
        let ranked = note.lessons.sorted {
            Self.confidenceRank($0.confidence)
                < Self.confidenceRank($1.confidence)
        }
        if let shaky = ranked.first {
            let stamp = shaky.startSeconds.map {
                " (\(YouTubeURLParser.clockLabel($0)) par)"
            } ?? ""
            questions.append((
                "Sir, “\(note.title)” se maine ye note kiya\(stamp): “\(String(shaky.text.prefix(160)))” — confidence \(shaky.confidence.label) hai (\(shaky.confidenceReason)). Ye sahi samjha maine, ya kuch aur matlab tha?",
                "least-confident lesson"))
        }

        // 2. Application: how should this land in Jay's own work?
        if let lesson = note.lessons.first(where: {
            $0.category == note.category
        }) ?? note.lessons.first {
            questions.append((
                "Aur ye wala point — “\(String(lesson.text.prefix(140)))” — aapki agli reel me kaise use karna hai, sir? Waise ka waisa, ya apne dost-family style me badal kar?",
                "application to Jay's next reel"))
        }

        // 3. Benchmark gap, or a summary confirmation when no benchmark.
        if let gap = note.benchmark?.gaps.first {
            questions.append((
                "Benchmark me ek gap dikha, sir: “\(String(gap.prefix(140)))”. Ye gap asal me hai, ya mere notes adhure hain?",
                "benchmark gap"))
        } else if !note.summary.isEmpty {
            questions.append((
                "Meri summary ye hai, sir: “\(String(note.summary.prefix(180)))” — kuch important chhoot gaya ho to bata dijiye, notes me jod dunga.",
                "summary confirmation"))
        }

        let doubts = questions.prefix(3).map {
            YouTubeDoubt(noteID: note.id, videoTitle: note.title,
                         question: $0.question, basis: $0.basis)
        }
        var all = loadDoubts().filter {
            !($0.noteID == note.id && $0.answer == nil)
        }
        all.append(contentsOf: doubts)
        saveDoubts(all)
        return doubts
    }

    private static func confidenceRank(_ confidence: YouTubeConfidence) -> Int {
        switch confidence {
        case .low: return 0
        case .medium: return 1
        case .high: return 2
        }
    }

    func pendingDoubts(noteID: UUID? = nil) -> [YouTubeDoubt] {
        loadDoubts()
            .filter { $0.answer == nil && (noteID == nil || $0.noteID == noteID) }
            .sorted { $0.askedAt < $1.askedAt }
    }

    /// Save Jay's answer: into doubts.json AND into the note itself as
    /// a high-confidence lesson, so future answers/search use it.
    /// Returns the spoken reply, including the next pending doubt.
    @discardableResult
    func recordDoubtAnswer(doubtID: UUID, answer: String) -> String {
        let clean = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            return "Sir, jawab khaali laga — phir se boliye, notes me save kar dunga."
        }
        var all = loadDoubts()
        guard let index = all.firstIndex(where: { $0.id == doubtID }) else {
            return "Sir, woh sawaal mila nahi — shayad pehle hi jawab mil chuka hai."
        }
        all[index].answer = clean
        all[index].answeredAt = Date()
        saveDoubts(all)

        let doubt = all[index]
        if let noteIndex = notes.firstIndex(where: { $0.id == doubt.noteID }) {
            notes[noteIndex].lessons.append(YouTubeLesson(
                text: "Jay ka jawab (\(doubt.basis)): \(clean)",
                category: notes[noteIndex].category,
                confidence: .high,
                confidenceReason: "Jay ne khud confirm kiya",
                startSeconds: nil,
                excerpt: String(doubt.question.prefix(160))))
            save()
        }
        var reply = "Note kar liya, sir — aapka jawab “\(doubt.videoTitle)” ke notes me save ho gaya."
        if let next = pendingDoubts().first {
            reply += " Agla sawaal: \(next.question)"
        } else {
            reply += " Saare sawaal clear. Ab ye notes pakke hain."
        }
        statusLine = reply
        return reply
    }

    /// Voice entry: while doubts are pending, a plain utterance that is
    /// not a new command is treated as the answer to the oldest doubt.
    /// Explicit commands ("ye video seekho…", questions with "?") are
    /// left for the router — returns nil for those. COORDINATOR: offer
    /// transcripts here only AFTER the fixed intents have had their
    /// turn and BEFORE the Brain fallback, or answers will steal
    /// commands. "Quiz poochho" starts a quiz-back instead.
    func handleDoubtUtterance(_ transcript: String) -> String? {
        let cmd = transcript.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cmd.contains("quiz") || cmd.contains("sawaal poochho")
            || cmd.contains("question poochho") {
            guard let quiz = quizQuestion() else {
                return "Sir, abhi koi video seekha hi nahi — pehle “ye video seekho”, phir quiz."
            }
            UserDefaults.standard.set(
                quiz.noteID.uuidString,
                forKey: "YouTubeLearning.pendingQuizNoteID")
            return quiz.question
        }
        if let raw = UserDefaults.standard.string(
            forKey: "YouTubeLearning.pendingQuizNoteID"),
           let noteID = UUID(uuidString: raw),
           let quiz = quizQuestion(noteID: noteID),
           !cmd.hasSuffix("?") {
            UserDefaults.standard.removeObject(
                forKey: "YouTubeLearning.pendingQuizNoteID")
            return checkQuizAnswer(quiz, answer: transcript)
        }
        guard let doubt = pendingDoubts().first else { return nil }
        let commandCues = ["seekho", "learn", "kholo", "band karo",
                           "screenshot", "edit karo", "script"]
        if commandCues.contains(where: { cmd.contains($0) })
            || cmd.hasSuffix("?") {
            return nil
        }
        if cmd.contains("jawab") || cmd.contains("mera jawab")
            || cmd.count >= 3 {
            return recordDoubtAnswer(doubtID: doubt.id, answer: transcript)
        }
        return nil
    }

    // MARK: Quiz-back

    /// One recall question from a learned note (latest by default).
    /// Rotates through lessons by day so repeat quizzes vary.
    func quizQuestion(noteID: UUID? = nil) -> YouTubeQuizQuestion? {
        let note = noteID.flatMap { id in notes.first { $0.id == id } }
            ?? notes.first
        guard let note, !note.lessons.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .year,
                                              for: Date()) ?? 0
        let lesson = note.lessons[day % note.lessons.count]
        let keywords = Array(
            YouTubeTranscriptAnalysis.tokens(in: lesson.text).prefix(8))
        return YouTubeQuizQuestion(
            noteID: note.id,
            videoTitle: note.title,
            question: "Quiz time, sir. “\(note.title)” (\(note.creator)) se \(note.category.label) ka sabse bada lesson kya tha? Apne shabdon me bataiye.",
            expectedLesson: lesson.text,
            expectedKeywords: keywords)
    }

    /// Keyword-overlap check, labelled as exactly that. Jay's answer
    /// is also saved into the note, right or wrong — his phrasing is
    /// the version future Jarvis should remember.
    func checkQuizAnswer(_ quiz: YouTubeQuizQuestion,
                         answer: String) -> String {
        let answerTokens = Set(YouTubeTranscriptAnalysis.tokens(in: answer))
        let expected = Set(quiz.expectedKeywords)
        let matched = expected.intersection(answerTokens)
        let score = expected.isEmpty ? 0
            : Double(matched.count) / Double(expected.count)
        if let noteIndex = notes.firstIndex(where: { $0.id == quiz.noteID }) {
            notes[noteIndex].lessons.append(YouTubeLesson(
                text: "Quiz jawab (Jay): \(answer.trimmingCharacters(in: .whitespacesAndNewlines))",
                category: notes[noteIndex].category,
                confidence: .high,
                confidenceReason: "Jay ka quiz-back jawab",
                startSeconds: nil,
                excerpt: String(quiz.expectedLesson.prefix(160))))
            save()
        }
        let verdict: String
        if score >= 0.5 {
            verdict = "Bilkul sahi pakda, sir"
        } else if score >= 0.25 {
            verdict = "Aadha sahi, sir — direction theek hai"
        } else {
            verdict = "Ye wala chhoot gaya, sir — koi baat nahi, isiliye quiz hai"
        }
        return "\(verdict). Notes me lesson ye tha: “\(quiz.expectedLesson)” (keyword match \(matched.count)/\(expected.count) — ye sirf recall check hai, aapke craft ka grade nahi). Aapka jawab bhi notes me save kar diya."
    }
}
