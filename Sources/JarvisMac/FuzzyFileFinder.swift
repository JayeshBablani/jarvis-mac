// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation

// MARK: - FuzzyFileFinder
//
// Jay should never need an exact filename. "Downloads folder me jaake
// imagicaa wala video delete karo", "desktop par pdf kholo", "woh
// screenshot wali photo edit karo" all resolve by searching
// Downloads / Desktop / Documents (the named folder, or all three)
// and scoring partial / fuzzy / phonetic name matches, type words
// (video, photo, pdf…), keywords and recency. The router presents
// the top candidates numbered; Jay picks by number or voice
// ("dusra wala", "2"); deletion is Trash-only after confirmation.
//
// This file also owns the shared typo/ASR canonicalisation used by
// CommandRouter (scan->can/iskaan, delete->dilit, file->fail,
// downloads->download, bluetooth->blue tooth, mute->myut, …) and the
// Levenshtein / phonetic helpers behind fuzzy intent matching.
// Algorithms are mirrored by a Python simulation used to tune them;
// keep the two in sync when changing weights or maps.

enum FileAction: String {
    case delete
    case open
    case edit
}

enum SearchFolder: String, CaseIterable {
    case downloads
    case desktop
    case documents

    var label: String {
        switch self {
        case .downloads: return "Downloads"
        case .desktop: return "Desktop"
        case .documents: return "Documents"
        }
    }

    var url: URL? {
        let directory: FileManager.SearchPathDirectory
        switch self {
        case .downloads: directory = .downloadsDirectory
        case .desktop: directory = .desktopDirectory
        case .documents: directory = .documentDirectory
        }
        return FileManager.default.urls(for: directory, in: .userDomainMask).first
    }
}

struct FileQuery {
    var action: FileAction
    /// nil = search Downloads + Desktop + Documents.
    var folder: SearchFolder?
    /// Meaningful name words Jay said ("imagicaa", "jayesh").
    var keywords: [String]
    /// Type word Jay said ("video", "photo", "pdf"…), if any.
    var typeWord: String?
    var wantsLatest: Bool
    var wantsOldest: Bool
    var wantsBiggest: Bool
    /// Explicit editor app id ("finalcut" / "davinci" / "capcut").
    var editorAppID: String?
    /// True when Jay literally said file/fail/folder — strong signal
    /// this is a file command even with no keyword.
    var mentionsFileOrFolder: Bool
}

struct FileCandidate {
    var url: URL
    var name: String
    var folderLabel: String
    var sizeBytes: Int64
    var modified: Date?
    var score: Double
    var isDirectory: Bool

    var sizeDescription: String {
        if isDirectory { return "folder" }
        return ByteCountFormatter.string(fromByteCount: sizeBytes,
                                         countStyle: .file)
    }

    var ageDescription: String {
        guard let modified else { return "" }
        let days = Int(Date().timeIntervalSince(modified) / 86_400)
        if days <= 0 { return "aaj" }
        if days == 1 { return "kal" }
        if days < 30 { return "\(days) din pehle" }
        if days < 365 { return "\(days / 30) mahine pehle" }
        return "\(days / 365) saal pehle"
    }

    /// "imagicaa-reel.mp4 (Downloads, 245 MB, kal)"
    var spokenDescription: String {
        var parts = [folderLabel, sizeDescription]
        if !ageDescription.isEmpty { parts.append(ageDescription) }
        return "\(name) (\(parts.joined(separator: ", ")))"
    }
}

enum FuzzyFileFinder {

    // MARK: - Canonicalisation (typos + ASR mis-hearings + Hinglish)
    //
    // Applied to the router's working copy of every command, so all
    // exact matchers downstream see canonical words. The original
    // transcript is untouched for display / app-name extraction.

    /// Whole-token replacements. Contextual ones (can->scan,
    /// fail->file) are handled separately below.
    private static let tokenMap: [String: String] = [
        // scan
        "iskaan": "scan", "escan": "scan", "skan": "scan",
        "scann": "scan", "scaning": "scan", "scanning": "scan",
        // delete / remove
        "dilit": "delete", "delit": "delete", "delet": "delete",
        "deletee": "delete", "dileet": "delete", "remov": "remove",
        "hatao": "delete", "hata": "delete", "mitao": "delete",
        "udao": "delete", "udaa": "delete",
        // downloads / folders
        "download": "downloads", "downlod": "downloads",
        "downlods": "downloads", "downlode": "downloads",
        "desktap": "desktop", "deskstop": "desktop",
        "documets": "documents", "document": "documents",
        "docs": "documents", "foldar": "folder", "pholder": "folder",
        // bluetooth / wifi / mute / volume / battery / screenshot
        "blutooth": "bluetooth", "bluetuth": "bluetooth",
        "blootooth": "bluetooth", "waifi": "wifi", "wifii": "wifi",
        "myut": "mute", "mewt": "mute", "muet": "mute",
        "unmyut": "unmute", "anmute": "unmute", "unmuet": "unmute",
        "volum": "volume", "volyume": "volume", "awaj": "awaaz",
        "bateri": "battery", "battri": "battery", "batery": "battery",
        "bettery": "battery", "screensot": "screenshot",
        "screnshot": "screenshot", "brightnes": "brightness",
        // open / close / play Hinglish variants
        "kholoo": "kholo", "khollo": "kholo", "chalaoo": "chalao",
        "bandd": "band", "chuppp": "chup", "chupp": "chup",
        // misc command words
        "macbuk": "macbook", "mekbook": "macbook",
        "khabren": "khabrein", "mausum": "mausam",
        "skript": "script", "scrept": "script"
    ]

    /// Lowercase, punctuation to spaces, join split words
    /// ("blue tooth", "wi fi", "screen shot", "mac book"), apply the
    /// token map, then contextual fixes. Returns the canonical
    /// command string the router matches against.
    static func canonicalCommand(_ raw: String) -> String {
        var text = raw.lowercased()
        text = String(text.map { character in
            (character.isLetter || character.isNumber || character == " ")
                ? character : " "
        })
        var words = text.split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        // Join split words first.
        let joins: [([String], String)] = [
            (["blue", "tooth"], "bluetooth"),
            (["wi", "fi"], "wifi"),
            (["screen", "shot"], "screenshot"),
            (["mac", "book"], "macbook"),
            (["down", "loads"], "downloads"),
            (["desk", "top"], "desktop")
        ]
        for (pair, joined) in joins {
            var out: [String] = []
            var index = 0
            while index < words.count {
                if index + 1 < words.count,
                   words[index] == pair[0], words[index + 1] == pair[1] {
                    out.append(joined)
                    index += 2
                } else {
                    out.append(words[index])
                    index += 1
                }
            }
            words = out
        }
        words = words.map { tokenMap[$0] ?? $0 }
        let tokenSet = Set(words)
        // "Can my MacBook…" was "Scan my MacBook…" mis-heard. Only
        // fold can->scan next to a Mac/data word so "can you open
        // Chrome" stays a normal sentence.
        if tokenSet.contains("can"),
           !tokenSet.intersection(["macbook", "mac", "laptop", "data",
                                   "storage", "useless", "kachra"]).isEmpty {
            words = words.map { $0 == "can" ? "scan" : $0 }
        }
        // "fail" is "file" mis-heard only in a file-action context;
        // "script fail ho gaya" must stay creative talk.
        if tokenSet.contains("fail"),
           !tokenSet.intersection(["delete", "downloads", "desktop",
                                   "documents", "folder", "kholo",
                                   "open", "edit"]).isEmpty {
            words = words.map { $0 == "fail" ? "file" : $0 }
        }
        // v0.9.1: "cash" is "cache" mis-heard in Mac/storage
        // context ("how much cash data in my laptop").
        if tokenSet.contains("cash"),
           !tokenSet.intersection(["data", "mac", "macbook", "laptop",
                                   "storage", "space", "clear", "delete",
                                   "kitna", "much", "size", "gb"]).isEmpty {
            words = words.map { $0 == "cash" ? "cache" : $0 }
        }
        return words.joined(separator: " ")
    }

    static func canonicalTokens(_ raw: String) -> [String] {
        canonicalCommand(raw).split(separator: " ").map(String.init)
    }

    // MARK: - Fuzzy string helpers

    /// Classic Levenshtein edit distance (full matrix rows).
    static func levenshtein(_ a: String, _ b: String) -> Int {
        let aChars = Array(a)
        let bChars = Array(b)
        if aChars.isEmpty { return bChars.count }
        if bChars.isEmpty { return aChars.count }
        var previous = Array(0...bChars.count)
        var current = [Int](repeating: 0, count: bChars.count + 1)
        for i in 1...aChars.count {
            current[0] = i
            for j in 1...bChars.count {
                let cost = aChars[i - 1] == bChars[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1,
                                 current[j - 1] + 1,
                                 previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[bChars.count]
    }

    /// Hinglish-friendly phonetic skeleton: fold ph->f, v->w, z->j,
    /// q->k, x->ks; collapse doubled letters; drop vowels after the
    /// first letter and a trailing h. "imagicaa" and "imajica"
    /// both skeletonise close enough to compare.
    static func phoneticKey(_ token: String) -> String {
        var text = token.lowercased()
        text = text.replacingOccurrences(of: "ph", with: "f")
        text = text.replacingOccurrences(of: "v", with: "w")
        text = text.replacingOccurrences(of: "z", with: "j")
        text = text.replacingOccurrences(of: "q", with: "k")
        text = text.replacingOccurrences(of: "x", with: "ks")
        var result = ""
        for (index, character) in text.enumerated() {
            if index > 0, "aeiou".contains(character) { continue }
            if let last = result.last, last == character { continue }
            result.append(character)
        }
        if result.hasSuffix("h"), result.count > 2 {
            result = String(result.dropLast())
        }
        return result
    }

    /// 0…1 similarity between two single tokens: exact 1, phonetic
    /// match 0.85, one edit (len>=5) 0.8, two edits (len>=8) 0.65,
    /// shared prefix of 4+ 0.7, substring 0.75.
    static func tokenSimilarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1.0 }
        guard a.count >= 3, b.count >= 3 else { return 0 }
        if a.contains(b) || b.contains(a) { return 0.75 }
        if phoneticKey(a) == phoneticKey(b) { return 0.85 }
        let distance = levenshtein(a, b)
        if distance == 1, min(a.count, b.count) >= 5 { return 0.8 }
        if distance == 2, min(a.count, b.count) >= 8 { return 0.65 }
        var prefix = 0
        for (x, y) in zip(a, b) {
            if x == y { prefix += 1 } else { break }
        }
        if prefix >= 4 { return 0.7 }
        return 0
    }

    // MARK: - Command parsing

    private static let typeExtensions: [String: Set<String>] = [
        "video": ["mov", "mp4", "mkv", "avi", "webm", "m4v"],
        "movie": ["mov", "mp4", "mkv", "avi", "webm", "m4v"],
        "clip": ["mov", "mp4", "mkv", "avi", "webm", "m4v"],
        "reel": ["mov", "mp4", "mkv", "avi", "webm", "m4v"],
        "photo": ["jpg", "jpeg", "png", "heic", "webp", "gif", "tiff"],
        "image": ["jpg", "jpeg", "png", "heic", "webp", "gif", "tiff"],
        "pic": ["jpg", "jpeg", "png", "heic", "webp", "gif", "tiff"],
        "picture": ["jpg", "jpeg", "png", "heic", "webp", "gif", "tiff"],
        "tasveer": ["jpg", "jpeg", "png", "heic", "webp", "gif", "tiff"],
        "screenshot": ["png", "jpg", "jpeg"],
        "pdf": ["pdf"],
        "audio": ["mp3", "wav", "m4a", "aac", "flac", "ogg"],
        "gaana": ["mp3", "wav", "m4a", "aac", "flac", "ogg"],
        "song": ["mp3", "wav", "m4a", "aac", "flac", "ogg"],
        "music": ["mp3", "wav", "m4a", "aac", "flac", "ogg"],
        "document": ["doc", "docx", "txt", "rtf", "pages", "pdf"],
        "doc": ["doc", "docx", "txt", "rtf", "pages", "pdf"],
        "word": ["doc", "docx", "txt", "rtf", "pages"],
        "sheet": ["xls", "xlsx", "csv", "numbers"],
        "excel": ["xls", "xlsx", "csv", "numbers"],
        "zip": ["zip", "rar", "7z", "tar", "gz"],
        "dmg": ["dmg", "pkg", "iso"]
    ]

    /// Words that carry no filename signal.
    private static let stopwords: Set<String> = [
        "folder", "file", "files", "me", "mein", "mai", "jaake",
        "jaakar", "jaa", "jake", "ke", "ka", "ki", "ko", "se", "par",
        "pe", "wala", "wali", "wale", "delete", "remove", "trash",
        "karo", "kar", "do", "open", "kholo", "khol", "edit",
        "editing", "chalao", "dikhao", "play", "please", "sir",
        "jarvis", "mera", "meri", "mere", "woh", "wo", "ye", "yeh",
        "ek", "hai", "tha", "thi", "naam", "name", "called", "named",
        "the", "a", "an", "in", "from", "to", "of", "my", "that",
        "this", "latest", "recent", "naya", "nayi", "newest", "purana",
        "purani", "oldest", "sabse", "bada", "badi", "biggest",
        "largest", "chota", "choti", "aaj", "kal", "abhi", "walaa",
        "downloads", "desktop", "documents", "final", "cut",
        "davinci", "resolve", "capcut", "cap", "photos", "app",
        "mein", "bhi", "na", "toh", "to", "aur", "and", "with",
        "karke", "karna", "chahiye", "dena", "dedo", "bhai", "yaar",
        "zara", "ji", "number", "option"
    ]

    /// Parses a canonical command into a file query, or nil when it
    /// is not a file command. Strict on purpose so app/creative/
    /// health intents are never stolen:
    ///  - delete: needs folder / type / keyword / file-word, and no
    ///    health-clean context (useless/kachra/cache/mac…).
    ///  - open: needs folder, file-word, or type (+keyword for
    ///    music/gaana so "music chalao" stays delegation).
    ///  - edit: needs folder, file-word, or type+keyword (so
    ///    "video edit karo" stays Edit Studio, "script edit karo"
    ///    stays creative).
    static func parse(canonical cmd: String) -> FileQuery? {
        let tokens = cmd.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return nil }
        let tokenSet = Set(tokens)
        // Existing intents keep these exact phrases: Setup Centre
        // ("downloads dikhao") and Finder delegation ("files
        // kholo" / "finder kholo") are not file searches.
        if cmd.contains("downloads dikhao")
            || cmd.contains("finder kholo")
            || cmd == "files kholo" || cmd == "file kholo" {
            return nil
        }

        let folder: SearchFolder?
        if tokenSet.contains("downloads") {
            folder = .downloads
        } else if tokenSet.contains("desktop") {
            folder = .desktop
        } else if tokenSet.contains("documents") {
            folder = .documents
        } else {
            folder = nil
        }

        let typeWord = tokens.first { typeExtensions[$0] != nil }
        let mentionsFileOrFolder = tokenSet.contains("file")
            || tokenSet.contains("files") || tokenSet.contains("folder")

        let keywords = tokens.filter { token in
            !stopwords.contains(token)
                && typeExtensions[token] == nil
                && token.count >= 3
                && Int(token) == nil
        }

        let editorAppID: String?
        if cmd.contains("final cut") || tokenSet.contains("fcp") {
            editorAppID = "finalcut"
        } else if tokenSet.contains("davinci") || tokenSet.contains("resolve") {
            editorAppID = "davinci"
        } else if tokenSet.contains("capcut") || cmd.contains("cap cut") {
            editorAppID = "capcut"
        } else {
            editorAppID = nil
        }

        let wantsLatest = !tokenSet.intersection(
            ["latest", "recent", "naya", "nayi", "newest", "abhi"]).isEmpty
            || cmd.contains("aaj ka") || cmd.contains("kal ka")
        let wantsOldest = !tokenSet.intersection(
            ["purana", "purani", "oldest"]).isEmpty
        let wantsBiggest = !tokenSet.intersection(
            ["bada", "badi", "biggest", "largest"]).isEmpty

        func query(_ action: FileAction) -> FileQuery {
            FileQuery(action: action, folder: folder, keywords: keywords,
                      typeWord: typeWord, wantsLatest: wantsLatest,
                      wantsOldest: wantsOldest, wantsBiggest: wantsBiggest,
                      editorAppID: editorAppID,
                      mentionsFileOrFolder: mentionsFileOrFolder)
        }

        // Delete first: "downloads me video delete karo" must not be
        // read as open/play because of a stray verb.
        let deleteWords: Set<String> = ["delete", "remove", "trash",
                                        "dustbin"]
        if !tokenSet.intersection(deleteWords).isEmpty {
            let healthContext: Set<String> = [
                "useless", "kachra", "kachara", "junk", "faltu",
                "cache", "macbook", "mac", "laptop", "data", "space",
                "storage", "clean", "saaf", "duplicate", "duplicates"
            ]
            if folder == nil, !tokenSet.intersection(healthContext).isEmpty {
                return nil   // health-clean flow owns this
            }
            if folder != nil || typeWord != nil || !keywords.isEmpty
                || mentionsFileOrFolder {
                return query(.delete)
            }
            return nil
        }

        if tokenSet.contains("edit") || tokenSet.contains("editing") {
            if folder != nil || mentionsFileOrFolder
                || (typeWord != nil && !keywords.isEmpty)
                || (editorAppID != nil && typeWord != nil) {
                return query(.edit)
            }
            return nil
        }

        let openWords: Set<String> = ["open", "kholo", "khol", "chalao",
                                      "dikhao", "play"]
        if !tokenSet.intersection(openWords).isEmpty {
            let musicOnly = typeWord == "music" || typeWord == "gaana"
                || typeWord == "song"
            if folder != nil || mentionsFileOrFolder {
                return query(.open)
            }
            if typeWord != nil, !musicOnly {
                return query(.open)
            }
            if typeWord != nil, !keywords.isEmpty {
                return query(.open)
            }
            return nil
        }

        return nil
    }

    // MARK: - Search & scoring

    /// Top <=5 candidates. With keywords, name match dominates;
    /// type and recency break ties. With no keywords, the most
    /// recent (or oldest/biggest, if asked) matching files are
    /// offered — Jay picks, exact names are never demanded. When
    /// nothing matches the keywords, the closest recent files are
    /// still returned (low scores) so the router can say honestly
    /// "exact nahi mila, ye closest hain".
    static func search(_ query: FileQuery, limit: Int = 5) -> [FileCandidate] {
        let folders = query.folder.map { [$0] } ?? SearchFolder.allCases
        var candidates: [FileCandidate] = []
        for folder in folders {
            guard let folderURL = folder.url else { continue }
            for url in enumerate(folderURL) {
                if let candidate = score(url: url, folder: folder,
                                         query: query) {
                    candidates.append(candidate)
                }
            }
        }
        candidates.sort { $0.score > $1.score }
        // Drop zero/negative padding (wrong-type files) when Jay
        // gave a name or type signal; keep the list honest.
        if !query.keywords.isEmpty || query.typeWord != nil {
            let positive = candidates.filter { $0.score > 0 }
            if !positive.isEmpty { candidates = positive }
        }
        if candidates.isEmpty, query.folder != nil {
            // Named folder had nothing: broaden to all three
            // rather than refusing (folder label on each candidate
            // keeps Jay oriented).
            var broadened = query
            broadened.folder = nil
            return search(broadened, limit: limit)
        }
        if !query.keywords.isEmpty,
           candidates.first.map({ $0.score < 15 }) ?? true {
            // No real name match: fall back to recent files of the
            // asked type/folder rather than an empty refusal.
            var fallbackQuery = query
            fallbackQuery.keywords = []
            fallbackQuery.wantsLatest = true
            let fallback = search(fallbackQuery, limit: limit)
            if !fallback.isEmpty { return fallback }
        }
        return Array(candidates.prefix(limit))
    }

    /// Shallow listing plus one level of subfolders (Downloads often
    /// nests exports). Hidden files and app bundles are skipped.
    private static func enumerate(_ folderURL: URL) -> [URL] {
        let manager = FileManager.default
        guard let top = try? manager.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]) else { return [] }
        var urls: [URL] = []
        for url in top {
            if url.pathExtension.lowercased() == "app" { continue }
            urls.append(url)
            let isDirectory = (try? url.resourceValues(
                forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDirectory {
                let children = (try? manager.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles])) ?? []
                urls.append(contentsOf: children.filter {
                    $0.pathExtension.lowercased() != "app"
                })
            }
        }
        return urls
    }

    private static func score(url: URL, folder: SearchFolder,
                              query: FileQuery) -> FileCandidate? {
        let values = try? url.resourceValues(forKeys: [
            .isDirectoryKey, .fileSizeKey, .contentModificationDateKey
        ])
        let isDirectory = values?.isDirectory ?? false
        let size = Int64(values?.fileSize ?? 0)
        let modified = values?.contentModificationDate
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()

        var score = 0.0

        // Name / keyword match.
        if !query.keywords.isEmpty {
            let nameTokens = name.lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(String.init)
                .filter { $0.count >= 2 }
            var keywordScore = 0.0
            for keyword in query.keywords {
                var best = 0.0
                for nameToken in nameTokens {
                    best = max(best, tokenSimilarity(keyword, nameToken))
                }
                if name.lowercased().contains(keyword) {
                    best = max(best, 0.9)
                }
                keywordScore += best * 40.0
            }
            score += keywordScore / Double(query.keywords.count)
            // Directories only surface on a real name match.
            if isDirectory, keywordScore < 20 { return nil }
        } else if isDirectory {
            return nil   // no-keyword lists are files, not folders
        }

        // Type match.
        if let typeWord = query.typeWord,
           let extensions = typeExtensions[typeWord] {
            if extensions.contains(ext) {
                score += 25
            } else if query.keywords.isEmpty {
                return nil   // type-only ask: wrong type is noise
            } else {
                score -= 15
            }
        }

        // Recency.
        if let modified {
            let days = Date().timeIntervalSince(modified) / 86_400
            var recency: Double
            if days <= 1 { recency = 12 }
            else if days <= 7 { recency = 8 }
            else if days <= 30 { recency = 4 }
            else if days <= 180 { recency = 1 }
            else { recency = 0 }
            if query.wantsLatest { recency *= 3 }
            if query.wantsOldest { recency = max(0, 36 - recency * 3) }
            score += recency
            if query.keywords.isEmpty, query.typeWord == nil,
               !query.wantsOldest, !query.wantsBiggest {
                // Bare "file delete karo": pure recency order.
                score += max(0, 30 - min(days, 30))
            }
        }

        if query.wantsBiggest {
            score += min(30, Double(size) / 50_000_000.0)  // ~30 at 1.5 GB
        }

        // Named-folder results edge out the same file elsewhere.
        if query.folder == folder { score += 2 }

        return FileCandidate(url: url, name: name,
                             folderLabel: folder.label,
                             sizeBytes: size, modified: modified,
                             score: score, isDirectory: isDirectory)
    }

    // MARK: - Candidate selection parsing ("dusra wala", "2", name)

    /// Returns the 0-based index Jay picked, or nil. Accepts digits,
    /// English/Hinglish ordinals, "last wala", and repeating part of
    /// the filename.
    static func selectionIndex(canonical cmd: String,
                               candidates: [FileCandidate]) -> Int? {
        let tokens = cmd.split(separator: " ").map(String.init)
        guard !tokens.isEmpty, !candidates.isEmpty else { return nil }
        let ordinals: [String: Int] = [
            "pehla": 0, "pehle": 0, "pahla": 0, "first": 0, "one": 0,
            "dusra": 1, "doosra": 1, "dusri": 1, "second": 1, "two": 1,
            "teesra": 2, "tisra": 2, "third": 2, "three": 2,
            "chautha": 3, "choutha": 3, "fourth": 3, "four": 3,
            "paanchwa": 4, "panchwa": 4, "paanchva": 4, "fifth": 4,
            "five": 4
        ]
        for token in tokens {
            if let number = Int(token), number >= 1,
               number <= candidates.count {
                return number - 1
            }
            if let index = ordinals[token], index < candidates.count {
                return index
            }
        }
        if tokens.contains("last") || tokens.contains("aakhri")
            || tokens.contains("akhri") {
            return candidates.count - 1
        }
        // Jay repeats (part of) the name instead of a number.
        let meaningful = tokens.filter {
            $0.count >= 3 && !stopwords.contains($0)
                && $0 != "number" && $0 != "option"
        }
        if !meaningful.isEmpty {
            var bestIndex: Int?
            var bestScore = 0.0
            for (index, candidate) in candidates.enumerated() {
                let nameTokens = candidate.name.lowercased()
                    .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                    .map(String.init)
                var total = 0.0
                for token in meaningful {
                    total += nameTokens.map {
                        tokenSimilarity(token, $0)
                    }.max() ?? 0
                }
                if total > bestScore {
                    bestScore = total
                    bestIndex = index
                }
            }
            if bestScore >= 0.7 { return bestIndex }
        }
        return nil
    }
}
