// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import Combine
import AppKit
import ApplicationServices
import CoreGraphics
import CoreImage
import Vision
import UniformTypeIdentifiers
import ImageIO

// MARK: - ContextEngine (v0.5.0, "ye wala / this" resolution)
//
// Jay points at his screen and says "ye wala video seekho", "is photo ka
// style copy karo", "ye clip edit karo". This engine figures out what
// "ye wala" most likely is, honestly, from signals macOS actually gives:
//
//   - frontmost app + focused-window title + document URL (Accessibility)
//   - Chrome active tab (reuses ChromeControl.currentTab) and Safari
//     front tab (AppleScript) — only when that browser is frontmost, or
//     was the last non-Jarvis app before Jay spoke to the HUD
//   - Finder selection (AppleScript) — same front/last-app rule, so a
//     stale Finder selection never hijacks a browser command
//   - clipboard link / file URLs (always checked; lower confidence,
//     because Jay may have copied it a while ago)
//   - Preview / QuickTime / Photos current file, best-effort: the AX
//     document attribute first, then the window title matched against
//     files in Desktop / Documents / Downloads / Movies / Pictures
//   - on request: a screenshot of the front window (screencapture -l)
//     or the whole screen, with Vision OCR + sampled colour statistics
//
// Every signal becomes a ContextCandidate with a confidence. When the
// top two candidates for what Jay asked about are too close, or there
// is no candidate at all, Jarvis asks a clarifying question instead of
// guessing. That question is the product: wrong-but-confident is worse
// than one quick "kaunsi wali, sir?".
//
// Honest limits (also surfaced in replies, never hidden):
//   - Screen understanding is sampled frames + OCR + colour stats. It
//     is NOT continuous video understanding and there is NO system-audio
//     capture here — a playing video's sound is not heard or transcribed
//     by this file. "Ye video seekho" on YouTube goes through the
//     caption-based YouTubeLearning path; on a local file it goes
//     through EditEngine frame sampling. A random web video with no
//     captions can only be described from OCR/colour of sampled frames.
//   - Window titles / AX document need the Accessibility grant; tab
//     URLs and Finder selection need per-app Automation grants;
//     screenshots need Screen Recording. Missing grants lower
//     confidence and are named in ContextSnapshot.notes.
//   - Photos.app rarely exposes the current file name; usually only a
//     screen capture + colour stats are possible there.
//   - Copying a photo "style" copies measured colour parameters only
//     (PhotoStudio statistics). No pixels, no generative clone.
//
// Public API for CommandRouter / HUD (coordinator wires these; this
// file deliberately does not edit the router or views):
//
//   ContextEngine.shared.startObservingFrontApp()   // once, at launch
//   let snap = await ContextEngine.shared.resolve()
//   let snap = await ContextEngine.shared.resolve(includeScreenCapture: true)
//   let r = await ContextEngine.shared.resolveVideo()   // ContextResolution
//   let r = await ContextEngine.shared.resolvePhoto()
//   let r = await ContextEngine.shared.resolveLink()
//   ContextEngine.shared.clarifyingQuestion(for: snap, wanting: .video)
//   if let reply = await ContextEngine.shared.handleVoiceCommand(text) { … }
//   await ContextEngine.shared.learnThisVideo()                 -> String
//   await ContextEngine.shared.copyThisPhotoStyle(name: nil)    -> String
//   await ContextEngine.shared.applyCopiedStyleToCurrentPhoto() -> String
//   await ContextEngine.shared.editThisClip()                   -> String
//
// handleVoiceCommand returns nil for anything that is not clearly a
// "ye wala / this one" command, so the router can fall through.
// Integration points are the existing public APIs only:
// YouTubeLearningStore.learn, EditEngine.analyzeReference/makePlan/
// renderDraft, PhotoStudioEngine.learnReference/useReferenceStyle/
// analysePhoto/adjustments(matching:from:strength:)/render. When those
// cannot run (no file, screen-only), a real fallback still happens:
// the copied style is saved as JSON under Application Support and the
// reply says exactly what was and was not done.

// MARK: - Types

enum ContextCandidateKind: String, Codable {
    case video        // local video file or a video page (YouTube etc.)
    case photo        // local image file
    case link         // any http(s) link
    case file         // local file, other type
    case screen       // screenshot / OCR of what is on screen
    case unknown

    var hinglishLabel: String {
        switch self {
        case .video: return "video"
        case .photo: return "photo"
        case .link: return "link"
        case .file: return "file"
        case .screen: return "screen par jo dikh raha hai"
        case .unknown: return "cheez"
        }
    }
}

enum ContextSource: String, Codable {
    case frontWindow      // AX title / document of the front app
    case browserTab       // Chrome / Safari active tab
    case finderSelection
    case clipboard
    case screenCapture
    case lastApp          // last non-Jarvis app before the HUD took focus

    var label: String {
        switch self {
        case .frontWindow: return "saamne wali window"
        case .browserTab: return "browser tab"
        case .finderSelection: return "Finder me select ki hui"
        case .clipboard: return "clipboard par copy ki hui"
        case .screenCapture: return "screenshot"
        case .lastApp: return "pichhli app"
        }
    }
}

struct ContextCandidate: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var kind: ContextCandidateKind
    var title: String
    var url: URL?            // web link, when known
    var fileURL: URL?        // local file, when known
    var source: ContextSource
    /// 0...1. Heuristic signal strength, labelled as such — not a
    /// probability and never presented to Jay as one.
    var confidence: Double
    var detail: String = ""

    var displayName: String {
        if let fileURL { return fileURL.lastPathComponent }
        if !title.isEmpty { return title }
        return url?.absoluteString ?? kind.hinglishLabel
    }
}

/// One honest look at "what is Jay pointing at right now".
struct ContextSnapshot: Codable {
    var capturedAt: Date = Date()
    var frontAppName: String = ""
    var frontBundleID: String = ""
    var windowTitle: String = ""
    /// True when Jarvis itself is frontmost (Jay is talking to the HUD);
    /// candidates then lean on the last non-Jarvis app + clipboard.
    var jarvisIsFrontmost: Bool = false
    var lastNonJarvisAppName: String = ""
    var browserTitle: String = ""
    var browserURL: String = ""
    var finderSelection: [URL] = []
    var clipboardText: String = ""
    var clipboardURL: URL?
    var clipboardFiles: [URL] = []
    var candidates: [ContextCandidate] = []
    /// Filled only when a screen capture was requested / taken.
    var screenshotURL: URL?
    var ocrText: String = ""
    var screenColour: PhotoColourStats?
    var accessibilityGranted: Bool = false
    var screenRecordingGranted: Bool = false
    /// Plain-language caveats: missing grants, stale clipboard, etc.
    var notes: [String] = []

    func candidates(for kind: ContextCandidateKind) -> [ContextCandidate] {
        candidates.filter { candidate in
            switch kind {
            case .video:
                return candidate.kind == .video
            case .photo:
                return candidate.kind == .photo
            case .link:
                return candidate.kind == .link
                    || (candidate.kind == .video && candidate.url != nil)
            case .file:
                return candidate.fileURL != nil
            case .screen, .unknown:
                return true
            }
        }.sorted { $0.confidence > $1.confidence }
    }

    var summary: String {
        var parts: [String] = []
        if !frontAppName.isEmpty {
            parts.append(jarvisIsFrontmost
                ? "Jarvis saamne hai (pichhli app: \(lastNonJarvisAppName.isEmpty ? "pata nahi" : lastNonJarvisAppName))"
                : "\(frontAppName) saamne hai")
        }
        if !windowTitle.isEmpty { parts.append("window: “\(windowTitle)”") }
        if !browserURL.isEmpty { parts.append("tab: \(browserURL)") }
        if let first = finderSelection.first {
            parts.append("Finder: \(first.lastPathComponent)")
        }
        if let clipboardURL { parts.append("clipboard link: \(clipboardURL.absoluteString)") }
        return parts.isEmpty ? "Screen se kuch pakka nahi mila, sir." : parts.joined(separator: " · ")
    }
}

/// Result of resolveVideo()/resolvePhoto()/resolveLink(): either a
/// candidate Jay almost certainly means, or the question to ask him.
struct ContextResolution {
    var candidate: ContextCandidate?
    var snapshot: ContextSnapshot
    var clarifyingQuestion: String?
    var isAmbiguous: Bool { clarifyingQuestion != nil }
}

/// A copied photo look: measured colour parameters only, persisted as
/// JSON so it survives relaunch even if PhotoStudio state is reset.
struct CopiedPhotoStyle: Codable {
    var name: String
    var sourceDescription: String
    var stats: PhotoColourStats
    var copiedAt: Date = Date()
    var ocrText: String = ""
}

// MARK: - Engine

@MainActor
final class ContextEngine: ObservableObject {
    static let shared = ContextEngine()

    @Published var lastSnapshot: ContextSnapshot?
    @Published var copiedStyle: CopiedPhotoStyle?
    @Published var statusLine: String =
        "Context ready, sir. “Ye wala video seekho” ya “is photo ka style copy karo” boliye."
    @Published var isWorking: Bool = false

    /// Last app that was frontmost before Jarvis (name + bundle + pid),
    /// so "ye wala" still works while Jay talks to the HUD.
    private var lastNonJarvisApp: (name: String, bundleID: String, pid: pid_t)?
    private var frontAppObserver: NSObjectProtocol?
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "mpg", "mpeg", "3gp",
    ]
    private static let photoExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "tiff", "tif", "gif", "bmp",
    ]
    private static let browserBundleIDs: Set<String> = [
        "com.google.Chrome", "com.apple.Safari",
    ]
    private static let mediaAppBundleIDs: Set<String> = [
        "com.apple.Preview", "com.apple.QuickTimePlayerX", "com.apple.Photos",
    ]

    init() {
        copiedStyle = Self.loadCopiedStyle()
    }

    // MARK: Storage (Application Support/JarvisMac/context/)

    static var contextDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let dir = base.appendingPathComponent("JarvisMac", isDirectory: true)
            .appendingPathComponent("context", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        return dir
    }

    private static var copiedStyleFile: URL {
        contextDirectory.appendingPathComponent("copied-photo-style.json")
    }

    private static func loadCopiedStyle() -> CopiedPhotoStyle? {
        guard let data = try? Data(contentsOf: copiedStyleFile) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CopiedPhotoStyle.self, from: data)
    }

    private func saveCopiedStyle(_ style: CopiedPhotoStyle) {
        copiedStyle = style
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(style) {
            try? data.write(to: Self.copiedStyleFile, options: .atomic)
        }
    }

    // MARK: Front-app tracking

    /// Call once at launch. Remembers the last non-Jarvis front app so
    /// "ye wala" resolves against what Jay was looking at, not the HUD.
    /// Only app name/bundle/pid are kept, in memory only — no window
    /// titles, no content, nothing persisted (LearningCore's rule).
    func startObservingFrontApp() {
        guard frontAppObserver == nil else { return }
        if let front = NSWorkspace.shared.frontmostApplication,
           !isJarvis(front) {
            lastNonJarvisApp = (front.localizedName ?? "",
                                front.bundleIdentifier ?? "",
                                front.processIdentifier)
        }
        frontAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.isJarvis(app) else { return }
                self.lastNonJarvisApp = (app.localizedName ?? "",
                                         app.bundleIdentifier ?? "",
                                         app.processIdentifier)
            }
        }
    }

    private func isJarvis(_ app: NSRunningApplication) -> Bool {
        if let own = Bundle.main.bundleIdentifier,
           app.bundleIdentifier == own { return true }
        return app.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    // MARK: - Resolve

    func resolve() async -> ContextSnapshot {
        await resolve(includeScreenCapture: false)
    }

    /// Gather every signal. Screen capture is opt-in because it needs
    /// the Screen Recording grant and Jay should know when Jarvis looks
    /// at pixels; the command helpers below request it explicitly and
    /// say so in their reply.
    func resolve(includeScreenCapture: Bool) async -> ContextSnapshot {
        var snap = ContextSnapshot()
        snap.accessibilityGranted = AXIsProcessTrusted()
        snap.screenRecordingGranted = CGPreflightScreenCaptureAccess()
        if !snap.accessibilityGranted {
            snap.notes.append("Accessibility grant nahi hai — window title/document nahi padh sakta. System Settings → Privacy → Accessibility me Jarvis on kijiye.")
        }

        // Front app (or last non-Jarvis app when the HUD is front).
        let front = NSWorkspace.shared.frontmostApplication
        var targetApp: (name: String, bundleID: String, pid: pid_t)?
        if let front {
            snap.frontAppName = front.localizedName ?? ""
            snap.frontBundleID = front.bundleIdentifier ?? ""
            if isJarvis(front) {
                snap.jarvisIsFrontmost = true
                targetApp = lastNonJarvisApp
                snap.lastNonJarvisAppName = lastNonJarvisApp?.name ?? ""
                if targetApp == nil {
                    snap.notes.append("Jarvis saamne hai aur pichhli app yaad nahi — clipboard/Finder par hi bharosa hai. Ek baar us app par click karke phir boliye to pakka ho jayega.")
                }
            } else {
                targetApp = (snap.frontAppName, snap.frontBundleID,
                             front.processIdentifier)
                lastNonJarvisApp = targetApp
            }
        }

        // AX focused window: title + document (Preview/QuickTime/etc.).
        var axDocumentURL: URL?
        if let targetApp, snap.accessibilityGranted {
            let ax = axWindowInfo(pid: targetApp.pid)
            snap.windowTitle = ax.title
            axDocumentURL = ax.documentURL
            if let doc = axDocumentURL {
                snap.candidates.append(candidate(
                    forFile: doc, title: snap.windowTitle,
                    source: snap.jarvisIsFrontmost ? .lastApp : .frontWindow,
                    confidence: 0.92,
                    detail: "\(targetApp.name) me khuli file"))
            } else if Self.mediaAppBundleIDs.contains(targetApp.bundleID),
                      let found = locateFile(namedLike: snap.windowTitle) {
                snap.candidates.append(candidate(
                    forFile: found, title: snap.windowTitle,
                    source: snap.jarvisIsFrontmost ? .lastApp : .frontWindow,
                    confidence: 0.68,
                    detail: "\(targetApp.name) ki window title se mili file (best-effort — naam match hua hai)"))
            } else if Self.mediaAppBundleIDs.contains(targetApp.bundleID) {
                snap.notes.append("\(targetApp.name) saamne hai par file ka path nahi mila (Photos aksar naam nahi deta). Screenshot + colour stats hi mil sakte hain.")
                snap.candidates.append(ContextCandidate(
                    kind: targetApp.bundleID == "com.apple.QuickTimePlayerX"
                        ? .video : .photo,
                    title: snap.windowTitle.isEmpty
                        ? targetApp.name : snap.windowTitle,
                    source: snap.jarvisIsFrontmost ? .lastApp : .frontWindow,
                    confidence: 0.45,
                    detail: "\(targetApp.name) ki window — file path nahi mila"))
            }
        }

        // Browser tab — only for the app Jay is actually looking at.
        if let targetApp, Self.browserBundleIDs.contains(targetApp.bundleID) {
            if targetApp.bundleID == "com.google.Chrome",
               let tab = ChromeControl.currentTab(), !tab.url.isEmpty {
                snap.browserTitle = tab.title
                snap.browserURL = tab.url
            } else if targetApp.bundleID == "com.apple.Safari",
                      let tab = await safariCurrentTab() {
                snap.browserTitle = tab.title
                snap.browserURL = tab.url
            } else {
                snap.notes.append("\(targetApp.name) ka tab nahi padh paya — Automation grant (Jarvis → \(targetApp.name)) check kijiye.")
            }
            if let url = URL(string: snap.browserURL),
               url.scheme == "http" || url.scheme == "https" {
                let isVideo = YouTubeURLParser.parse(snap.browserURL) != nil
                    || snap.browserURL.lowercased().contains("/watch")
                    || snap.browserURL.lowercased().contains("vimeo.com")
                    || snap.browserURL.lowercased().contains("instagram.com/reel")
                snap.candidates.append(ContextCandidate(
                    kind: isVideo ? .video : .link,
                    title: snap.browserTitle,
                    url: url,
                    source: .browserTab,
                    confidence: snap.jarvisIsFrontmost ? 0.86 : 0.92,
                    detail: "\(targetApp.name) ka active tab"))
            }
        }

        // Finder selection — same front/last-app rule.
        if let targetApp, targetApp.bundleID == "com.apple.finder" {
            snap.finderSelection = await finderSelection()
            for (index, file) in snap.finderSelection.prefix(4).enumerated() {
                snap.candidates.append(candidate(
                    forFile: file, title: file.lastPathComponent,
                    source: .finderSelection,
                    confidence: index == 0 ? 0.90 : 0.62,
                    detail: snap.finderSelection.count > 1
                        ? "Finder me \(snap.finderSelection.count) files select hain"
                        : "Finder me select ki hui file"))
            }
            if snap.finderSelection.isEmpty {
                snap.notes.append("Finder saamne hai par kuch select nahi hai (ya Automation grant nahi mila).")
            }
        }

        // Clipboard: always, but clearly weaker — it may be stale.
        let pasteboard = NSPasteboard.general
        snap.clipboardText = pasteboard.string(forType: .string) ?? ""
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            snap.clipboardFiles = urls.filter { $0.isFileURL }
        }
        snap.clipboardURL = Self.firstWebURL(in: snap.clipboardText)
        if let link = snap.clipboardURL {
            let isVideo = YouTubeURLParser.parse(link.absoluteString) != nil
            // A clipboard link that matches the open tab is the same
            // thing twice, not ambiguity — boost instead of duplicating.
            if snap.browserURL == link.absoluteString,
               let index = snap.candidates.firstIndex(where: {
                   $0.source == .browserTab }) {
                snap.candidates[index].confidence =
                    min(0.97, snap.candidates[index].confidence + 0.04)
                snap.candidates[index].detail += " (clipboard par bhi yahi link hai)"
            } else {
                snap.candidates.append(ContextCandidate(
                    kind: isVideo ? .video : .link,
                    title: link.host ?? link.absoluteString,
                    url: link,
                    source: .clipboard,
                    confidence: 0.58,
                    detail: "clipboard par copy kiya link — purana bhi ho sakta hai"))
            }
        }
        for file in snap.clipboardFiles.prefix(2) {
            snap.candidates.append(candidate(
                forFile: file, title: file.lastPathComponent,
                source: .clipboard, confidence: 0.55,
                detail: "clipboard par copy ki file"))
        }

        // Optional pixels: front window first, whole screen fallback.
        if includeScreenCapture {
            await attachScreenCapture(to: &snap, targetPID: targetApp?.pid)
        }

        snap.candidates.sort { $0.confidence > $1.confidence }
        lastSnapshot = snap
        return snap
    }

    func resolveVideo() async -> ContextResolution {
        resolution(for: .video, in: await resolve())
    }

    func resolvePhoto() async -> ContextResolution {
        resolution(for: .photo, in: await resolve())
    }

    func resolveLink() async -> ContextResolution {
        resolution(for: .link, in: await resolve())
    }

    private func resolution(for kind: ContextCandidateKind,
                            in snap: ContextSnapshot) -> ContextResolution {
        let question = clarifyingQuestion(for: snap, wanting: kind)
        let best = snap.candidates(for: kind).first
        return ContextResolution(
            candidate: question == nil ? best : nil,
            snapshot: snap,
            clarifyingQuestion: question)
    }

    /// Ambiguity detection. Returns the Hinglish question to ask Jay,
    /// or nil when one candidate clearly wins. Rules: nothing found →
    /// ask where it is; top two distinct targets within 0.15 confidence
    /// → ask which; a lone weak candidate (< 0.5) → confirm first.
    func clarifyingQuestion(for snap: ContextSnapshot,
                            wanting kind: ContextCandidateKind) -> String? {
        let options = snap.candidates(for: kind)
        guard let top = options.first else {
            let notes = snap.notes.first.map { " \($0)" } ?? ""
            return "Sir, screen par koi \(kind.hinglishLabel) pakka nahi mila.\(notes) Woh \(kind.hinglishLabel) saamne kholiye, Finder me select kijiye, ya link copy karke phir boliye — main guess nahi karunga."
        }
        if let second = options.dropFirst().first,
           second.displayName != top.displayName,
           top.confidence - second.confidence < 0.15 {
            return "Sir, do \(kind.hinglishLabel) dikh rahe hain — kaunsi wali? 1) “\(top.displayName)” (\(top.source.label)) ya 2) “\(second.displayName)” (\(second.source.label))? Naam bol dijiye ya sahi wali saamne laakar phir boliye."
        }
        if top.confidence < 0.50 {
            return "Sir, pakka nahi hai — kya aap “\(top.displayName)” (\(top.source.label)) ki baat kar rahe hain? Haan boliye, ya sahi \(kind.hinglishLabel) saamne laaiye."
        }
        return nil
    }

    // MARK: - Signals (AX / AppleScript / clipboard helpers)

    private func candidate(forFile file: URL, title: String,
                           source: ContextSource, confidence: Double,
                           detail: String) -> ContextCandidate {
        let ext = file.pathExtension.lowercased()
        let kind: ContextCandidateKind =
            Self.videoExtensions.contains(ext) ? .video
            : Self.photoExtensions.contains(ext) ? .photo : .file
        return ContextCandidate(kind: kind, title: title, fileURL: file,
                                source: source, confidence: confidence,
                                detail: detail)
    }

    /// Focused-window title + document URL via Accessibility. The
    /// document attribute is how Preview/QuickTime/editors expose the
    /// open file; many apps simply do not set it (then title only).
    private func axWindowInfo(pid: pid_t) -> (title: String, documentURL: URL?) {
        let app = AXUIElementCreateApplication(pid)
        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            app, kAXFocusedWindowAttribute as CFString, &windowRef) == .success,
            let windowRef else { return ("", nil) }
        // AXUIElement is a CF type; the cast is the documented pattern.
        let window = windowRef as! AXUIElement
        var title = ""
        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            window, kAXTitleAttribute as CFString, &titleRef) == .success,
           let value = titleRef as? String {
            title = value
        }
        var documentURL: URL?
        var docRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            window, kAXDocumentAttribute as CFString, &docRef) == .success,
           let docRef {
            if let url = docRef as? URL {
                documentURL = url
            } else if let string = docRef as? String {
                documentURL = URL(string: string)
                    ?? URL(fileURLWithPath: string)
            }
            if let doc = documentURL, !doc.isFileURL {
                documentURL = nil   // web documents are the tab's job
            }
        }
        return (title, documentURL)
    }

    private func safariCurrentTab() async -> (title: String, url: String)? {
        let script = """
        tell application "Safari"
            if (count of windows) = 0 then return ""
            set t to current tab of front window
            return (name of t) & "\\n" & (URL of t)
        end tell
        """
        guard let result = await runAppleScript(script),
              !result.isEmpty else { return nil }
        let parts = result.components(separatedBy: "\n")
        guard parts.count > 1, !parts[1].isEmpty else { return nil }
        return (parts[0], parts[1])
    }

    private func finderSelection() async -> [URL] {
        let script = """
        tell application "Finder"
            set out to ""
            repeat with itemRef in (get selection)
                set out to out & (POSIX path of (itemRef as alias)) & "\\n"
            end repeat
            return out
        end tell
        """
        guard let result = await runAppleScript(script) else { return [] }
        return result.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { URL(fileURLWithPath: $0) }
    }

    /// Fixed in-code scripts only — voice text never becomes script
    /// code. Runs /usr/bin/osascript off the main actor with a hard
    /// timeout so a hung Automation prompt cannot freeze the HUD.
    private func runAppleScript(_ source: String,
                                timeout: TimeInterval = 4) async -> String? {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", source]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            do { try process.run() } catch { return nil }
            let killer = DispatchWorkItem {
                if process.isRunning { process.terminate() }
            }
            DispatchQueue.global().asyncAfter(
                deadline: .now() + timeout, execute: killer)
            process.waitUntilExit()
            killer.cancel()
            guard process.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }

    static func firstWebURL(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed),
           url.scheme == "http" || url.scheme == "https" {
            return url
        }
        guard let detector = try? NSDataDetector(
            types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        for match in detector.matches(in: trimmed, range: range) {
            if let url = match.url,
               url.scheme == "http" || url.scheme == "https" {
                return url
            }
        }
        return nil
    }

    /// Best-effort: window title that looks like a file name, matched
    /// exactly in the folders Jay actually keeps media in. Shallow
    /// search only — no disk crawl, no guessing similar names.
    private func locateFile(namedLike title: String) -> URL? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = (name as NSString).pathExtension.lowercased()
        guard Self.videoExtensions.contains(ext)
                || Self.photoExtensions.contains(ext) else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser
        for folder in ["Desktop", "Documents", "Downloads", "Movies",
                       "Pictures"] {
            let candidate = home.appendingPathComponent(folder)
                .appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    // MARK: - Screen capture + OCR + colour (sampled frames, honestly)

    /// Capture the target app's front window when its window ID can be
    /// found, else the whole screen. Uses /usr/sbin/screencapture (the
    /// CGWindowListCreateImage path is deprecated on macOS 14; window
    /// IDs still come from CGWindowListCopyWindowInfo). The PNG lands
    /// in Application Support/JarvisMac/context/ so Jay can inspect
    /// exactly what Jarvis saw. OCR + colour stats are attached to the
    /// snapshot; no audio is captured, ever, by this file.
    func captureScreen(targetPID: pid_t? = nil) async -> URL? {
        guard CGPreflightScreenCaptureAccess() else {
            statusLine = "Screen Recording grant nahi hai, sir — screenshot nahi le sakta. System Settings → Privacy → Screen Recording me Jarvis on kijiye."
            return nil
        }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let url = Self.contextDirectory.appendingPathComponent(
            "screen-\(stamp.string(from: Date())).png")
        var arguments = ["-x", "-t", "png"]
        if let targetPID, let windowID = frontWindowID(pid: targetPID) {
            arguments.append("-l\(windowID)")
        }
        arguments.append(url.path)
        let ok = await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL =
                URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = arguments
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            do { try process.run() } catch { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }.value
        guard ok, FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        return url
    }

    private func frontWindowID(pid: pid_t) -> CGWindowID? {
        guard let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in info {
            let owner = (window[kCGWindowOwnerPID as String] as? NSNumber)?
                .int32Value
            let layer = (window[kCGWindowLayer as String] as? NSNumber)?
                .intValue ?? -1
            guard owner == pid, layer == 0,
                  let number = window[kCGWindowNumber as String] as? NSNumber
            else { continue }
            return CGWindowID(number.uint32Value)
        }
        return nil
    }

    private func attachScreenCapture(to snap: inout ContextSnapshot,
                                     targetPID: pid_t?) async {
        guard snap.screenRecordingGranted else {
            snap.notes.append("Screen Recording grant nahi hai — screenshot/OCR nahi ho sakta.")
            return
        }
        guard let shot = await captureScreen(targetPID: targetPID) else {
            snap.notes.append("Screenshot fail ho gaya, sir — baaki signals se kaam chala raha hoon.")
            return
        }
        snap.screenshotURL = shot
        snap.ocrText = await Self.ocrText(at: shot)
        snap.screenColour = PhotoStudioEngine.shared.analysePhoto(at: shot)
        snap.candidates.append(ContextCandidate(
            kind: .screen,
            title: snap.windowTitle.isEmpty
                ? "Screen par jo dikh raha hai" : snap.windowTitle,
            fileURL: shot,
            source: .screenCapture,
            confidence: 0.70,
            detail: "screenshot + OCR (\(snap.ocrText.count) characters padhe) — sampled frame hai, video/audio nahi"))
    }

    /// Vision OCR, on-device. Roman-script Hinglish reads as English
    /// text; Devanagari is best-effort only and the reply never claims
    /// more than the characters actually recognised.
    static func ocrText(at url: URL) async -> String {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return "" }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["en-US"]
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            do { try handler.perform([request]) } catch { return "" }
            let lines = (request.results ?? []).compactMap {
                $0.topCandidates(1).first?.string
            }
            return lines.joined(separator: "\n")
        }.value
    }

    // MARK: - Commands ("ye wala …")

    /// Router entry point. Nil = not a context command, keep routing.
    /// Matches only clear deictic phrasing ("ye wala", "is photo",
    /// "this one") so ordinary commands are never stolen.
    func handleVoiceCommand(_ transcript: String) async -> String? {
        let cmd = transcript.lowercased()
        let deictic = ["ye wala", "yeh wala", "ye wali", "yeh wali",
                       "is video", "is photo", "is clip", "this video",
                       "this photo", "this clip", "this one", "ye video",
                       "ye photo", "ye clip", "screen par", "saamne wala",
                       "saamne wali"]
        guard deictic.contains(where: { cmd.contains($0) }) else { return nil }

        // Note: "is photo jaisa grade lagao" stays PhotoStudio's
        // matchReference intent; copy needs the word copy/seekho.
        if cmd.contains("style copy") || cmd.contains("style seekho")
            || cmd.contains("colour copy")
            || cmd.contains("color copy") {
            return await copyThisPhotoStyle()
        }
        if cmd.contains("style lagao") || cmd.contains("style apply")
            || cmd.contains("wahi style") || cmd.contains("copy kiya style") {
            return await applyCopiedStyleToCurrentPhoto()
        }
        if cmd.contains("edit karo") || cmd.contains("edit kar do")
            || cmd.contains("edit this") {
            return await editThisClip()
        }
        if cmd.contains("seekho") || cmd.contains("learn")
            || cmd.contains("samjho") || cmd.contains("notes banao") {
            return await learnThisVideo()
        }
        if cmd.contains("kya hai") || cmd.contains("kya dikh")
            || cmd.contains("what is this") || cmd.contains("batao ye") {
            let snap = await resolve(includeScreenCapture: true)
            var reply = "Sir, \(snap.summary)."
            if !snap.ocrText.isEmpty {
                reply += " Screen par padha: “\(String(snap.ocrText.prefix(300)))”"
            }
            if let note = snap.notes.first { reply += " \(note)" }
            statusLine = reply
            return reply
        }
        return nil
    }

    /// "Ye wala video seekho." YouTube link (tab/clipboard) → caption
    /// learning + doubt questions. Local file → EditEngine style
    /// profile from sampled frames. Anything else → honest OCR-only
    /// description; no audio is captured and Jarvis says so.
    func learnThisVideo() async -> String {
        isWorking = true
        defer { isWorking = false }
        let resolution = await resolveVideo()
        if let question = resolution.clarifyingQuestion {
            statusLine = question
            return question
        }
        guard let candidate = resolution.candidate else {
            return "Sir, video mila hi nahi. Saamne kholiye ya link copy karke phir boliye."
        }

        if let url = candidate.url,
           YouTubeURLParser.parse(url.absoluteString) != nil {
            do {
                let note = try await YouTubeLearningStore.shared.learn(
                    urlString: url.absoluteString)
                let doubts = YouTubeLearningStore.shared
                    .generateDoubts(for: note)
                var reply = "Seekh liya, sir: “\(note.title)” by \(note.creator). \(note.lessons.count) lessons note kiye (\(note.qualityLabel))."
                if let first = doubts.first {
                    reply += " Ek sawaal mera bhi hai, taaki galat na seekhu: \(first.question)"
                    if doubts.count > 1 {
                        reply += " (kul \(doubts.count) sawaal rakhe hain — jawab dijiye, notes me save kar dunga.)"
                    }
                }
                statusLine = reply
                return reply
            } catch {
                let message = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
                statusLine = message
                return message
            }
        }

        if let file = candidate.fileURL {
            let name = file.deletingPathExtension().lastPathComponent
            if let profile = await EditEngine.shared.analyzeReference(
                url: file, name: "Ye wala: \(name)") {
                let reply = "Seekh liya, sir — “\(file.lastPathComponent)” ka edit style profile bana diya: \(profile.shotCount) shots, average \(String(format: "%.1f", profile.averageShotSeconds))s per shot, captions \(profile.captionStyle.present ? "hain (\(profile.captionStyle.position))" : "nahi dikhe"). Ye sampled frames se hai; audio ka matlab main isse nahi samjha."
                statusLine = reply
                return reply
            }
            return "Sir, “\(file.lastPathComponent)” analyse nahi ho paya. File khul rahi hai ya nahi, ek baar check kijiye."
        }

        // Web video without captions access: sampled frame + OCR only.
        var snap = resolution.snapshot
        await attachScreenCapture(to: &snap, targetPID: nil)
        lastSnapshot = snap
        var reply = "Sir, ye YouTube link nahi hai, to captions se seekhne ka raasta nahi hai — aur main system audio capture nahi karta, to awaaz sunke bhi nahi seekh sakta."
        if !snap.ocrText.isEmpty {
            reply += " Screen ke sampled frame se itna padha: “\(String(snap.ocrText.prefix(300)))”."
        } else {
            reply += " Screenshot se bhi kuch padha nahi gaya."
        }
        reply += " YouTube link ho to copy karke “ye video seekho” boliye, pura seekh lunga."
        statusLine = reply
        return reply
    }

    /// "Is photo ka style copy karo." File → PhotoStudio reference
    /// learning. Screen-only → colour stats + OCR from a screenshot,
    /// saved as JSON. Either way only parameters are copied.
    func copyThisPhotoStyle(name: String? = nil) async -> String {
        isWorking = true
        defer { isWorking = false }
        let resolution = await resolvePhoto()
        let candidate = resolution.candidate

        if let file = candidate?.fileURL, candidate?.kind == .photo {
            let styleName = name ?? "Copy: \(file.deletingPathExtension().lastPathComponent)"
            if let learned = PhotoStudioEngine.shared.learnReference(
                url: file, name: styleName) {
                PhotoStudioEngine.shared.useReferenceStyle(learned)
                saveCopiedStyle(CopiedPhotoStyle(
                    name: learned.name,
                    sourceDescription: file.path,
                    stats: learned.stats))
                let reply = "Style copy ho gaya, sir: “\(learned.name)” — \(learned.stats.summary). Sirf colour parameters copy hue hain, photo ke pixels nahi. Ab apni photo saamne laakar “wahi style lagao” boliye."
                statusLine = reply
                return reply
            }
            return "Sir, “\(file.lastPathComponent)” padh nahi paya — style copy nahi hua."
        }

        if let question = resolution.clarifyingQuestion,
           resolution.snapshot.candidates(for: .photo).count > 1 {
            statusLine = question
            return question
        }

        // Screen fallback: screenshot colour + OCR, honestly labelled.
        var snap = resolution.snapshot
        await attachScreenCapture(to: &snap, targetPID: nil)
        lastSnapshot = snap
        guard let stats = snap.screenColour else {
            let reply = "Sir, photo file bhi nahi mili aur screenshot bhi nahi ho paya. \(snap.notes.first ?? "Photo saamne kholiye ya Finder me select kijiye, phir boliye.")"
            statusLine = reply
            return reply
        }
        let styleName = name ?? "Copy: screen \(snap.windowTitle.isEmpty ? snap.frontAppName : snap.windowTitle)"
        let reference = PhotoReferenceStyle(
            name: styleName,
            sourceFileName: snap.screenshotURL?.lastPathComponent ?? "screen",
            stats: stats)
        PhotoStudioEngine.shared.useReferenceStyle(reference)
        saveCopiedStyle(CopiedPhotoStyle(
            name: styleName,
            sourceDescription: "screen capture (\(snap.frontAppName))",
            stats: stats,
            ocrText: snap.ocrText))
        var reply = "Screen se style copy kiya, sir: “\(styleName)” — \(stats.summary). Sach ye hai ki ye screenshot ke colour parameters hain, asli photo file ka grade nahi; UI ke rang bhi isme mile hue hain."
        if !snap.ocrText.isEmpty {
            reply += " Screen par text bhi padha aur style ke saath save kar diya."
        }
        statusLine = reply
        return reply
    }

    /// "Wahi style is photo par lagao." Exports an edited copy next to
    /// Jay's exports folder; the original is never overwritten. Uses
    /// PhotoStudio's own adjustment maths + render pipeline (CoreImage)
    /// so the result matches what the Photo Studio sliders would do.
    func applyCopiedStyleToCurrentPhoto(strength: Double = 0.8) async -> String {
        isWorking = true
        defer { isWorking = false }
        guard let style = copiedStyle else {
            return "Sir, abhi koi style copy hi nahi hai. Pehle reference photo saamne laakar “is photo ka style copy karo” boliye."
        }
        let resolution = await resolvePhoto()
        if let question = resolution.clarifyingQuestion {
            statusLine = question
            return question
        }
        guard let file = resolution.candidate?.fileURL,
              resolution.candidate?.kind == .photo else {
            return "Sir, lagane ke liye photo file saamne nahi mili. Apni photo Preview/Finder me kholiye ya select kijiye, phir “wahi style lagao” boliye."
        }
        if file.path == style.sourceDescription {
            return "Sir, ye wahi reference photo hai jisse style copy kiya tha — ispar lagane ka matlab nahi. Apni doosri photo saamne laaiye."
        }
        guard let current = PhotoStudioEngine.shared.analysePhoto(at: file)
        else {
            return "Sir, “\(file.lastPathComponent)” padh nahi paya — export nahi hua, original safe hai."
        }
        let adjustments = PhotoStudioEngine.adjustments(
            matching: style.stats, from: current, strength: strength)
        // Phase 5.1: final photo edit/export happens in Photos/editor.
        if !SettingsStore.load().allowInJarvisPhotoExport {
            let engine = PhotoStudioEngine.shared
            engine.importPhotos([file])
            if let imported = engine.items.first(where: { $0.url == file }) {
                engine.select(id: imported.id)
            }
            engine.adjustments = adjustments
            engine.referenceStyle = PhotoReferenceStyle(
                name: style.name, sourceFileName: style.sourceDescription,
                stats: style.stats)
            let reply = engine.prepareAndOpenInEditor()
                + " “\(style.name)” style taiyaar hai, sir — grade sheet ke values \(AppDelegationRouter.shared.preferredLabel(category: .photoEdit, settings: SettingsStore.load())) me lagakar export wahi kijiye. Original safe hai."
            statusLine = reply
            return reply
        }
        let item = PhotoItem(url: file)
        guard let rendered = PhotoStudioEngine.shared.render(
            item: item, adjustments: adjustments, crop: .original,
            text: nil, maxDimension: nil) else {
            return "Sir, render fail ho gaya — export nahi hua, original safe hai."
        }
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures/Jarvis Exports", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        let base = file.deletingPathExtension().lastPathComponent
        var output = folder.appendingPathComponent("\(base)-styled.jpg")
        var counter = 2
        while FileManager.default.fileExists(atPath: output.path) {
            output = folder.appendingPathComponent(
                "\(base)-styled-\(counter).jpg")
            counter += 1
        }
        guard Self.writeJPEG(rendered, to: output) else {
            return "Sir, export likh nahi paya (\(output.path)). Original safe hai."
        }
        PhotoStudioEngine.shared.lastExports = [output]
        let reply = "Ho gaya, sir — “\(style.name)” style \(file.lastPathComponent) par laga kar copy export kar di: \(output.path). Original waise ka waisa hai. Ye statistical colour match hai, pixel-clone nahi — pasand na aaye to Photo Studio me strength ghata-badha sakte hain."
        statusLine = reply
        return reply
    }

    private static func writeJPEG(_ image: CGImage, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.92,
        ]
        CGImageDestinationAddImage(destination, image,
                                   options as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    /// "Ye clip edit karo." Local file → EditEngine plan + draft render
    /// with the named/last learned profile. No profile yet → the clip
    /// itself is analysed as the reference and Jarvis says so plainly
    /// (its own rhythm, not a borrowed style). YouTube/web video →
    /// cannot edit what is not Jay's file; offers learning instead.
    func editThisClip(profileName: String? = nil,
                      transcript: String? = nil) async -> String {
        isWorking = true
        defer { isWorking = false }
        let resolution = await resolveVideo()
        if let question = resolution.clarifyingQuestion {
            statusLine = question
            return question
        }
        guard let candidate = resolution.candidate else {
            return "Sir, clip mila hi nahi. Finder me select kijiye ya QuickTime me kholiye, phir boliye."
        }
        guard let file = candidate.fileURL else {
            return "Sir, ye browser wala video hai — dusre ka video main edit/download nahi karunga. “Ye video seekho” boliye to iska style seekh kar aapke clip par laga dunga."
        }

        var profile = profileName.flatMap { name in
            EditEngine.shared.profiles.first { $0.name == name }
        } ?? EditEngine.shared.profiles.last
        var borrowedNote = ""
        if profile == nil {
            profile = await EditEngine.shared.analyzeReference(
                url: file,
                name: "Ye wala: \(file.deletingPathExtension().lastPathComponent)")
            borrowedNote = " Koi purana style profile nahi tha, to isi clip ki rhythm ko reference banaya hai — kisi aur ka style borrow nahi hua."
        }
        guard let profile else {
            return "Sir, “\(file.lastPathComponent)” analyse nahi ho paya — edit shuru nahi hua."
        }
        guard let plan = await EditEngine.shared.makePlan(
            profile: profile, clipURL: file, transcript: transcript) else {
            return "Sir, edit plan nahi ban paya. \(EditEngine.shared.statusLine)"
        }
        // Phase 5.1: timeline opens in the editor app; export there.
        if SettingsStore.load().allowInJarvisVideoRender,
           AppDelegationRouter.shared.resolve(
               category: .videoEdit, settings: SettingsStore.load()) == nil {
            if let draft = await EditEngine.shared.renderDraft(
                plan: plan, clipURL: file, sfxFolder: nil) {
                let reply = "Fallback draft ready, sir: \(draft.path). Profile “\(profile.name)” use hua.\(borrowedNote) \(plan.summary)"
                statusLine = reply
                return reply
            }
        }
        let handoff = EditEngine.shared.prepareAndOpenInEditor(
            plan: plan, clipURL: file)
        let reply = "\(handoff) Profile “\(profile.name)” use hua.\(borrowedNote) \(plan.summary)"
        statusLine = reply
        return reply
    }
}
