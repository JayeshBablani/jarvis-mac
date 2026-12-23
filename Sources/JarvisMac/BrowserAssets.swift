// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import SwiftUI
import AppKit
import UserNotifications

// MARK: - BrowserAssets (Module A: app access, Chrome control, Asset Scout)
//
// What this module does
// ---------------------
// 1. App-access permission model: Jay decides, per app (Chrome, Final Cut,
//    DaVinci Resolve, CapCut, Photos, Finder, Preview), whether Jarvis may
//    control it. Default for every app is "ask". Choices persist in
//    UserDefaults. This is Jarvis's OWN gate, on top of macOS Automation /
//    Accessibility permissions — it never replaces or bypasses those.
// 2. Chrome control through AppleScript (NSAppleScript) with an NSWorkspace
//    fallback: open a URL / new tab, run a search, read the current tab's
//    title + URL, YouTube search, and opening the YouTube Audio Library.
// 3. Asset Scout: from an edit brief (mood, BPM, SFX kinds — or derived
//    from EditEngine's EditStyleProfile / EditPlan) Jarvis finds music and
//    SFX from LICENSED sources only and, under Jay's standing
//    auto-download permission (ON by default, with a storage cap and a
//    pause/disable switch), downloads the best clearly-licensed match
//    itself, logs licence + attribution in an asset ledger, and notifies
//    Jay afterwards with what was fetched and from where. Every fetched
//    asset has a one-tap Remove/Undo. If the toggle is OFF, the same
//    candidate list becomes a manual approval gate instead.
// 4. A Downloads-folder watcher: for sources that only allow downloading
//    through their own web UI (YouTube Audio Library, Pixabay, Mixkit),
//    Jarvis opens the page and then watches ~/Downloads so a file Jay
//    downloads there is ingested into the asset library + ledger.
//
// COPYRIGHT HARD RULE (built in, not a setting)
// ---------------------------------------------
// Jarvis NEVER rips or downloads copyrighted music/SFX from YouTube, never
// uses yt-dlp or any stream ripper, and never downloads an asset whose
// licence is unclear — unclear candidates are skipped automatically in
// favour of the next clearly-licensed one, without asking. Meme/trending
// sounds are search-and-listen only, with a rights-unclear warning,
// because a trending sound being popular does not make it licensed for
// Jay's commercial reels. Licensed alternatives offered instead:
// YouTube Audio Library, Pixabay, Freesound (CC), Mixkit, and CC audio
// indexed by Openverse (the no-key API used for autonomous fetching).
//
// Audit: every app/browser/asset action is appended to the existing
// AuditLog (~/Library/Application Support/JarvisMac/audit.log).
// Ledger: ~/Library/Application Support/JarvisMac/asset-ledger.json
// Assets: ~/Movies/Jarvis Assets/{Music,SFX}
//
// Honest limits: written on a Linux VM, not yet compiled (same status as
// the rest of v0.2.0). AppleScript control of Chrome needs Jay to approve
// the macOS Automation prompt once. Autonomous fetching uses the public
// Openverse CC-audio API (no key); Pixabay/Freesound/Mixkit/YouTube Audio
// Library have no free no-key download API, so for those Jarvis opens the
// licensed search page and ingests via the Downloads watcher.

// MARK: - Audit helper

enum BrowserAssetAudit {
    /// Every app/browser/asset action goes through here so the audit log
    /// has one greppable prefix: "BROWSER-ASSET".
    static func log(_ message: String) {
        AuditLog.append("BROWSER-ASSET: \(message)")
    }
}

// MARK: - Managed apps + access levels

/// Apps Jarvis may be asked to control. Jay gates each one separately.
enum ManagedApp: String, CaseIterable, Codable, Identifiable {
    case chrome
    case finalCut
    case davinciResolve
    case capCut
    case photos
    case finder
    case preview

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .chrome: return "Google Chrome"
        case .finalCut: return "Final Cut Pro"
        case .davinciResolve: return "DaVinci Resolve"
        case .capCut: return "CapCut"
        case .photos: return "Photos"
        case .finder: return "Finder"
        case .preview: return "Preview"
        }
    }

    /// Name understood by SystemControl.launchApp(named:).
    var systemControlName: String {
        switch self {
        case .chrome: return "Chrome"
        case .finalCut: return "Final Cut"
        case .davinciResolve: return "DaVinci Resolve"
        case .capCut: return "CapCut"
        case .photos: return "Photos"
        case .finder: return "Finder"
        case .preview: return "Preview"
        }
    }

    var bundleID: String? {
        switch self {
        case .chrome: return "com.google.Chrome"
        case .finalCut: return "com.apple.FinalCut"
        case .davinciResolve: return "com.blackmagic-design.DaVinciResolve"
        case .capCut: return nil // bundle id varies by build; name lookup is used
        case .photos: return "com.apple.Photos"
        case .finder: return "com.apple.finder"
        case .preview: return "com.apple.Preview"
        }
    }

    var iconName: String {
        switch self {
        case .chrome: return "globe"
        case .finalCut: return "film"
        case .davinciResolve: return "slider.horizontal.3"
        case .capCut: return "scissors"
        case .photos: return "photo.on.rectangle"
        case .finder: return "folder"
        case .preview: return "doc.richtext"
        }
    }

    /// Match a spoken command fragment to an app, e.g. "final cut kholo".
    static func fromSpoken(_ text: String) -> ManagedApp? {
        let t = text.lowercased()
        if t.contains("chrome") { return .chrome }
        if t.contains("final cut") || t.contains("finalcut") || t.contains("fcp") { return .finalCut }
        if t.contains("davinci") || t.contains("resolve") { return .davinciResolve }
        if t.contains("capcut") || t.contains("cap cut") { return .capCut }
        if t.contains("photos") || t.contains("photo app") { return .photos }
        if t.contains("finder") { return .finder }
        if t.contains("preview") { return .preview }
        return nil
    }
}

/// Jay's standing decision for one app. `.ask` is the default for all.
enum AppAccessLevel: String, CaseIterable, Codable, Identifiable {
    case ask
    case allow
    case deny

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ask: return "Ask me"
        case .allow: return "Allow"
        case .deny: return "Never"
        }
    }
}

enum AppAccessDecision {
    case allowed
    case denied
    case needsAsk
}

/// A one-off access request waiting for Jay's tap in the HUD/settings.
/// The closure runs only if Jay approves (once or always).
struct PendingAppAccess: Identifiable {
    let id = UUID()
    let app: ManagedApp
    let actionDescription: String
    let perform: () -> Void
}

// MARK: - AppAccessStore

/// Per-app access toggles, persisted in UserDefaults (AppStorage-compatible
/// key; views may also bind @AppStorage to the same key if preferred, but
/// this store is the single writer so the audit log stays complete).
@MainActor
final class AppAccessStore: ObservableObject {
    static let shared = AppAccessStore()

    static let defaultsKey = "JarvisAppAccess.v1"

    @Published private(set) var levels: [ManagedApp: AppAccessLevel] = [:]
    @Published var pendingRequest: PendingAppAccess?

    init() {
        load()
    }

    func level(for app: ManagedApp) -> AppAccessLevel {
        levels[app] ?? .ask
    }

    func setLevel(_ level: AppAccessLevel, for app: ManagedApp) {
        levels[app] = level
        save()
        BrowserAssetAudit.log("app-access set \(app.displayName) = \(level.rawValue)")
    }

    func decision(for app: ManagedApp) -> AppAccessDecision {
        switch level(for: app) {
        case .allow: return .allowed
        case .deny: return .denied
        case .ask: return .needsAsk
        }
    }

    func resetAllToAsk() {
        levels = [:]
        save()
        BrowserAssetAudit.log("app-access reset all apps to ask")
    }

    /// Gate an action behind Jay's per-app decision.
    /// - allow: runs immediately, returns nil (no spoken reply needed).
    /// - deny: does not run; returns a spoken refusal.
    /// - ask: does not run yet; stores a PendingAppAccess for the UI and
    ///   returns a spoken prompt telling Jay to tap Allow in the HUD.
    /// `hindi` leans the spoken reply Hinglish, matching CommandRouter.
    @discardableResult
    func gate(_ app: ManagedApp,
              action: String,
              hindi: Bool,
              perform: @escaping () -> Void) -> String? {
        switch decision(for: app) {
        case .allowed:
            BrowserAssetAudit.log("app-access allowed \(app.displayName): \(action)")
            perform()
            return nil
        case .denied:
            BrowserAssetAudit.log("app-access DENIED \(app.displayName): \(action)")
            return hindi
                ? "Sir, \(app.displayName) ka access aapne band rakha hai. Settings me App Access se allow kar dijiye, phir kar dunga."
                : "Sir, you have \(app.displayName) access switched off. Allow it in Settings, App Access, and I shall proceed."
        case .needsAsk:
            BrowserAssetAudit.log("app-access ASK \(app.displayName): \(action)")
            pendingRequest = PendingAppAccess(app: app,
                                              actionDescription: action,
                                              perform: perform)
            return hindi
                ? "Sir, \(app.displayName) use karne ki permission chahiye. HUD par Allow dabaiye — ek baar ke liye, ya hamesha ke liye."
                : "Sir, I need your permission to use \(app.displayName). Tap Allow in the HUD — once, or always."
        }
    }

    func approvePendingOnce() {
        guard let pending = pendingRequest else { return }
        pendingRequest = nil
        BrowserAssetAudit.log("app-access approved ONCE \(pending.app.displayName): \(pending.actionDescription)")
        pending.perform()
    }

    func approvePendingAlways() {
        guard let pending = pendingRequest else { return }
        pendingRequest = nil
        setLevel(.allow, for: pending.app)
        BrowserAssetAudit.log("app-access approved ALWAYS \(pending.app.displayName): \(pending.actionDescription)")
        pending.perform()
    }

    func denyPending() {
        guard let pending = pendingRequest else { return }
        pendingRequest = nil
        BrowserAssetAudit.log("app-access request denied by Jay \(pending.app.displayName): \(pending.actionDescription)")
    }

    // MARK: Persistence

    private func load() {
        guard let raw = UserDefaults.standard.dictionary(forKey: Self.defaultsKey)
                as? [String: String] else { return }
        var loaded: [ManagedApp: AppAccessLevel] = [:]
        for (key, value) in raw {
            if let app = ManagedApp(rawValue: key),
               let level = AppAccessLevel(rawValue: value) {
                loaded[app] = level
            }
        }
        levels = loaded
    }

    private func save() {
        var raw: [String: String] = [:]
        for (app, level) in levels { raw[app.rawValue] = level.rawValue }
        UserDefaults.standard.set(raw, forKey: Self.defaultsKey)
    }
}

// MARK: - Chrome control (AppleScript + NSWorkspace fallback)

/// Chrome actions. AppleScript is tried first (it can target a new tab and
/// read the current tab); every failure falls back to NSWorkspace via
/// SystemControl, and the outcome is audit-logged either way. Callers must
/// pass the AppAccessStore gate for .chrome before calling these.
@MainActor
enum ChromeControl {

    static let audioLibraryURL = URL(string: "https://www.youtube.com/audiolibrary")!

    static let audioLibraryGuidance =
        "YouTube Audio Library khul gaya, sir. Wahan search box me mood ya "
        + "instrument likhiye, 'Attribution not required' filter lagakar "
        + "safe tracks chuniye, aur download button se file lijiye — main "
        + "Downloads folder dekh raha hoon, file aate hi ledger me licence "
        + "ke saath note kar dunga. Library ke bahar ka koi gaana main "
        + "YouTube se download nahi kar sakta, sir — woh copyrighted hota hai."

    /// Open/activate Chrome itself.
    @discardableResult
    static func openChrome() -> Bool {
        let ok = SystemControl.launchApp(named: "Chrome")
        BrowserAssetAudit.log("chrome open -> \(ok ? "ok" : "FAILED (Chrome not found?)")")
        return ok
    }

    /// Open a URL in Chrome. `newTab` uses AppleScript to make a fresh tab
    /// in the front window (creating a window if none exists); otherwise
    /// the URL is handed to Chrome via NSWorkspace.
    @discardableResult
    static func openURL(_ url: URL, newTab: Bool = true) -> Bool {
        BrowserAssetAudit.log("chrome openURL \(url.absoluteString) newTab=\(newTab)")
        if newTab {
            let script = """
            tell application "Google Chrome"
                activate
                if (count of windows) = 0 then
                    make new window
                end if
                tell front window
                    set newTab to make new tab with properties {URL:"\(escapeForAppleScript(url.absoluteString))"}
                end tell
            end tell
            """
            if runAppleScript(script) != nil {
                BrowserAssetAudit.log("chrome openURL via AppleScript ok")
                return true
            }
            BrowserAssetAudit.log("chrome AppleScript failed, falling back to NSWorkspace")
        }
        let ok = SystemControl.openURL(url, inChrome: true)
        BrowserAssetAudit.log("chrome openURL via NSWorkspace -> \(ok ? "ok" : "FAILED")")
        return ok
    }

    /// Google search in a new Chrome tab.
    @discardableResult
    static func search(_ query: String) -> Bool {
        var components = URLComponents(string: "https://www.google.com/search")!
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components.url else { return false }
        BrowserAssetAudit.log("chrome search \"\(query)\"")
        return openURL(url, newTab: true)
    }

    /// Title + URL of Chrome's active tab, or nil if Chrome has no window
    /// or Automation permission was refused.
    static func currentTab() -> (title: String, url: String)? {
        let script = """
        tell application "Google Chrome"
            if (count of windows) = 0 then return ""
            set t to active tab of front window
            return (title of t) & "\\n" & (URL of t)
        end tell
        """
        guard let result = runAppleScript(script), !result.isEmpty else {
            BrowserAssetAudit.log("chrome currentTab -> none/unavailable")
            return nil
        }
        let parts = result.components(separatedBy: "\n")
        let title = parts.first ?? ""
        let url = parts.count > 1 ? parts[1] : ""
        BrowserAssetAudit.log("chrome currentTab title=\"\(title)\" url=\(url)")
        return (title: title, url: url)
    }

    /// YouTube search results in Chrome. Search-and-listen only: this
    /// never downloads anything (see the copyright hard rule above).
    @discardableResult
    static func youtubeSearch(_ query: String) -> Bool {
        var components = URLComponents(string: "https://www.youtube.com/results")!
        components.queryItems = [URLQueryItem(name: "search_query", value: query)]
        guard let url = components.url else { return false }
        BrowserAssetAudit.log("youtube search \"\(query)\" (listen-only, no download)")
        return openURL(url, newTab: true)
    }

    /// Open the YouTube Audio Library (licensed music/SFX Jay may use).
    @discardableResult
    static func openYouTubeAudioLibrary() -> Bool {
        BrowserAssetAudit.log("youtube audio library open")
        return openURL(audioLibraryURL, newTab: true)
    }

    // MARK: AppleScript plumbing

    /// Runs a fixed, in-code AppleScript. The only interpolated values are
    /// URLs/queries escaped by escapeForAppleScript — voice text never
    /// becomes script code.
    private static func runAppleScript(_ source: String) -> String? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)
        if let error {
            let message = (error[NSAppleScript.errorMessage] as? String) ?? "unknown AppleScript error"
            BrowserAssetAudit.log("chrome AppleScript error: \(message)")
            return nil
        }
        return descriptor.stringValue ?? ""
    }

    private static func escapeForAppleScript(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}

// MARK: - Asset models

enum AssetKind: String, Codable, CaseIterable, Identifiable {
    case music
    case sfx

    var id: String { rawValue }
    var label: String { self == .music ? "Music" : "SFX" }
    var folderName: String { self == .music ? "Music" : "SFX" }
}

/// Where a candidate came from. Only sources whose licence terms are clear
/// are ever auto-downloaded; `.webPreviewOnly` exists so Jay can *hear* a
/// trending/unclear-rights sound in Chrome — Jarvis never downloads it.
enum LicensedSource: String, Codable, CaseIterable, Identifiable {
    case openverseCC          // CC audio index (incl. Freesound CC), direct files
    case youtubeAudioLibrary  // download via YouTube's own UI only
    case pixabay              // Pixabay Content License, via their UI
    case freesound            // CC variants; check each sound's licence
    case mixkit               // Mixkit free licence, via their UI
    case userSupplied         // Jay's own SFX folder — his files, his call
    case webPreviewOnly       // unclear rights: search/open/listen ONLY

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openverseCC: return "Openverse (CC)"
        case .youtubeAudioLibrary: return "YouTube Audio Library"
        case .pixabay: return "Pixabay"
        case .freesound: return "Freesound"
        case .mixkit: return "Mixkit"
        case .userSupplied: return "Your SFX folder"
        case .webPreviewOnly: return "Web preview (rights unclear)"
        }
    }

    /// Plain, factual licence summary shown in the UI. No moralising —
    /// just what is and is not cleared for a commercial reel.
    var licenceSummary: String {
        switch self {
        case .openverseCC:
            return "Creative Commons audio. Jarvis only auto-downloads CC0 / public-domain / CC-BY / CC-BY-SA and logs attribution where the licence asks for it. NC/ND and unclear licences are skipped."
        case .youtubeAudioLibrary:
            return "Free to use in videos under YouTube's Audio Library terms. Some tracks ask for attribution — the track page says so. Download happens in YouTube's own UI; Jarvis then files it from Downloads."
        case .pixabay:
            return "Pixabay Content License: free for commercial use, attribution not required. Download via Pixabay's page; Jarvis files it from Downloads."
        case .freesound:
            return "Each sound carries its own CC licence — CC0 needs nothing, CC-BY needs credit, NC means no commercial use. Jarvis only auto-fetches the clearly-licensed ones."
        case .mixkit:
            return "Mixkit free licence: free for commercial use within their terms. Download via Mixkit's page; Jarvis files it from Downloads."
        case .userSupplied:
            return "Files you put in your own SFX folder. Jarvis can use them in edits and logs them as user-supplied; rights for these are yours to check."
        case .webPreviewOnly:
            return "Rights unclear, so Jarvis will not download or use this in an edit. You can open and listen in Chrome. For trending sounds, the Instagram/TikTok in-app audio library versions are the ones licensed for platform use."
        }
    }

    /// True when Jarvis may download a direct file itself (licence clear
    /// AND the source serves the file directly). UI-only sources return
    /// false and go through the Downloads watcher instead.
    var supportsDirectDownload: Bool {
        switch self {
        case .openverseCC: return true
        case .youtubeAudioLibrary, .pixabay, .freesound, .mixkit,
             .userSupplied, .webPreviewOnly:
            return false
        }
    }
}

enum AssetCandidateStatus: String, Codable {
    case found
    case downloading
    case downloaded
    case openedInBrowser
    case skippedUnclearLicence
    case skippedOverCap
    case failed
    case previewOnly
}

/// One possible asset. `licenceClear` is the gate: auto-download (and the
/// manual Download button) only ever act when it is true AND a direct
/// download URL exists AND the source supports direct download.
struct AssetCandidate: Identifiable, Codable {
    var id: UUID = UUID()
    var title: String
    var kind: AssetKind
    var source: LicensedSource
    /// Human-readable licence, e.g. "CC0", "CC-BY 4.0", "Pixabay Content License".
    var licence: String
    var licenceClear: Bool
    var attributionNeeded: Bool
    var attributionText: String = ""
    /// Page Jay can open to hear/verify the asset.
    var url: URL
    /// Direct audio file, only when the licence + source permit Jarvis
    /// downloading it. Nil for UI-only and preview-only candidates.
    var directDownloadURL: URL?
    /// The search/need that produced this candidate.
    var query: String = ""
    var creator: String = ""
    /// Higher is a better match. Deterministic scoring, shown honestly.
    var score: Double = 0
    var status: AssetCandidateStatus = .found
    var statusNote: String = ""
}

/// One thing the edit needs: a music bed or one kind of SFX.
struct AssetNeed: Identifiable {
    let id = UUID()
    var kind: AssetKind
    var query: String
    var mood: String = ""
    var bpm: Int?
    var sfxKind: String = ""
    var reason: String = ""
}

/// What the scout is fetching for. Simple inputs first (mood / BPM / SFX
/// kinds); convenience initialisers derive them from EditEngine types.
struct AssetBrief {
    var projectName: String = "Untitled edit"
    var mood: String = "funny upbeat"
    var bpm: Int? = 120
    var sfxKinds: [String] = ["whoosh", "pop"]
    var wantMusic: Bool = true
    var durationSeconds: Double?

    init(projectName: String = "Untitled edit",
         mood: String = "funny upbeat",
         bpm: Int? = 120,
         sfxKinds: [String] = ["whoosh", "pop"],
         wantMusic: Bool = true,
         durationSeconds: Double? = nil) {
        self.projectName = projectName
        self.mood = mood
        self.bpm = bpm
        self.sfxKinds = sfxKinds
        self.wantMusic = wantMusic
        self.durationSeconds = durationSeconds
    }

    /// Derive a brief from a learned reference style. Parameters only —
    /// cut rhythm becomes a BPM/mood estimate, transient density becomes
    /// SFX kinds. No reference audio is ever copied (EditEngine's rule).
    init(profile: EditStyleProfile, plan: EditPlan? = nil, projectName: String? = nil) {
        self.projectName = projectName ?? profile.name
        // Fast cutting reads as high-energy comedy; slow cutting as calm.
        let cuts = profile.cutsPerMinute
        if cuts >= 30 {
            self.mood = "funny energetic comedy"
        } else if cuts >= 18 {
            self.mood = "upbeat playful"
        } else if cuts >= 10 {
            self.mood = "light cheerful"
        } else {
            self.mood = "calm gentle"
        }
        // Rough tempo feel from cut rate, clamped to a usable music range.
        self.bpm = min(140, max(85, Int((cuts * 3.2).rounded())))
        var kinds: [String] = []
        if let plan {
            kinds = Array(Set(plan.sfxMarkers.map { $0.kind })).sorted()
        }
        if kinds.isEmpty {
            // Many transients -> punchy hits; few -> gentle whoosh/pop.
            let transientRate = profile.durationSeconds > 0
                ? Double(profile.transientTimes.count) / profile.durationSeconds * 60
                : 0
            kinds = transientRate >= 20 ? ["whoosh", "hit", "pop"] : ["whoosh", "pop"]
        }
        self.sfxKinds = kinds
        self.wantMusic = true
        self.durationSeconds = plan.map { plan in
            plan.segments.reduce(0) { $0 + $1.duration }
        } ?? profile.durationSeconds
    }

    /// Derive a brief from an edit plan alone (SFX kinds from its markers).
    init(plan: EditPlan, mood: String = "funny upbeat", bpm: Int? = 120) {
        self.projectName = plan.profileName
        self.mood = mood
        self.bpm = bpm
        let kinds = Array(Set(plan.sfxMarkers.map { $0.kind })).sorted()
        self.sfxKinds = kinds.isEmpty ? ["whoosh", "pop"] : kinds
        self.wantMusic = true
        self.durationSeconds = plan.segments.reduce(0) { $0 + $1.duration }
    }

    /// Expand the brief into concrete needs (one music bed + one per SFX kind).
    func needs() -> [AssetNeed] {
        var result: [AssetNeed] = []
        if wantMusic {
            var query = "\(mood) background music instrumental"
            if let bpm { query += " \(bpm) bpm" }
            result.append(AssetNeed(kind: .music,
                                    query: query,
                                    mood: mood,
                                    bpm: bpm,
                                    reason: "Music bed for \(projectName)"))
        }
        for kind in sfxKinds where !kind.trimmingCharacters(in: .whitespaces).isEmpty {
            result.append(AssetNeed(kind: .sfx,
                                    query: "\(kind) sound effect",
                                    mood: mood,
                                    bpm: nil,
                                    sfxKind: kind,
                                    reason: "\(kind.capitalized) hits for \(projectName)"))
        }
        return result
    }
}

// MARK: - Asset ledger

enum AssetLedgerStatus: String, Codable {
    case active
    case removed
}

/// One fetched/filed asset with its licence trail. This is the record Jay
/// can show anyone who asks "where did this sound come from?".
struct AssetLedgerEntry: Identifiable, Codable {
    var id: UUID = UUID()
    var title: String
    var kind: AssetKind
    var source: LicensedSource
    var sourceURL: URL
    var licence: String
    var attributionNeeded: Bool
    var attributionText: String
    var downloadedAt: Date = Date()
    var localPath: String
    var fileSizeBytes: Int64 = 0
    var usedInProjects: [String] = []
    var query: String = ""
    var status: AssetLedgerStatus = .active

    var displaySize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    /// Ready-to-paste credit line (empty when no attribution is required).
    var creditLine: String {
        guard attributionNeeded else { return "" }
        if !attributionText.isEmpty { return attributionText }
        return "\"\(title)\" — \(source.displayName), \(licence), \(sourceURL.absoluteString)"
    }
}

// MARK: - Licensed search URLs

/// Search pages on licensed sources. Jarvis opens these in Chrome for
/// sources that only allow downloading through their own UI, and arms the
/// Downloads watcher so the file Jay saves is filed + ledgered.
enum LicensedSearch {
    static func url(source: LicensedSource, need: AssetNeed) -> URL? {
        let query = need.query
        switch source {
        case .youtubeAudioLibrary:
            // The library has no public query parameter; Jay searches
            // inside it (guidance text explains the attribution filter).
            return ChromeControl.audioLibraryURL
        case .pixabay:
            let slug = query.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? query
            let base = need.kind == .music
                ? "https://pixabay.com/music/search/"
                : "https://pixabay.com/sound-effects/search/"
            return URL(string: base + slug + "/")
        case .freesound:
            var components = URLComponents(string: "https://freesound.org/search/")!
            components.queryItems = [
                URLQueryItem(name: "q", value: query),
                // Ask Freesound to pre-filter to CC0 where possible.
                URLQueryItem(name: "f", value: "license:\"Creative Commons 0\"")
            ]
            return components.url
        case .mixkit:
            let base = need.kind == .music
                ? "https://mixkit.co/free-stock-music/"
                : "https://mixkit.co/free-sound-effects/"
            var components = URLComponents(string: base)!
            components.queryItems = [URLQueryItem(name: "q", value: query)]
            return components.url
        case .openverseCC:
            var components = URLComponents(string: "https://openverse.org/search/audio")!
            components.queryItems = [URLQueryItem(name: "q", value: query)]
            return components.url
        case .userSupplied, .webPreviewOnly:
            return nil
        }
    }

    /// Candidate rows representing "search this licensed source" — used in
    /// manual mode and as the fallback when autonomous fetching finds
    /// nothing clearly licensed. These are never auto-downloaded (no
    /// direct file); Jay picks on the page, Jarvis files from Downloads.
    static func searchCandidates(for need: AssetNeed) -> [AssetCandidate] {
        let sources: [LicensedSource] = [.youtubeAudioLibrary, .pixabay, .mixkit, .freesound]
        return sources.compactMap { source in
            guard let url = url(source: source, need: need) else { return nil }
            return AssetCandidate(
                title: "Search \(source.displayName): \(need.query)",
                kind: need.kind,
                source: source,
                licence: source == .youtubeAudioLibrary
                    ? "YouTube Audio Library terms"
                    : (source == .pixabay ? "Pixabay Content License"
                       : (source == .mixkit ? "Mixkit free licence" : "CC (per sound)")),
                licenceClear: true,
                attributionNeeded: source == .youtubeAudioLibrary || source == .freesound,
                url: url,
                directDownloadURL: nil,
                query: need.query,
                score: 0,
                status: .found,
                statusNote: "Opens the licensed search page; download there and Jarvis files it from Downloads."
            )
        }
    }
}

// MARK: - Openverse CC audio client (autonomous fetching, no API key)
//
// Openverse indexes Creative Commons audio (including Freesound CC) and
// serves direct files with licence + attribution metadata. That is what
// makes standing-permission auto-download possible without keys or
// scraping: Jarvis asks for CC0/CC-BY/CC-BY-SA only, skips anything else,
// downloads the file, and ledgers the licence. Anonymous rate limits
// apply; on any failure the scout falls back to opening licensed search
// pages + the Downloads watcher, and says so.

private struct OpenverseResponse: Decodable {
    struct Item: Decodable {
        var id: String?
        var title: String?
        var url: String?
        var foreign_landing_url: String?
        var license: String?
        var license_version: String?
        var creator: String?
        var attribution: String?
        var filetype: String?
    }
    var results: [Item]
}

private enum OpenverseClient {
    /// Licences Jarvis may auto-download for commercial reels.
    /// NC (non-commercial) and ND (no derivatives) are deliberately absent.
    static let allowedLicences: Set<String> = ["cc0", "pdm", "by", "by-sa"]

    static func search(query: String, kind: AssetKind) async throws -> [AssetCandidate] {
        var components = URLComponents(string: "https://api.openverse.org/v1/audio/")!
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "license", value: "cc0,pdm,by,by-sa"),
            URLQueryItem(name: "license_type", value: "commercial,modification"),
            URLQueryItem(name: "filter_dead", value: "false"),
            URLQueryItem(name: "page_size", value: "12")
        ]
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.setValue("JarvisMac/0.2 (personal assistant; licensed asset scout)",
                         forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let decoded = try JSONDecoder().decode(OpenverseResponse.self, from: data)

        let queryTerms = Set(query.lowercased().split(separator: " ").map(String.init))
        var candidates: [AssetCandidate] = []
        for item in decoded.results {
            let licenceCode = (item.license ?? "").lowercased()
            let clear = allowedLicences.contains(licenceCode)
            guard let directString = item.url,
                  let directURL = URL(string: directString),
                  directURL.scheme == "https" || directURL.scheme == "http"
            else { continue }
            let pageURL = item.foreign_landing_url.flatMap(URL.init(string:)) ?? directURL
            let title = (item.title?.isEmpty == false) ? item.title! : "Untitled audio"
            let attributionNeeded = !(licenceCode == "cc0" || licenceCode == "pdm")
            let licenceLabel: String
            switch licenceCode {
            case "cc0": licenceLabel = "CC0"
            case "pdm": licenceLabel = "Public Domain Mark"
            case "by": licenceLabel = "CC-BY \(item.license_version ?? "")".trimmingCharacters(in: .whitespaces)
            case "by-sa": licenceLabel = "CC-BY-SA \(item.license_version ?? "")".trimmingCharacters(in: .whitespaces)
            default: licenceLabel = licenceCode.isEmpty ? "Licence unclear" : licenceCode.uppercased()
            }

            // Deterministic match score: query-term overlap, CC0 bonus,
            // common edit-friendly formats bonus. Shown in the UI as-is.
            let titleTerms = Set(title.lowercased().split(separator: " ").map(String.init))
            var score = Double(queryTerms.intersection(titleTerms).count) * 10
            if licenceCode == "cc0" || licenceCode == "pdm" { score += 15 }
            let ext = directURL.pathExtension.lowercased()
            if ["mp3", "wav", "m4a"].contains(ext) { score += 5 }

            candidates.append(AssetCandidate(
                title: title,
                kind: kind,
                source: .openverseCC,
                licence: licenceLabel,
                licenceClear: clear,
                attributionNeeded: attributionNeeded,
                attributionText: item.attribution ?? "",
                url: pageURL,
                directDownloadURL: clear ? directURL : nil,
                query: query,
                creator: item.creator ?? "",
                score: score,
                status: clear ? .found : .skippedUnclearLicence,
                statusNote: clear ? "" : "Skipped: licence is not cleared for commercial use."
            ))
        }
        return candidates.sorted { $0.score > $1.score }
    }
}

// MARK: - AssetScout

/// The scout + downloader + ledger + Downloads watcher. One shared
/// instance; views observe it, CommandRouter calls the voice handler at
/// the bottom of this file.
@MainActor
final class AssetScout: ObservableObject {
    static let shared = AssetScout()

    // MARK: Standing auto-download permission (Jay's update)
    //
    // ON by default: Jarvis searches licensed sources, picks the best
    // clearly-licensed match, downloads it, ledgers licence/attribution,
    // and notifies Jay afterwards. Unclear-licence candidates are skipped
    // silently in favour of the next licensed one — never asked about,
    // never downloaded. Jay can pause, disable (manual approval mode),
    // set a storage cap, and undo any fetch with one tap.

    private enum DefaultsKey {
        static let autoDownload = "JarvisAssets.autoDownloadEnabled"
        static let paused = "JarvisAssets.autoDownloadPaused"
        static let capMB = "JarvisAssets.storageCapMB"
        static let favourites = "JarvisAssets.favouriteStyles"
    }

    @Published var autoDownloadEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoDownloadEnabled, forKey: DefaultsKey.autoDownload)
            BrowserAssetAudit.log("asset auto-download \(autoDownloadEnabled ? "ENABLED (standing permission)" : "disabled (manual approval mode)")")
        }
    }
    @Published var isPaused: Bool {
        didSet {
            UserDefaults.standard.set(isPaused, forKey: DefaultsKey.paused)
            BrowserAssetAudit.log("asset auto-download \(isPaused ? "PAUSED" : "resumed")")
        }
    }
    /// Hard cap on the Jarvis Assets library size. Downloads that would
    /// cross it are skipped (and logged), never partially kept.
    @Published var storageCapMB: Int {
        didSet {
            UserDefaults.standard.set(storageCapMB, forKey: DefaultsKey.capMB)
            BrowserAssetAudit.log("asset storage cap set to \(storageCapMB) MB")
        }
    }

    @Published private(set) var candidates: [AssetCandidate] = []
    @Published private(set) var ledger: [AssetLedgerEntry] = []
    @Published var statusLine: String =
        "Asset Scout ready, sir. Licensed sources only — unclear rights are skipped, never downloaded."
    @Published var isWorking: Bool = false
    /// Last "fetched X from Y" notice, for the HUD. Also posted as a
    /// macOS notification and audit-logged.
    @Published var lastFetchNotice: String = ""
    @Published var watcherStatus: String = "Downloads watcher idle."
    /// Local favourite-style counts (also mirrored into LearningCore).
    @Published private(set) var favouriteStyles: [String: Int] = [:]

    private var watcherSource: DispatchSourceFileSystemObject?
    private var watcherTask: Task<Void, Never>?
    private var watcherArmedAt: Date?
    private var watcherContext: (source: LicensedSource, licence: String, project: String)?
    private var seenDownloadPaths: Set<String> = []

    init() {
        let defaults = UserDefaults.standard
        // Default ON: only an explicit stored false turns it off.
        if defaults.object(forKey: DefaultsKey.autoDownload) == nil {
            self.autoDownloadEnabled = true
        } else {
            self.autoDownloadEnabled = defaults.bool(forKey: DefaultsKey.autoDownload)
        }
        self.isPaused = defaults.bool(forKey: DefaultsKey.paused)
        let storedCap = defaults.integer(forKey: DefaultsKey.capMB)
        self.storageCapMB = storedCap > 0 ? storedCap : 2048
        self.favouriteStyles = (defaults.dictionary(forKey: DefaultsKey.favourites) as? [String: Int]) ?? [:]
        loadLedger()
    }

    // MARK: Locations

    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let dir = base.appendingPathComponent("JarvisMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var ledgerURL: URL {
        supportDirectory.appendingPathComponent("asset-ledger.json")
    }

    /// ~/Movies/Jarvis Assets
    static var assetsDirectory: URL {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies", isDirectory: true)
        let dir = movies.appendingPathComponent("Jarvis Assets", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func directory(for kind: AssetKind) -> URL {
        let dir = assetsDirectory.appendingPathComponent(kind.folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var downloadsDirectory: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    }

    /// Jay's own SFX folder (EditEngine's default; settings may override
    /// via JarvisSettings.sfxFolder — coordinator can pass that path to
    /// userSuppliedAssets(in:) if set).
    static var userSFXDirectory: URL { EditEngine.defaultSFXDirectory }

    // MARK: Storage cap accounting

    var libraryUsageBytes: Int64 {
        ledger.filter { $0.status == .active }.reduce(0) { $0 + $1.fileSizeBytes }
    }

    var storageCapBytes: Int64 { Int64(storageCapMB) * 1024 * 1024 }

    var usageSummary: String {
        let used = ByteCountFormatter.string(fromByteCount: libraryUsageBytes, countStyle: .file)
        return "\(used) of \(storageCapMB) MB cap"
    }

    private func fitsUnderCap(additionalBytes: Int64) -> Bool {
        libraryUsageBytes + additionalBytes <= storageCapBytes
    }

    // MARK: Scouting

    /// Full run for a brief. In auto mode (standing permission, not
    /// paused): fetch best licensed match per need and download it, then
    /// notify. In manual mode: build the candidate list and wait for
    /// Jay's per-item Download tap. Returns a spoken summary.
    @discardableResult
    func scout(brief: AssetBrief) async -> String {
        guard !isWorking else { return "Sir, Asset Scout pehle se kaam kar raha hai." }
        isWorking = true
        defer { isWorking = false }

        let needs = brief.needs()
        BrowserAssetAudit.log("asset scout start project=\"\(brief.projectName)\" mood=\"\(brief.mood)\" bpm=\(brief.bpm.map(String.init) ?? "-") sfx=\(brief.sfxKinds.joined(separator: ",")) auto=\(autoDownloadEnabled) paused=\(isPaused)")

        var fetched: [AssetLedgerEntry] = []
        var openedFallbacks: [String] = []
        var newCandidates: [AssetCandidate] = []
        // Status marks made while scouting (candidates publish at the end).
        var statusUpdates: [UUID: (AssetCandidateStatus, String)] = [:]

        for need in needs {
            statusLine = "Searching licensed sources: \(need.query)…"
            var found: [AssetCandidate] = []
            do {
                found = try await OpenverseClient.search(query: need.query, kind: need.kind)
                let clear = found.filter { $0.licenceClear && $0.directDownloadURL != nil }
                let skipped = found.count - clear.count
                if skipped > 0 {
                    BrowserAssetAudit.log("asset scout skipped \(skipped) unclear-licence candidate(s) for \"\(need.query)\" (no asking, next licensed candidate used)")
                }
                newCandidates.append(contentsOf: found)
            } catch {
                BrowserAssetAudit.log("asset scout Openverse search failed for \"\(need.query)\": \(error.localizedDescription)")
            }

            let best = found.first { $0.licenceClear && $0.directDownloadURL != nil }

            if autoDownloadEnabled && !isPaused {
                if let best {
                    if let entry = await download(candidate: best, project: brief.projectName) {
                        fetched.append(entry)
                        statusUpdates[best.id] = (.downloaded,
                            "Fetched under standing permission. Undo is one tap in the list.")
                        continue
                    }
                    // Download failed/over cap: fall through to the next
                    // licensed candidates before giving up on this need.
                    var gotOne = false
                    for next in found.dropFirst() where next.licenceClear && next.directDownloadURL != nil {
                        if let entry = await download(candidate: next, project: brief.projectName) {
                            fetched.append(entry)
                            statusUpdates[next.id] = (.downloaded,
                                "Fetched under standing permission.")
                            gotOne = true
                            break
                        }
                    }
                    if gotOne { continue }
                }
                // Nothing clearly licensed could be fetched directly:
                // open the licensed search pages and watch Downloads.
                // This is stated plainly, never dressed up as a download.
                newCandidates.append(contentsOf: LicensedSearch.searchCandidates(for: need))
                openedFallbacks.append(need.query)
            } else {
                // Manual mode / paused: candidates wait for Jay's tap.
                if best == nil {
                    newCandidates.append(contentsOf: LicensedSearch.searchCandidates(for: need))
                }
            }
        }

        for index in newCandidates.indices {
            if let update = statusUpdates[newCandidates[index].id] {
                newCandidates[index].status = update.0
                newCandidates[index].statusNote = update.1
            }
        }
        candidates = newCandidates + candidates.filter { old in
            !newCandidates.contains { $0.id == old.id }
        }
        if candidates.count > 80 { candidates = Array(candidates.prefix(80)) }

        if !openedFallbacks.isEmpty {
            // Open at most the first fallback search to avoid tab spam;
            // the rest are one tap away in the candidate list.
            if let firstNeed = needs.first(where: { openedFallbacks.contains($0.query) }),
               let url = LicensedSearch.url(source: .pixabay, need: firstNeed) {
                // Respect Jay's Chrome access gate even in auto mode.
                _ = AppAccessStore.shared.gate(
                    .chrome, action: "open Pixabay licensed search", hindi: false) {
                    _ = ChromeControl.openURL(url, newTab: true)
                    self.armDownloadsWatcher(source: .pixabay,
                                        licence: "Pixabay Content License (verify on track page)",
                                        project: brief.projectName)
                }
            }
        }

        let summary: String
        if !fetched.isEmpty {
            let list = fetched.map { "\($0.title) (\($0.source.displayName), \($0.licence))" }
                .joined(separator: "; ")
            summary = "Ho gaya, sir. \(fetched.count) licensed asset\(fetched.count == 1 ? "" : "s") fetch kar liye: \(list). "
                + "Sab ledger me licence ke saath note hai, aur list me ek tap se remove/undo bhi hai."
            notify(title: "Jarvis fetched \(fetched.count) licensed asset\(fetched.count == 1 ? "" : "s")",
                   body: list)
            lastFetchNotice = summary
        } else if autoDownloadEnabled && isPaused {
            summary = "Sir, auto-download paused hai, isliye kuch fetch nahi kiya. Candidates list me hain — resume karte hi licensed best match le aaunga, ya aap khud Download daba dijiye."
        } else if !autoDownloadEnabled {
            summary = "Sir, manual mode on hai. Licensed candidates list me ready hain — jo pasand aaye, uspar Download dabaiye. Unclear-licence wale pehle se skip kar diye hain."
        } else if !openedFallbacks.isEmpty {
            summary = "Sir, in needs ke liye direct licensed file nahi mili. Pixabay ki licensed search list me ready hai (Chrome access allowed hai to khul bhi gayi hogi aur Downloads folder dekh raha hoon). Wahan se download kijiye, main file karke ledger me note kar dunga. Baki sources bhi list me hain."
        } else {
            summary = "Sir, is brief ke liye koi clearly-licensed asset nahi mila. Mood ya SFX kind badal kar phir try karte hain — unclear-rights wala main download nahi karunga."
        }
        statusLine = summary
        BrowserAssetAudit.log("asset scout done fetched=\(fetched.count) fallbacks=\(openedFallbacks.count) summary=\"\(summary)\"")
        return summary
    }

    /// Licensed sound-alike: Jay names a vibe/trending sound he likes;
    /// Jarvis fetches a clearly-licensed alternative in that style
    /// instead of the unclear-rights original.
    @discardableResult
    func fetchLicensedSoundAlike(styleDescription: String, project: String) async -> String {
        let brief = AssetBrief(projectName: project,
                               mood: styleDescription,
                               bpm: nil,
                               sfxKinds: [],
                               wantMusic: true)
        BrowserAssetAudit.log("asset sound-alike requested style=\"\(styleDescription)\" project=\"\(project)\"")
        let result = await scout(brief: brief)
        return "Sir, woh exact sound rights-clear nahi hai, isliye usi style ka licensed alternative dhundha hai. " + result
    }

    // MARK: Downloading (licence gate enforced here, always)

    /// Download one candidate. Refuses — in code, not just in copy — when
    /// the licence is unclear, the source is preview/UI-only, there is no
    /// direct file, or the storage cap would be crossed. In manual mode
    /// this is only called from Jay's explicit Download tap; in auto mode
    /// from the scout under standing permission.
    @discardableResult
    func download(candidate: AssetCandidate, project: String) async -> AssetLedgerEntry? {
        guard candidate.licenceClear else {
            BrowserAssetAudit.log("asset download REFUSED unclear licence \"\(candidate.title)\" (\(candidate.licence))")
            markCandidate(candidate.id, status: .skippedUnclearLicence,
                          note: "Licence not cleared for commercial use — skipped.")
            return nil
        }
        guard candidate.source.supportsDirectDownload,
              let directURL = candidate.directDownloadURL else {
            BrowserAssetAudit.log("asset download REFUSED no direct licensed file \"\(candidate.title)\" source=\(candidate.source.rawValue)")
            return nil
        }
        guard directURL.scheme == "https" || directURL.scheme == "http" else {
            BrowserAssetAudit.log("asset download REFUSED bad scheme \(directURL.absoluteString)")
            return nil
        }

        markCandidate(candidate.id, status: .downloading, note: "Downloading…")
        BrowserAssetAudit.log("asset download start \"\(candidate.title)\" from \(candidate.source.displayName) licence=\(candidate.licence) url=\(directURL.absoluteString) project=\"\(project)\"")

        do {
            let (tempURL, response) = try await URLSession.shared.download(from: directURL)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                try? FileManager.default.removeItem(at: tempURL)
                markCandidate(candidate.id, status: .failed, note: "Server did not return the file.")
                BrowserAssetAudit.log("asset download FAILED http for \"\(candidate.title)\"")
                return nil
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? NSNumber)?
                .int64Value ?? 0
            guard size > 0 else {
                try? FileManager.default.removeItem(at: tempURL)
                markCandidate(candidate.id, status: .failed, note: "Downloaded file was empty.")
                return nil
            }
            guard fitsUnderCap(additionalBytes: size) else {
                try? FileManager.default.removeItem(at: tempURL)
                markCandidate(candidate.id, status: .skippedOverCap,
                              note: "Skipped: would cross the \(storageCapMB) MB cap (\(usageSummary)). Raise the cap or remove assets.")
                BrowserAssetAudit.log("asset download SKIPPED over cap \"\(candidate.title)\" size=\(size) usage=\(libraryUsageBytes) cap=\(storageCapBytes)")
                return nil
            }

            let ext = Self.audioExtension(for: directURL, contentType: http.mimeType)
            let fileName = Self.sanitisedFileName(candidate.title) + "-" + String(candidate.id.uuidString.prefix(6)) + "." + ext
            let destination = Self.directory(for: candidate.kind).appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: destination.path) {
                try? FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: tempURL, to: destination)

            let entry = AssetLedgerEntry(
                title: candidate.title,
                kind: candidate.kind,
                source: candidate.source,
                sourceURL: candidate.url,
                licence: candidate.licence,
                attributionNeeded: candidate.attributionNeeded,
                attributionText: candidate.attributionText,
                localPath: destination.path,
                fileSizeBytes: size,
                usedInProjects: [project],
                query: candidate.query
            )
            ledger.insert(entry, at: 0)
            saveLedger()
            recordStylePreference(candidate: candidate, liked: true)
            BrowserAssetAudit.log("asset download OK \"\(entry.title)\" -> \(destination.path) licence=\(entry.licence) attributionNeeded=\(entry.attributionNeeded) size=\(size)")
            return entry
        } catch {
            markCandidate(candidate.id, status: .failed,
                          note: "Download failed: \(error.localizedDescription)")
            BrowserAssetAudit.log("asset download FAILED \"\(candidate.title)\": \(error.localizedDescription)")
            return nil
        }
    }

    /// One-tap remove/undo: file goes to Trash (recoverable), ledger row
    /// is marked removed so the licence trail stays honest.
    @discardableResult
    func removeAsset(entryID: UUID) -> String {
        guard let index = ledger.firstIndex(where: { $0.id == entryID }) else {
            return "Sir, woh asset ledger me nahi mila."
        }
        let entry = ledger[index]
        let fileURL = URL(fileURLWithPath: entry.localPath)
        if FileManager.default.fileExists(atPath: entry.localPath) {
            do {
                try FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
            } catch {
                BrowserAssetAudit.log("asset remove FAILED trash \"\(entry.title)\": \(error.localizedDescription)")
                return "Sir, file Trash me nahi ja payi: \(error.localizedDescription)"
            }
        }
        ledger[index].status = .removed
        saveLedger()
        BrowserAssetAudit.log("asset removed (undo) \"\(entry.title)\" path=\(entry.localPath)")
        return "Hata diya, sir. \"\(entry.title)\" Trash me hai, ledger me removed mark kar diya."
    }

    @discardableResult
    func removeLastFetched() -> String {
        guard let last = ledger.first(where: { $0.status == .active }) else {
            return "Sir, hatane ke liye koi fetched asset nahi hai."
        }
        return removeAsset(entryID: last.id)
    }

    func markUsed(entryID: UUID, project: String) {
        guard let index = ledger.firstIndex(where: { $0.id == entryID }) else { return }
        if !ledger[index].usedInProjects.contains(project) {
            ledger[index].usedInProjects.append(project)
            saveLedger()
            BrowserAssetAudit.log("asset usedIn \"\(ledger[index].title)\" += \"\(project)\"")
        }
    }

    /// Paste-ready credits for a project (only attribution-required rows).
    func attributionSheet(project: String) -> String {
        let rows = ledger.filter {
            $0.status == .active && $0.usedInProjects.contains(project) && $0.attributionNeeded
        }
        if rows.isEmpty {
            return "No attribution required for assets logged under \"\(project)\", sir."
        }
        return rows.map { $0.creditLine }.joined(separator: "\n")
    }

    // MARK: Candidate list helpers

    func markCandidate(_ id: UUID, status: AssetCandidateStatus, note: String) {
        guard let index = candidates.firstIndex(where: { $0.id == id }) else { return }
        candidates[index].status = status
        candidates[index].statusNote = note
    }

    /// Open a candidate's page in Chrome (hear/verify it). For
    /// preview-only/unclear-rights items this is the ONLY action offered.
    func openCandidate(_ candidate: AssetCandidate) {
        BrowserAssetAudit.log("asset candidate open \"\(candidate.title)\" source=\(candidate.source.rawValue) url=\(candidate.url.absoluteString)")
        let gateReply = AppAccessStore.shared.gate(
            .chrome, action: "open \"\(candidate.title)\"", hindi: false) { [self] in
            _ = ChromeControl.openURL(candidate.url, newTab: true)
            markCandidate(candidate.id, status: .openedInBrowser,
                          note: candidate.source == .webPreviewOnly
                            ? "Preview only — rights unclear, so no download. Licensed sound-alike can be fetched instead."
                            : "Opened in Chrome.")
            if candidate.source != .webPreviewOnly && candidate.directDownloadURL == nil {
                armDownloadsWatcher(source: candidate.source,
                                    licence: candidate.licence,
                                    project: "Manual download")
            }
        }
        if let gateReply { statusLine = gateReply }
    }

    /// Jay manually adds a candidate he found (e.g. a direct CC file).
    /// He states the licence; Jarvis still refuses auto/manual download
    /// unless he marks it clear — and the ledger records his statement.
    func addManualCandidate(title: String,
                            kind: AssetKind,
                            pageURL: URL,
                            directDownloadURL: URL?,
                            licence: String,
                            licenceClear: Bool,
                            attributionNeeded: Bool) {
        let candidate = AssetCandidate(
            title: title, kind: kind, source: .openverseCC,
            licence: licence, licenceClear: licenceClear,
            attributionNeeded: attributionNeeded,
            url: pageURL, directDownloadURL: licenceClear ? directDownloadURL : nil,
            query: "manual", score: 0,
            status: licenceClear ? .found : .previewOnly,
            statusNote: licenceClear ? "Added by Jay with stated licence."
                                     : "Added by Jay; licence not marked clear, so preview only."
        )
        candidates.insert(candidate, at: 0)
        BrowserAssetAudit.log("asset manual candidate added \"\(title)\" licence=\(licence) clear=\(licenceClear)")
    }

    // MARK: Unclear-rights preview + platform libraries (boundary)
    //
    // Trending/meme sounds: Jarvis searches and opens them in Chrome so
    // Jay can hear them, and points to the Instagram/TikTok in-app audio
    // libraries where the same sound is licensed for platform use. It
    // does not download, rip, or place unclear-rights audio into an edit.
    // A licensed sound-alike (fetchLicensedSoundAlike) is the alternative
    // Jarvis CAN fetch automatically.

    static let trendingSoundGuidance =
        "Sir, trending sound search karke Chrome me khol diya hai — sun lijiye. "
        + "Us file ko main download karke edit me nahi dalunga, kyunki uske "
        + "rights clear nahi hain. Reel ke liye wahi sound Instagram ya "
        + "TikTok ki in-app audio library se lagana sahi rahega — platform "
        + "par woh licensed hota hai. Ya boliye to usi style ka licensed "
        + "sound-alike abhi fetch kar deta hoon."

    @discardableResult
    func previewTrendingSound(query: String) -> String {
        BrowserAssetAudit.log("asset trending preview search \"\(query)\" (listen-only, rights unclear, no download)")
        var gateReply: String?
        gateReply = AppAccessStore.shared.gate(
            .chrome, action: "preview trending sound \"\(query)\"", hindi: true) {
            _ = ChromeControl.youtubeSearch(query)
            if let url = URL(string: "https://www.instagram.com/reels/audio/") {
                _ = ChromeControl.openURL(url, newTab: true)
            }
        }
        if let gateReply { return gateReply }
        let candidate = AssetCandidate(
            title: "Trending search: \(query)",
            kind: .music,
            source: .webPreviewOnly,
            licence: "Rights unclear",
            licenceClear: false,
            attributionNeeded: true,
            url: URL(string: "https://www.youtube.com/results?search_query="
                     + (query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query))!,
            directDownloadURL: nil,
            query: query,
            status: .previewOnly,
            statusNote: "Listen in Chrome, or use the Instagram/TikTok in-app audio library version in the reel. Jarvis can fetch a licensed sound-alike instead."
        )
        candidates.insert(candidate, at: 0)
        return Self.trendingSoundGuidance
    }

    // MARK: Jay's own SFX folder (user-supplied)
    //
    // Files Jay placed there himself are usable in edits. They are logged
    // as user-supplied; rights for them are Jay's responsibility, stated
    // plainly in the ledger and UI.

    func userSuppliedAssets(in directory: URL? = nil) -> [AssetLedgerEntry] {
        let dir = directory ?? Self.userSFXDirectory
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files
            .filter { Self.audioExtensions.contains($0.pathExtension.lowercased()) }
            .map { file in
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return AssetLedgerEntry(
                    title: file.deletingPathExtension().lastPathComponent,
                    kind: .sfx,
                    source: .userSupplied,
                    sourceURL: file,
                    licence: "User-supplied (Jay's own file; rights are Jay's to check)",
                    attributionNeeded: false,
                    attributionText: "",
                    downloadedAt: Date(),
                    localPath: file.path,
                    fileSizeBytes: Int64(size),
                    usedInProjects: [],
                    query: "user SFX folder"
                )
            }
            .sorted { $0.title < $1.title }
    }

    /// Record that a user-supplied file was used in a project.
    func logUserSuppliedUse(fileURL: URL, project: String) {
        BrowserAssetAudit.log("asset user-supplied used \"\(fileURL.lastPathComponent)\" project=\"\(project)\" (Jay's file, Jay's rights responsibility)")
        if let existing = ledger.firstIndex(where: { $0.localPath == fileURL.path }) {
            markUsed(entryID: ledger[existing].id, project: project)
            return
        }
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        ledger.insert(AssetLedgerEntry(
            title: fileURL.deletingPathExtension().lastPathComponent,
            kind: .sfx,
            source: .userSupplied,
            sourceURL: fileURL,
            licence: "User-supplied (Jay's own file; rights are Jay's to check)",
            attributionNeeded: false,
            attributionText: "",
            localPath: fileURL.path,
            fileSizeBytes: Int64(size),
            usedInProjects: [project],
            query: "user SFX folder"
        ), at: 0)
        saveLedger()
    }

    // MARK: Downloads watcher (UI-only licensed sources)

    /// Watch ~/Downloads for a new audio file after opening a licensed
    /// source page. Uses a DispatchSource on the folder plus a polling
    /// fallback (some browsers write via temp files the source misses).
    /// New files are COPIED into Jarvis Assets (original left alone) and
    /// ledgered under the armed source/licence context. Without context,
    /// a file is ledgered as unverified and flagged for Jay to confirm —
    /// never silently treated as licensed.
    func armDownloadsWatcher(source: LicensedSource, licence: String, project: String) {
        stopDownloadsWatcher()
        watcherContext = (source: source, licence: licence, project: project)
        watcherArmedAt = Date()
        seenDownloadPaths = Set(currentDownloadAudioFiles().map { $0.path })
        watcherStatus = "Watching Downloads for a \(source.displayName) file…"
        BrowserAssetAudit.log("downloads watcher armed source=\(source.rawValue) licence=\"\(licence)\" project=\"\(project)\"")

        let fd = open(Self.downloadsDirectory.path, O_EVTONLY)
        if fd >= 0 {
            let sourceObject = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
            sourceObject.setEventHandler { [weak self] in
                Task { @MainActor in self?.scanDownloads() }
            }
            sourceObject.setCancelHandler { close(fd) }
            sourceObject.resume()
            watcherSource = sourceObject
        }

        watcherTask = Task { [weak self] in
            // Poll for up to 30 minutes, then disarm quietly.
            for _ in 0..<360 {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { return }
                guard let self else { return }
                self.scanDownloads()
                if self.watcherContext == nil { return }
            }
            self?.stopDownloadsWatcher()
            self?.watcherStatus = "Downloads watcher timed out (30 min). Re-open the source page to re-arm."
            BrowserAssetAudit.log("downloads watcher timed out")
        }
    }

    func stopDownloadsWatcher() {
        watcherSource?.cancel()
        watcherSource = nil
        watcherTask?.cancel()
        watcherTask = nil
        watcherContext = nil
        watcherArmedAt = nil
    }

    private func currentDownloadAudioFiles() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.downloadsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return files.filter { Self.audioExtensions.contains($0.pathExtension.lowercased()) }
    }

    private func scanDownloads() {
        guard let context = watcherContext, let armedAt = watcherArmedAt else { return }
        for file in currentDownloadAudioFiles() where !seenDownloadPaths.contains(file.path) {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate) ?? nil
            // Ignore partial browser downloads and anything older than arming.
            if file.pathExtension.lowercased() == "crdownload" { continue }
            if let modified, modified < armedAt.addingTimeInterval(-5) {
                seenDownloadPaths.insert(file.path)
                continue
            }
            seenDownloadPaths.insert(file.path)
            ingestDownloadedFile(file, context: context)
            return // one file per arming; Jay re-opens for the next
        }
    }

    private func ingestDownloadedFile(_ file: URL,
                                      context: (source: LicensedSource, licence: String, project: String)) {
        // Give the browser a moment to finish writing before copying.
        let sizeBefore = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard sizeBefore > 0 else { return }
        guard fitsUnderCap(additionalBytes: Int64(sizeBefore)) else {
            watcherStatus = "Saw \(file.lastPathComponent) but it would cross the \(storageCapMB) MB cap — not filed. Raise the cap or remove assets."
            BrowserAssetAudit.log("downloads ingest SKIPPED over cap \(file.lastPathComponent) size=\(sizeBefore)")
            stopDownloadsWatcher()
            return
        }
        let kind: AssetKind = file.pathExtension.lowercased() == "wav" ? .sfx : .music
        let destination = Self.directory(for: kind).appendingPathComponent(file.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: file, to: destination)
        } catch {
            watcherStatus = "Could not file \(file.lastPathComponent): \(error.localizedDescription)"
            BrowserAssetAudit.log("downloads ingest FAILED \(file.lastPathComponent): \(error.localizedDescription)")
            stopDownloadsWatcher()
            return
        }
        let entry = AssetLedgerEntry(
            title: file.deletingPathExtension().lastPathComponent,
            kind: kind,
            source: context.source,
            sourceURL: LicensedSearch.url(
                source: context.source,
                need: AssetNeed(kind: kind, query: file.deletingPathExtension().lastPathComponent)
            ) ?? file,
            licence: context.licence,
            attributionNeeded: context.source == .youtubeAudioLibrary || context.source == .freesound,
            attributionText: "",
            localPath: destination.path,
            fileSizeBytes: Int64(sizeBefore),
            usedInProjects: [context.project],
            query: "Downloads watcher"
        )
        ledger.insert(entry, at: 0)
        saveLedger()
        watcherStatus = "Filed \(file.lastPathComponent) from Downloads (\(context.source.displayName)). Check the track page if it asked for attribution."
        lastFetchNotice = watcherStatus
        notify(title: "Jarvis filed a licensed asset", body: watcherStatus)
        BrowserAssetAudit.log("downloads ingest OK \"\(entry.title)\" source=\(context.source.rawValue) licence=\"\(context.licence)\" -> \(destination.path)")
        stopDownloadsWatcher()
    }

    // MARK: LearningCore integration
    //
    // Favourite asset styles are recorded through LearningStore's public
    // feedback API (recordFeedback / recordEditFeedback), so they show up
    // in the learning dashboard like everything else Jarvis learns. A
    // small local count is kept too, for ranking future candidates.

    func recordStylePreference(candidate: AssetCandidate, liked: Bool) {
        let styleKey = "\(candidate.kind.rawValue):\(candidate.query.lowercased())"
        if liked {
            favouriteStyles[styleKey, default: 0] += 1
        } else {
            favouriteStyles[styleKey, default: 0] -= 1
        }
        UserDefaults.standard.set(favouriteStyles, forKey: DefaultsKey.favourites)
        LearningStore.shared.recordFeedback(
            topic: "Asset style: \(candidate.query)",
            liked: liked,
            note: "\(candidate.title) from \(candidate.source.displayName) (\(candidate.licence))"
        )
        BrowserAssetAudit.log("asset style preference \(liked ? "liked" : "disliked") \"\(candidate.query)\" via LearningCore")
    }

    func recordAssetFeedback(entry: AssetLedgerEntry, liked: Bool, project: String) {
        LearningStore.shared.recordEditFeedback(
            profileName: project,
            note: "Asset \(liked ? "pasand aaya" : "pasand nahi"): \(entry.title) (\(entry.source.displayName), \(entry.licence))",
            liked: liked
        )
        BrowserAssetAudit.log("asset feedback \(liked ? "liked" : "disliked") \"\(entry.title)\" project=\"\(project)\" via LearningCore")
    }

    // MARK: Notifications

    private func notify(title: String, body: String) {
        let centre = UNUserNotificationCenter.current()
        centre.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let request = UNNotificationRequest(
                identifier: "jarvis-asset-\(UUID().uuidString)",
                content: content, trigger: nil)
            centre.add(request)
        }
        BrowserAssetAudit.log("asset notify \"\(title)\" — \(body)")
    }

    // MARK: Ledger persistence

    private func loadLedger() {
        guard let data = try? Data(contentsOf: Self.ledgerURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        ledger = (try? decoder.decode([AssetLedgerEntry].self, from: data)) ?? []
    }

    private func saveLedger() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(ledger) {
            try? data.write(to: Self.ledgerURL, options: .atomic)
        }
    }

    // MARK: File helpers

    static let audioExtensions: Set<String> = ["mp3", "wav", "m4a", "aac", "ogg", "flac", "aiff", "aif"]

    private static func audioExtension(for url: URL, contentType: String?) -> String {
        let ext = url.pathExtension.lowercased()
        if audioExtensions.contains(ext) { return ext }
        switch contentType {
        case "audio/wav", "audio/x-wav": return "wav"
        case "audio/mp4", "audio/x-m4a": return "m4a"
        case "audio/ogg": return "ogg"
        case "audio/flac": return "flac"
        default: return "mp3"
        }
    }

    private static func sanitisedFileName(_ title: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let cleaned = title.unicodeScalars
            .map { allowed.contains($0) ? Character($0) : "-" }
        var name = String(cleaned)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -_"))
        if name.count > 60 { name = String(name.prefix(60)) }
        return name.isEmpty ? "asset" : name
    }
}

// MARK: - Asset lifecycle cleanup (project tagging + reference counting)
//
// Every Jarvis-downloaded asset is tagged to a project (ledger
// `usedInProjects`, set at fetch time) and reference-counted: an asset is
// "referenced" when a final render, FCPXML/timeline export, or timeline
// actually uses it. The EditEngine/coordinator registers those references
// through AssetLifecycleStore as it renders/exports.
//
// On Jay's final approval for a project (voice: "final hai, approve karta
// hu", or the UI button), Jarvis cleans that project's UNREFERENCED
// Jarvis-downloaded SFX/music plus its temp renders/cache, reports the
// space freed, and keeps: referenced assets, all ledger entries (marked
// removed, never erased — the licence trail stays), Jay's originals,
// user-supplied files, and final exports. Those last three are refused
// in code, not just in copy.
//
// Deletion is Trash by default (recoverable). A Settings option allows
// permanent deletion for Jarvis-managed TEMP files only (temp renders /
// cache) — downloaded assets always go to Trash so an undo is possible.
//
// A periodic sweep only ever PROPOSES orphaned downloads (unreferenced,
// older than a configurable age); Jay approves before anything is
// removed. Voice: "Jarvis, space saaf karo". Every deletion is
// audit-logged.

enum AssetReferenceKind: String, Codable, CaseIterable {
    case finalRender
    case fcpxml
    case timeline
    case edl
}

struct AssetReference: Codable, Identifiable {
    var id: UUID = UUID()
    var entryID: UUID
    var project: String
    var kind: AssetReferenceKind
    var detail: String = ""       // e.g. render file name / timeline name
    var createdAt: Date = Date()
}

enum ManagedTempKind: String, Codable, CaseIterable {
    case tempRender
    case cache
    case intermediate
    // NOTE: there is deliberately no finalExport case. Final exports are
    // never registered as managed temp, so cleanup can never touch them.
}

/// A Jarvis-created temp file (draft render, cache, intermediate) tagged
/// to a project. Only files under Jarvis-managed locations may be
/// registered; registration refuses anything else.
struct ManagedTempFile: Codable, Identifiable {
    var id: UUID = UUID()
    var project: String
    var path: String
    var kind: ManagedTempKind
    var sizeBytes: Int64 = 0
    var createdAt: Date = Date()
    var referenced: Bool = false
    var removed: Bool = false
}

enum CleanupDeleteMode: String, CaseIterable, Identifiable {
    case trash
    case permanentTempOnly

    var id: String { rawValue }
    var label: String {
        switch self {
        case .trash: return "Move to Trash (recoverable)"
        case .permanentTempOnly: return "Permanently delete Jarvis temp files only"
        }
    }
}

struct CleanupReport: Identifiable {
    let id = UUID()
    var project: String
    var removedAssetTitles: [String] = []
    var removedTempCount: Int = 0
    var keptReferencedTitles: [String] = []
    var bytesFreed: Int64 = 0
    var failures: [String] = []

    var freedSummary: String {
        ByteCountFormatter.string(fromByteCount: bytesFreed, countStyle: .file)
    }

    var spokenSummary: String {
        var parts = ["Project \"\(project)\" final approve ho gaya, sir."]
        if removedAssetTitles.isEmpty && removedTempCount == 0 {
            parts.append("Saaf karne ke liye kuch unreferenced nahi mila.")
        } else {
            parts.append("\(removedAssetTitles.count) unreferenced asset\(removedAssetTitles.count == 1 ? "" : "s") aur \(removedTempCount) temp file\(removedTempCount == 1 ? "" : "s") saaf kar diye, \(freedSummary) space free hua.")
        }
        if !keptReferencedTitles.isEmpty {
            parts.append("Final render/timeline me use hue \(keptReferencedTitles.count) asset rakhe hain.")
        }
        parts.append("Ledger entries aur aapke originals bilkul safe hain.")
        if !failures.isEmpty {
            parts.append("\(failures.count) file saaf nahi ho payi, details list me hain.")
        }
        return parts.joined(separator: " ")
    }
}

/// Reference counting, temp registry, final-approval cleanup, orphan
/// sweep proposals. Persisted under Application Support/JarvisMac/.
@MainActor
final class AssetLifecycleStore: ObservableObject {
    static let shared = AssetLifecycleStore()

    private enum DefaultsKey {
        static let deleteMode = "JarvisAssets.cleanupDeleteMode"
        static let orphanAgeDays = "JarvisAssets.orphanAgeDays"
        static let sweepEnabled = "JarvisAssets.orphanSweepEnabled"
    }

    @Published var deleteMode: CleanupDeleteMode {
        didSet {
            UserDefaults.standard.set(deleteMode.rawValue, forKey: DefaultsKey.deleteMode)
            BrowserAssetAudit.log("cleanup delete mode = \(deleteMode.rawValue)")
        }
    }
    /// Orphaned downloads older than this many days are proposed for cleanup.
    @Published var orphanAgeDays: Int {
        didSet {
            UserDefaults.standard.set(orphanAgeDays, forKey: DefaultsKey.orphanAgeDays)
            BrowserAssetAudit.log("cleanup orphan age = \(orphanAgeDays) days")
        }
    }
    @Published var periodicSweepEnabled: Bool {
        didSet {
            UserDefaults.standard.set(periodicSweepEnabled, forKey: DefaultsKey.sweepEnabled)
            BrowserAssetAudit.log("cleanup periodic sweep \(periodicSweepEnabled ? "enabled (propose only)" : "disabled")")
        }
    }

    @Published private(set) var references: [AssetReference] = []
    @Published private(set) var tempFiles: [ManagedTempFile] = []
    /// Project Jay is currently working on; voice final-approval uses it.
    @Published var currentProject: String = ""
    @Published private(set) var lastReport: CleanupReport?
    /// Orphans awaiting Jay's approval. Nothing here is deleted until he says so.
    @Published private(set) var proposedOrphans: [AssetLedgerEntry] = []
    @Published var statusLine: String = "Cleanup ready, sir. Referenced assets aur aapke originals hamesha safe rahenge."

    private var sweepTask: Task<Void, Never>?

    init() {
        let defaults = UserDefaults.standard
        self.deleteMode = CleanupDeleteMode(
            rawValue: defaults.string(forKey: DefaultsKey.deleteMode) ?? "") ?? .trash
        let storedAge = defaults.integer(forKey: DefaultsKey.orphanAgeDays)
        self.orphanAgeDays = storedAge > 0 ? storedAge : 30
        if defaults.object(forKey: DefaultsKey.sweepEnabled) == nil {
            self.periodicSweepEnabled = true
        } else {
            self.periodicSweepEnabled = defaults.bool(forKey: DefaultsKey.sweepEnabled)
        }
        load()
    }

    // MARK: Persistence

    private static var referencesURL: URL {
        AssetScout.supportDirectory.appendingPathComponent("asset-references.json")
    }
    private static var tempRegistryURL: URL {
        AssetScout.supportDirectory.appendingPathComponent("managed-temp.json")
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: Self.referencesURL) {
            references = (try? decoder.decode([AssetReference].self, from: data)) ?? []
        }
        if let data = try? Data(contentsOf: Self.tempRegistryURL) {
            tempFiles = (try? decoder.decode([ManagedTempFile].self, from: data)) ?? []
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(references) {
            try? data.write(to: Self.referencesURL, options: .atomic)
        }
        if let data = try? encoder.encode(tempFiles) {
            try? data.write(to: Self.tempRegistryURL, options: .atomic)
        }
    }

    // MARK: Reference counting
    //
    // Coordinator/EditEngine integration: after a final render or an
    // FCPXML/EDL/timeline export, call registerReference for each ledger
    // asset the render/timeline uses. Referenced assets survive cleanup.

    func registerReference(entryID: UUID,
                           project: String,
                           kind: AssetReferenceKind,
                           detail: String = "") {
        // Idempotent per (entry, project, kind, detail).
        let exists = references.contains {
            $0.entryID == entryID && $0.project == project
                && $0.kind == kind && $0.detail == detail
        }
        guard !exists else { return }
        references.append(AssetReference(entryID: entryID, project: project,
                                         kind: kind, detail: detail))
        save()
        AssetScout.shared.markUsed(entryID: entryID, project: project)
        BrowserAssetAudit.log("asset reference +1 entry=\(entryID.uuidString) project=\"\(project)\" kind=\(kind.rawValue) detail=\"\(detail)\"")
    }

    func releaseReference(id: UUID) {
        guard let reference = references.first(where: { $0.id == id }) else { return }
        references.removeAll { $0.id == id }
        save()
        BrowserAssetAudit.log("asset reference released entry=\(reference.entryID.uuidString) project=\"\(reference.project)\" kind=\(reference.kind.rawValue)")
    }

    func referenceCount(entryID: UUID) -> Int {
        references.filter { $0.entryID == entryID }.count
    }

    func isReferenced(entryID: UUID) -> Bool {
        referenceCount(entryID: entryID) > 0
    }

    // MARK: Managed temp registry

    /// Locations Jarvis is allowed to clean. Anything outside these is
    /// refused at registration AND again at deletion time (defence in
    /// depth against a corrupted registry).
    static var managedRoots: [URL] {
        [
            AssetScout.assetsDirectory,
            AssetScout.supportDirectory.appendingPathComponent("renders", isDirectory: true),
            AssetScout.supportDirectory.appendingPathComponent("cache", isDirectory: true),
            FileManager.default.temporaryDirectory
        ]
    }

    static func isManagedPath(_ path: String) -> Bool {
        let standardised = (path as NSString).standardizingPath
        // Jay's own SFX folder and Downloads are never managed temp.
        let protected = [
            AssetScout.userSFXDirectory.path,
            AssetScout.downloadsDirectory.path
        ].map { ($0 as NSString).standardizingPath }
        if protected.contains(where: { standardised == $0 || standardised.hasPrefix($0 + "/") }) {
            return false
        }
        return managedRoots.contains { root in
            let rootPath = (root.path as NSString).standardizingPath
            return standardised == rootPath || standardised.hasPrefix(rootPath + "/")
        }
    }

    /// Register a Jarvis-created temp render/cache file for a project.
    /// Returns false (and logs) for paths outside managed locations —
    /// originals and final exports can never enter the registry.
    @discardableResult
    func registerTempFile(url: URL,
                          project: String,
                          kind: ManagedTempKind,
                          referenced: Bool = false) -> Bool {
        guard Self.isManagedPath(url.path) else {
            BrowserAssetAudit.log("cleanup temp registration REFUSED unmanaged path \(url.path)")
            return false
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if let index = tempFiles.firstIndex(where: { $0.path == url.path && !$0.removed }) {
            tempFiles[index].project = project
            tempFiles[index].kind = kind
            tempFiles[index].sizeBytes = Int64(size)
            tempFiles[index].referenced = referenced
        } else {
            tempFiles.append(ManagedTempFile(project: project, path: url.path,
                                             kind: kind, sizeBytes: Int64(size),
                                             referenced: referenced))
        }
        save()
        BrowserAssetAudit.log("cleanup temp registered project=\"\(project)\" kind=\(kind.rawValue) path=\(url.path) size=\(size)")
        return true
    }

    func markTempReferenced(path: String, referenced: Bool = true) {
        guard let index = tempFiles.firstIndex(where: { $0.path == path }) else { return }
        tempFiles[index].referenced = referenced
        save()
    }

    // MARK: Final-approval cleanup

    /// Jay approved the final cut: clean this project's unreferenced
    /// Jarvis-downloaded assets + temp renders/cache. Keeps referenced
    /// assets, every ledger entry, Jay's originals, user-supplied files
    /// and final exports. Returns the report (also spoken by the router).
    @discardableResult
    func approveFinalAndClean(project: String) -> CleanupReport {
        let scout = AssetScout.shared
        var report = CleanupReport(project: project)
        BrowserAssetAudit.log("cleanup FINAL APPROVAL project=\"\(project)\" deleteMode=\(deleteMode.rawValue)")

        // 1. Unreferenced Jarvis-downloaded assets tagged to this project.
        let projectAssets = scout.ledger.filter {
            $0.status == .active && $0.usedInProjects.contains(project)
        }
        for entry in projectAssets {
            if entry.source == .userSupplied {
                report.keptReferencedTitles.append(entry.title)
                BrowserAssetAudit.log("cleanup KEEP user-supplied \"\(entry.title)\" (never cleaned)")
                continue
            }
            if isReferenced(entryID: entry.id) {
                report.keptReferencedTitles.append(entry.title)
                BrowserAssetAudit.log("cleanup KEEP referenced \"\(entry.title)\" refs=\(referenceCount(entryID: entry.id))")
                continue
            }
            // Referenced by another project counts too (referenceCount
            // is global), so shared assets survive.
            switch removeDownloadedAsset(entry) {
            case .removed(let bytes):
                report.removedAssetTitles.append(entry.title)
                report.bytesFreed += bytes
            case .failed(let reason):
                report.failures.append("\(entry.title): \(reason)")
            }
        }

        // 2. Unreferenced managed temp renders/cache for this project.
        for temp in tempFiles where temp.project == project && !temp.removed {
            if temp.referenced {
                BrowserAssetAudit.log("cleanup KEEP referenced temp \(temp.path)")
                continue
            }
            switch removeTempFile(temp) {
            case .removed(let bytes):
                report.removedTempCount += 1
                report.bytesFreed += bytes
            case .failed(let reason):
                report.failures.append("\(temp.path): \(reason)")
            }
        }

        lastReport = report
        statusLine = report.spokenSummary
        BrowserAssetAudit.log("cleanup done project=\"\(project)\" removedAssets=\(report.removedAssetTitles.count) removedTemp=\(report.removedTempCount) kept=\(report.keptReferencedTitles.count) freed=\(report.bytesFreed) failures=\(report.failures.count)")
        return report
    }

    private enum RemovalOutcome {
        case removed(bytes: Int64)
        case failed(reason: String)
    }

    /// Downloaded assets always go to Trash (undo-able), whatever the
    /// delete-mode setting says — permanent is for temp files only.
    private func removeDownloadedAsset(_ entry: AssetLedgerEntry) -> RemovalOutcome {
        guard entry.source != .userSupplied else {
            BrowserAssetAudit.log("cleanup REFUSED user-supplied \"\(entry.title)\"")
            return .failed(reason: "user-supplied files are never cleaned")
        }
        guard Self.isManagedPath(entry.localPath) else {
            BrowserAssetAudit.log("cleanup REFUSED unmanaged asset path \(entry.localPath)")
            return .failed(reason: "path outside Jarvis-managed folders")
        }
        let url = URL(fileURLWithPath: entry.localPath)
        var bytes = entry.fileSizeBytes
        if FileManager.default.fileExists(atPath: entry.localPath) {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                bytes = Int64(size)
            }
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                BrowserAssetAudit.log("cleanup asset trash FAILED \"\(entry.title)\": \(error.localizedDescription)")
                return .failed(reason: error.localizedDescription)
            }
        }
        // Ledger entry is kept, marked removed — licence trail intact.
        AssetScout.shared.markLedgerRemoved(entryID: entry.id)
        BrowserAssetAudit.log("cleanup asset removed->Trash \"\(entry.title)\" path=\(entry.localPath) bytes=\(bytes) licence=\(entry.licence)")
        return .removed(bytes: bytes)
    }

    private func removeTempFile(_ temp: ManagedTempFile) -> RemovalOutcome {
        guard Self.isManagedPath(temp.path) else {
            BrowserAssetAudit.log("cleanup REFUSED unmanaged temp path \(temp.path)")
            return .failed(reason: "path outside Jarvis-managed folders")
        }
        let url = URL(fileURLWithPath: temp.path)
        var bytes = temp.sizeBytes
        if FileManager.default.fileExists(atPath: temp.path) {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                bytes = Int64(size)
            }
            do {
                if deleteMode == .permanentTempOnly {
                    try FileManager.default.removeItem(at: url)
                    BrowserAssetAudit.log("cleanup temp PERMANENTLY deleted \(temp.path) bytes=\(bytes) kind=\(temp.kind.rawValue)")
                } else {
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                    BrowserAssetAudit.log("cleanup temp removed->Trash \(temp.path) bytes=\(bytes) kind=\(temp.kind.rawValue)")
                }
            } catch {
                BrowserAssetAudit.log("cleanup temp removal FAILED \(temp.path): \(error.localizedDescription)")
                return .failed(reason: error.localizedDescription)
            }
        }
        if let index = tempFiles.firstIndex(where: { $0.id == temp.id }) {
            tempFiles[index].removed = true
            save()
        }
        return .removed(bytes: bytes)
    }

    // MARK: Orphan sweep (propose only, Jay approves)

    /// Unreferenced Jarvis-downloaded assets older than `orphanAgeDays`,
    /// plus stale unreferenced temp files. Proposing never deletes.
    @discardableResult
    func proposeOrphanSweep() -> [AssetLedgerEntry] {
        let cutoff = Date().addingTimeInterval(-Double(orphanAgeDays) * 24 * 60 * 60)
        let orphans = AssetScout.shared.ledger.filter { entry in
            entry.status == .active
                && entry.source != .userSupplied
                && entry.downloadedAt < cutoff
                && !isReferenced(entryID: entry.id)
        }
        proposedOrphans = orphans
        let totalBytes = orphans.reduce(Int64(0)) { $0 + $1.fileSizeBytes }
        let freed = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        statusLine = orphans.isEmpty
            ? "Sir, \(orphanAgeDays) din se purana koi orphaned download nahi hai. Space saaf hai."
            : "Sir, \(orphans.count) orphaned download\(orphans.count == 1 ? "" : "s") mile jo \(orphanAgeDays) din se kisi final render/timeline me use nahi hue — kul \(freed). List me dekh kar approve kijiye, tabhi saaf karunga. Referenced assets aur aapke originals isme kabhi nahi aate."
        BrowserAssetAudit.log("cleanup orphan sweep proposed count=\(orphans.count) bytes=\(totalBytes) ageDays=\(orphanAgeDays) (propose only, awaiting Jay approval)")
        return orphans
    }

    /// Clean the orphans Jay approved (all proposed, or a chosen subset).
    @discardableResult
    func cleanApprovedOrphans(ids: Set<UUID>? = nil) -> CleanupReport {
        var report = CleanupReport(project: "Orphan sweep")
        let targets = proposedOrphans.filter { ids?.contains($0.id) ?? true }
        BrowserAssetAudit.log("cleanup orphan clean approved by Jay count=\(targets.count)")
        for entry in targets {
            // Re-check reference status at deletion time.
            guard !isReferenced(entryID: entry.id) else {
                report.keptReferencedTitles.append(entry.title)
                continue
            }
            switch removeDownloadedAsset(entry) {
            case .removed(let bytes):
                report.removedAssetTitles.append(entry.title)
                report.bytesFreed += bytes
            case .failed(let reason):
                report.failures.append("\(entry.title): \(reason)")
            }
        }
        // Stale unreferenced temp files ride along with an approved sweep.
        let cutoff = Date().addingTimeInterval(-Double(orphanAgeDays) * 24 * 60 * 60)
        for temp in tempFiles where !temp.removed && !temp.referenced && temp.createdAt < cutoff {
            if case .removed(let bytes) = removeTempFile(temp) {
                report.removedTempCount += 1
                report.bytesFreed += bytes
            }
        }
        proposedOrphans.removeAll { entry in
            report.removedAssetTitles.contains(entry.title)
        }
        lastReport = report
        statusLine = "Orphan cleanup ho gaya, sir. \(report.removedAssetTitles.count) asset aur \(report.removedTempCount) temp file saaf, \(report.freedSummary) free. Ledger entries rakhi hain."
        BrowserAssetAudit.log("cleanup orphan clean done removed=\(report.removedAssetTitles.count) temp=\(report.removedTempCount) freed=\(report.bytesFreed)")
        return report
    }

    func dismissOrphanProposal() {
        BrowserAssetAudit.log("cleanup orphan proposal dismissed by Jay count=\(proposedOrphans.count)")
        proposedOrphans = []
        statusLine = "Theek hai, sir. Kuch delete nahi kiya."
    }

    /// Periodic sweep: while the app runs, propose orphans once a day.
    /// It only proposes (status line + audit log); deletion always needs
    /// Jay's approval. Coordinator calls this at launch.
    func startPeriodicSweep() {
        sweepTask?.cancel()
        guard periodicSweepEnabled else { return }
        BrowserAssetAudit.log("cleanup periodic sweep started (daily, propose only, age=\(orphanAgeDays)d)")
        sweepTask = Task { [weak self] in
            // First proposal shortly after launch, then daily.
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            while !Task.isCancelled {
                guard let self, self.periodicSweepEnabled else { return }
                let orphans = self.proposeOrphanSweep()
                if !orphans.isEmpty {
                    BrowserAssetAudit.log("cleanup periodic sweep: \(orphans.count) orphan(s) proposed, awaiting Jay approval")
                }
                try? await Task.sleep(nanoseconds: 24 * 60 * 60 * 1_000_000_000)
            }
        }
    }

    func stopPeriodicSweep() {
        sweepTask?.cancel()
        sweepTask = nil
    }

    /// Best guess at the project voice final-approval refers to: the
    /// explicitly set current project, else the most recent ledger tag.
    var inferredCurrentProject: String {
        if !currentProject.isEmpty { return currentProject }
        return AssetScout.shared.ledger.first?.usedInProjects.first ?? ""
    }
}

extension AssetScout {
    /// Mark a ledger row removed without touching the file (cleanup has
    /// already trashed it). Ledger entries are never erased.
    func markLedgerRemoved(entryID: UUID) {
        guard let index = ledger.firstIndex(where: { $0.id == entryID }) else { return }
        ledger[index].status = .removed
        saveLedger()
    }
}

// MARK: - HUD styling helpers (original palette from ThemeMode)

private struct HUDPanel<Content: View>: View {
    let theme: ThemeMode
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .tracking(2)
                .foregroundStyle(theme.primary)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(theme.primary.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(theme.primary.opacity(0.35), lineWidth: 1)
        )
    }
}

private struct PendingAccessBanner: View {
    let theme: ThemeMode
    @ObservedObject var access: AppAccessStore

    var body: some View {
        if let pending = access.pendingRequest {
            HUDPanel(theme: theme, title: "APP ACCESS REQUEST") {
                Text("Jarvis wants to use \(pending.app.displayName): \(pending.actionDescription)")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                HStack(spacing: 8) {
                    Button("Allow once") { access.approvePendingOnce() }
                    Button("Always allow") { access.approvePendingAlways() }
                    Button("Deny", role: .destructive) { access.denyPending() }
                }
                .buttonStyle(.bordered)
                .tint(theme.primary)
            }
        }
    }
}

// MARK: - AppAccessSettingsView

/// Settings section: per-app access toggles (default Ask), the standing
/// auto-download permission with pause + storage cap, cleanup options,
/// and the plain copyright boundary. Coordinator: drop into SettingsView
/// as a section, e.g. `AppAccessSettingsView(theme: state.theme)`.
struct AppAccessSettingsView: View {
    var theme: ThemeMode = .jarvis
    @ObservedObject private var access = AppAccessStore.shared
    @ObservedObject private var scout = AssetScout.shared
    @ObservedObject private var lifecycle = AssetLifecycleStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PendingAccessBanner(theme: theme, access: access)

                HUDPanel(theme: theme, title: "APP ACCESS — JARVIS MAY CONTROL") {
                    Text("Default is Ask me for every app. This is Jarvis's own gate, on top of macOS Automation permission — macOS will still ask once when Jarvis first controls an app.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                    ForEach(ManagedApp.allCases) { app in
                        HStack(spacing: 10) {
                            Image(systemName: app.iconName)
                                .foregroundStyle(theme.primary)
                                .frame(width: 20)
                            Text(app.displayName)
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(.white.opacity(0.92))
                            Spacer()
                            Picker("", selection: levelBinding(for: app)) {
                                ForEach(AppAccessLevel.allCases) { level in
                                    Text(level.label).tag(level)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 240)
                            .labelsHidden()
                        }
                    }
                    Button("Reset all apps to Ask me") { access.resetAllToAsk() }
                        .buttonStyle(.bordered)
                        .tint(theme.primary)
                }

                HUDPanel(theme: theme, title: "ASSET AUTO-DOWNLOAD — STANDING PERMISSION") {
                    Toggle("Jarvis may fetch licensed music/SFX itself", isOn: $scout.autoDownloadEnabled)
                        .foregroundStyle(.white.opacity(0.92))
                    Text(scout.autoDownloadEnabled
                         ? "On: Jarvis searches licensed sources, picks the best clearly-licensed match, downloads it, logs licence + attribution in the ledger, and notifies you after. Unclear-licence candidates are skipped automatically — never downloaded, never asked about. Every fetch has one-tap Remove/Undo."
                         : "Off (manual mode): Jarvis only builds the candidate list. Nothing downloads until you tap Download on an item.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                    Toggle("Pause auto-download", isOn: $scout.isPaused)
                        .foregroundStyle(.white.opacity(0.92))
                        .disabled(!scout.autoDownloadEnabled)
                    HStack {
                        Text("Storage cap")
                            .foregroundStyle(.white.opacity(0.92))
                        Spacer()
                        Stepper("\(scout.storageCapMB) MB",
                                value: $scout.storageCapMB,
                                in: 100...51200, step: 100)
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    Text("Library now: \(scout.usageSummary). Downloads that would cross the cap are skipped and logged.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                }

                HUDPanel(theme: theme, title: "ASSET CLEANUP") {
                    Picker("Deletion", selection: $lifecycle.deleteMode) {
                        ForEach(CleanupDeleteMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .foregroundStyle(.white.opacity(0.92))
                    Text("Downloaded assets always go to Trash so they can be recovered. Permanent deletion, if chosen, applies only to Jarvis-managed temp renders/cache — never to your originals, user-supplied files, or final exports.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                    HStack {
                        Text("Propose orphaned downloads older than")
                            .foregroundStyle(.white.opacity(0.92))
                        Spacer()
                        Stepper("\(lifecycle.orphanAgeDays) days",
                                value: $lifecycle.orphanAgeDays,
                                in: 1...365, step: 1)
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    Toggle("Periodic orphan sweep (proposes only, never deletes)",
                           isOn: $lifecycle.periodicSweepEnabled)
                        .foregroundStyle(.white.opacity(0.92))
                }

                HUDPanel(theme: theme, title: "LICENCE BOUNDARY") {
                    Text("Jarvis downloads only clearly-licensed audio (YouTube Audio Library, Pixabay, Freesound CC, Mixkit, CC via Openverse) and logs the licence for every file. It does not rip or download copyrighted or unclear-rights sounds from YouTube or anywhere else. Trending sounds can be searched and previewed in Chrome; for the reel itself, the Instagram/TikTok in-app audio library version is the one licensed for platform use — or Jarvis can fetch a licensed sound-alike. Files in your own SFX folder are yours to use; they are logged as user-supplied and rights for them are yours to check.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                    Text("Audit log: ~/Library/Application Support/JarvisMac/audit.log · Ledger: asset-ledger.json · Assets: ~/Movies/Jarvis Assets")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.primary.opacity(0.8))
                }
            }
            .padding(14)
        }
        .background(theme.background)
        .preferredColorScheme(.dark)
    }

    private func levelBinding(for app: ManagedApp) -> Binding<AppAccessLevel> {
        Binding(
            get: { access.level(for: app) },
            set: { access.setLevel($0, for: app) }
        )
    }
}

// MARK: - AssetCleanupView

/// Cleanup section: final-approval button, orphan proposal review,
/// last report. Embed in AssetScoutView or Settings.
struct AssetCleanupView: View {
    var theme: ThemeMode = .jarvis
    @ObservedObject private var lifecycle = AssetLifecycleStore.shared
    @State private var projectName: String = ""

    var body: some View {
        HUDPanel(theme: theme, title: "PROJECT CLEANUP") {
            Text("When a project is final, Jarvis removes its unreferenced downloaded SFX/music and temp renders/cache, and reports the space freed. Assets used in the final render/FCPXML/timeline, all ledger entries, your originals, user-supplied files and final exports are kept.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
            HStack(spacing: 8) {
                TextField("Project name", text: $projectName)
                    .textFieldStyle(.roundedBorder)
                Button("Final hai — approve & clean") {
                    let project = projectName.trimmingCharacters(in: .whitespaces)
                    let target = project.isEmpty ? lifecycle.inferredCurrentProject : project
                    guard !target.isEmpty else {
                        lifecycle.statusLine = "Sir, project ka naam likh dijiye, phir final cleanup kar dunga."
                        return
                    }
                    _ = lifecycle.approveFinalAndClean(project: target)
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.secondary)
            }
            HStack(spacing: 8) {
                Button("Space saaf karo — find orphans") {
                    _ = lifecycle.proposeOrphanSweep()
                }
                .buttonStyle(.bordered)
                .tint(theme.primary)
                if !lifecycle.proposedOrphans.isEmpty {
                    Button("Approve cleanup (\(lifecycle.proposedOrphans.count))") {
                        _ = lifecycle.cleanApprovedOrphans()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.secondary)
                    Button("Keep all") { lifecycle.dismissOrphanProposal() }
                        .buttonStyle(.bordered)
                }
            }
            if !lifecycle.proposedOrphans.isEmpty {
                ForEach(lifecycle.proposedOrphans) { entry in
                    HStack(spacing: 8) {
                        Image(systemName: entry.kind == .music ? "music.note" : "waveform")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title)
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(.white.opacity(0.92))
                            Text("\(entry.source.displayName) · \(entry.licence) · \(entry.displaySize) · projects: \(entry.usedInProjects.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer()
                    }
                }
            }
            Text(lifecycle.statusLine)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(theme.primary.opacity(0.9))
            if let report = lifecycle.lastReport {
                Text("Last cleanup: \(report.project) — \(report.removedAssetTitles.count) assets, \(report.removedTempCount) temp, \(report.freedSummary) freed, \(report.keptReferencedTitles.count) referenced kept.")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .onAppear {
            if projectName.isEmpty { projectName = lifecycle.inferredCurrentProject }
        }
    }
}

// MARK: - AssetScoutView

/// Review/undo list (auto mode) or approval gate (manual mode), plus the
/// ledger with one-tap remove. Coordinator: add as a HUD mode/panel,
/// e.g. `AssetScoutView(theme: state.theme)`.
struct AssetScoutView: View {
    var theme: ThemeMode = .jarvis
    @ObservedObject private var scout = AssetScout.shared
    @ObservedObject private var access = AppAccessStore.shared
    @ObservedObject private var lifecycle = AssetLifecycleStore.shared

    @State private var projectName: String = "Untitled edit"
    @State private var mood: String = "funny upbeat"
    @State private var bpm: Int = 120
    @State private var sfxText: String = "whoosh, pop"
    @State private var wantMusic: Bool = true
    @State private var trendingQuery: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PendingAccessBanner(theme: theme, access: access)

                HUDPanel(theme: theme, title: "ASSET SCOUT — LICENSED MUSIC & SFX") {
                    HStack(spacing: 8) {
                        TextField("Project", text: $projectName)
                        TextField("Mood", text: $mood)
                    }
                    .textFieldStyle(.roundedBorder)
                    HStack(spacing: 12) {
                        Stepper("BPM \(bpm)", value: $bpm, in: 60...180, step: 1)
                            .foregroundStyle(.white.opacity(0.92))
                        Toggle("Music bed", isOn: $wantMusic)
                            .foregroundStyle(.white.opacity(0.92))
                        TextField("SFX kinds (comma separated)", text: $sfxText)
                            .textFieldStyle(.roundedBorder)
                    }
                    HStack(spacing: 8) {
                        Button(scout.autoDownloadEnabled && !scout.isPaused
                               ? "Scout & fetch licensed assets"
                               : "Scout (manual approval)") {
                            runScout()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.secondary)
                        .disabled(scout.isWorking)
                        Button("YouTube Audio Library") {
                            openAudioLibrary()
                        }
                        .buttonStyle(.bordered)
                        .tint(theme.primary)
                        if scout.isWorking {
                            ProgressView().controlSize(.small)
                        }
                    }
                    Text(scout.autoDownloadEnabled
                         ? (scout.isPaused
                            ? "Auto-download is paused. Candidates will wait for your tap."
                            : "Standing permission ON: best clearly-licensed match downloads itself, licence is ledgered, you are notified after. Unclear licences are skipped.")
                         : "Manual mode: nothing downloads until you tap Download on a candidate.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                    Text(scout.statusLine)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(theme.primary.opacity(0.95))
                    if !scout.lastFetchNotice.isEmpty {
                        Text(scout.lastFetchNotice)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Text("\(scout.watcherStatus) · Library: \(scout.usageSummary)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                }

                HUDPanel(theme: theme, title: "TRENDING SOUND — PREVIEW & PLATFORM LIBRARY") {
                    Text("Search and listen in Chrome. Jarvis does not download unclear-rights sounds into an edit. For the reel, use the same sound from Instagram/TikTok's in-app audio library (licensed for platform use), or fetch a licensed sound-alike.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                    HStack(spacing: 8) {
                        TextField("Trending sound / style", text: $trendingQuery)
                            .textFieldStyle(.roundedBorder)
                        Button("Preview in Chrome") {
                            let query = trendingQuery.trimmingCharacters(in: .whitespaces)
                            guard !query.isEmpty else { return }
                            scout.statusLine = scout.previewTrendingSound(query: query)
                        }
                        .buttonStyle(.bordered)
                        .tint(theme.primary)
                        Button("Fetch licensed sound-alike") {
                            let query = trendingQuery.trimmingCharacters(in: .whitespaces)
                            guard !query.isEmpty else { return }
                            Task {
                                scout.statusLine = await scout.fetchLicensedSoundAlike(
                                    styleDescription: query, project: projectName)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.secondary)
                        .disabled(scout.isWorking)
                    }
                }

                if !scout.candidates.isEmpty {
                    HUDPanel(theme: theme, title: scout.autoDownloadEnabled
                             ? "CANDIDATES — REVIEW / UNDO"
                             : "CANDIDATES — YOUR APPROVAL NEEDED") {
                        ForEach(scout.candidates) { candidate in
                            candidateRow(candidate)
                            Divider().overlay(theme.primary.opacity(0.2))
                        }
                    }
                }

                HUDPanel(theme: theme, title: "ASSET LEDGER — LICENCE TRAIL") {
                    if scout.ledger.isEmpty {
                        Text("Nothing fetched yet. Every download lands here with its source, licence, attribution and projects.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                    } else {
                        ForEach(scout.ledger.prefix(30)) { entry in
                            ledgerRow(entry)
                            Divider().overlay(theme.primary.opacity(0.2))
                        }
                    }
                    let userFiles = scout.userSuppliedAssets()
                    if !userFiles.isEmpty {
                        Text("YOUR SFX FOLDER (user-supplied, usable in edits)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(theme.primary.opacity(0.85))
                        ForEach(userFiles.prefix(12)) { entry in
                            HStack(spacing: 8) {
                                Image(systemName: "waveform")
                                    .foregroundStyle(theme.primary)
                                Text(entry.title)
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.9))
                                Spacer()
                                Text(entry.displaySize)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        Text("Logged as user-supplied when used; rights for these files are yours to check. Cleanup never touches them.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }

                AssetCleanupView(theme: theme)
            }
            .padding(14)
        }
        .background(theme.background)
        .preferredColorScheme(.dark)
    }

    // MARK: Rows

    private func candidateRow(_ candidate: AssetCandidate) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: candidate.kind == .music ? "music.note" : "waveform")
                    .foregroundStyle(candidate.licenceClear ? theme.primary : .orange)
                Text(candidate.title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(2)
                Spacer()
                statusBadge(candidate)
            }
            Text("\(candidate.source.displayName) · \(candidate.licence)"
                 + (candidate.attributionNeeded ? " · attribution needed" : " · no attribution needed")
                 + (candidate.creator.isEmpty ? "" : " · by \(candidate.creator)"))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
            if !candidate.statusNote.isEmpty {
                Text(candidate.statusNote)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
            }
            HStack(spacing: 8) {
                Button(candidate.source == .webPreviewOnly ? "Listen in Chrome" : "Open page") {
                    scout.openCandidate(candidate)
                }
                .buttonStyle(.bordered)
                .tint(theme.primary)
                if candidate.licenceClear && candidate.directDownloadURL != nil
                    && candidate.status != .downloaded {
                    Button(scout.autoDownloadEnabled ? "Download now" : "Approve & download") {
                        Task {
                            if await scout.download(candidate: candidate, project: projectName) != nil {
                                scout.markCandidate(candidate.id, status: .downloaded,
                                                    note: "Downloaded and ledgered.")
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.secondary)
                }
                if !candidate.licenceClear {
                    Text("Not downloaded: licence not cleared for commercial use.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func statusBadge(_ candidate: AssetCandidate) -> some View {
        let text: String
        switch candidate.status {
        case .found: text = "FOUND"
        case .downloading: text = "FETCHING"
        case .downloaded: text = "FETCHED"
        case .openedInBrowser: text = "OPENED"
        case .skippedUnclearLicence: text = "SKIPPED · LICENCE"
        case .skippedOverCap: text = "SKIPPED · CAP"
        case .failed: text = "FAILED"
        case .previewOnly: text = "PREVIEW ONLY"
        }
        return Text(text)
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .foregroundStyle(theme.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(theme.primary.opacity(0.14)))
            .overlay(Capsule().stroke(theme.primary.opacity(0.5), lineWidth: 1))
    }

    private func ledgerRow(_ entry: AssetLedgerEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: entry.kind == .music ? "music.note" : "waveform")
                    .foregroundStyle(entry.status == .active ? theme.primary : .gray)
                Text(entry.title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(entry.status == .active ? 0.95 : 0.5))
                    .lineLimit(2)
                Spacer()
                if lifecycle.isReferenced(entryID: entry.id) {
                    Text("IN FINAL")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.green)
                }
                Text(entry.status == .active ? entry.displaySize : "REMOVED")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
            }
            Text("\(entry.source.displayName) · \(entry.licence) · "
                 + entry.downloadedAt.formatted(date: .abbreviated, time: .shortened)
                 + " · projects: \(entry.usedInProjects.joined(separator: ", "))")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
            if entry.attributionNeeded && !entry.creditLine.isEmpty {
                Text("Credit: \(entry.creditLine)")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                    .textSelection(.enabled)
            }
            if entry.status == .active {
                HStack(spacing: 8) {
                    Button("Remove / Undo", role: .destructive) {
                        scout.statusLine = scout.removeAsset(entryID: entry.id)
                    }
                    .buttonStyle(.bordered)
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(
                            [URL(fileURLWithPath: entry.localPath)])
                        BrowserAssetAudit.log("asset reveal in Finder \"\(entry.title)\"")
                    }
                    .buttonStyle(.bordered)
                    .tint(theme.primary)
                    Button("Pasand aaya") {
                        scout.recordAssetFeedback(entry: entry, liked: true, project: projectName)
                    }
                    .buttonStyle(.bordered)
                    Button("Pasand nahi") {
                        scout.recordAssetFeedback(entry: entry, liked: false, project: projectName)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: Actions

    private func runScout() {
        let kinds = sfxText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let brief = AssetBrief(projectName: projectName,
                               mood: mood,
                               bpm: bpm,
                               sfxKinds: kinds,
                               wantMusic: wantMusic)
        lifecycle.currentProject = projectName
        Task {
            scout.statusLine = await scout.scout(brief: brief)
        }
    }

    private func openAudioLibrary() {
        let reply = AppAccessStore.shared.gate(.chrome, action: "open YouTube Audio Library",
                                               hindi: false) {
            _ = ChromeControl.openYouTubeAudioLibrary()
            scout.armDownloadsWatcher(source: .youtubeAudioLibrary,
                                      licence: "YouTube Audio Library terms (check attribution on track page)",
                                      project: projectName)
            scout.statusLine = ChromeControl.audioLibraryGuidance
        }
        if let reply { scout.statusLine = reply }
    }
}

// MARK: - Voice intents for CommandRouter
//
// Coordinator integration (in CommandRouter.handle, BEFORE the generic
// app-open intent so "Chrome kholo" gets the access gate):
//
//     if let reply = BrowserAssetVoice.handle(transcript: original) {
//         say(reply); return
//     }
//
// or, to speak the scout's final summary when fetching finishes:
//
//     Task { if let reply = await BrowserAssetVoice.handleAsync(transcript: original) { say(reply) } }
//
// Returning nil means "not my intent" — the router continues as before.
// Async work (scouting/downloading) updates AssetScout.shared.statusLine
// and lastFetchNotice, posts a macOS notification, and audit-logs.

@MainActor
enum BrowserAssetVoice {

    /// Synchronous entry: kicks off async scouting in a Task and returns
    /// the immediate spoken reply.
    static func handle(transcript: String,
                       brief: AssetBrief? = nil) -> String? {
        // Fast-path check so non-matching commands cost nothing and the
        // router's other intents are untouched.
        guard looksLikeOurIntent(transcript.lowercased()) else { return nil }
        // Capture the immediate reply synchronously where possible by
        // running the non-async intents inline; scout intents return a
        // "dhundh raha hoon" line and finish in the background.
        return handleSync(transcript: transcript, brief: brief)
    }

    /// Async entry: awaits scouting and returns the final spoken summary.
    static func handleAsync(transcript: String,
                            brief: AssetBrief? = nil) async -> String? {
        guard looksLikeOurIntent(transcript.lowercased()) else { return nil }
        if isScoutIntent(transcript.lowercased()) {
            let hindi = isHinglish(transcript.lowercased())
            return await runScoutIntent(transcript: transcript, brief: brief, hindi: hindi)
        }
        return handleSync(transcript: transcript, brief: brief)
    }

    private static func looksLikeOurIntent(_ cmd: String) -> Bool {
        let markers = [
            "chrome", "youtube", "audio library", "music dhundho", "music dhundo",
            "sfx", "sound effect", "trending sound", "meme sound", "viral sound",
            "sound-alike", "sound alike", "jaisa sound", "usi style",
            "final hai", "final approve", "approve karta", "approve karti",
            "space saaf", "orphan", "cleanup approve", "last download hatao",
            "download undo", "auto download", "attribution", "credit batao",
            "yt-dlp", "rip karo", "youtube se download", "mp3 convert",
            "final cut kholo", "davinci kholo", "capcut kholo", "photos kholo",
            "finder kholo", "preview kholo", "open final cut", "open davinci",
            "open capcut", "open photos", "open finder", "open preview",
            "is edit ke liye", "edit ke liye music", "edit ke liye sound"
        ]
        return markers.contains { cmd.contains($0) }
    }

    private static func isScoutIntent(_ cmd: String) -> Bool {
        let assetWords: [String] = ["music", "sfx", "sound"]
        let fetchWords: [String] = ["dhundho", "dhundo", "dhundh", "fetch", "le aao", "chahiye"]
        let blockWords: [String] = ["trending", "meme", "youtube pe", "youtube par"]
        let wantsAsset: Bool = assetWords.contains(where: { cmd.contains($0) })
        let wantsFetch: Bool = fetchWords.contains(where: { cmd.contains($0) })
        let blocked: Bool = blockWords.contains(where: { cmd.contains($0) })
        return wantsAsset && wantsFetch && !blocked
    }

    private static func isHinglish(_ cmd: String) -> Bool {
        ["kholo", "dhundho", "dhundo", "karo", "batao", "hai", "ke liye",
         "chahiye", "hatao", "saaf", "pe ", "mein", "wala"].contains { cmd.contains($0) }
    }

    // MARK: Synchronous intents

    private static func handleSync(transcript: String, brief: AssetBrief?) -> String? {
        let cmd = transcript.lowercased()
            .replacingOccurrences(of: "jarvis", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?"))
        let hindi = isHinglish(cmd)
        let scout = AssetScout.shared
        let lifecycle = AssetLifecycleStore.shared
        BrowserAssetAudit.log("voice intent candidate \"\(transcript)\"")

        // 1. Copyright boundary: ripping/downloading from YouTube.
        if cmd.contains("yt-dlp") || cmd.contains("youtube se download")
            || cmd.contains("rip karo") || cmd.contains("mp3 convert")
            || (cmd.contains("download") && cmd.contains("youtube")
                && !cmd.contains("audio library")) {
            BrowserAssetAudit.log("voice REFUSED youtube rip/download request \"\(transcript)\"")
            return hindi
                ? "Sir, YouTube se gaana ya sound download/rip main nahi kar sakta — woh copyrighted hota hai aur reel par claim aa sakta hai. Teen safe raaste hain: ek, YouTube Audio Library ke licensed tracks; do, Pixabay/Mixkit/Freesound CC se main licensed music/SFX khud fetch kar deta hoon; teen, trending sound ke liye Instagram/TikTok ki in-app audio library, jahan woh platform ke liye licensed hota hai. Boliye, licensed wala fetch karun?"
                : "Sir, I cannot download or rip songs or sounds from YouTube — that material is copyrighted and could draw a claim on the reel. Three safe routes: YouTube Audio Library tracks, licensed music/SFX I fetch myself from Pixabay/Mixkit/Freesound CC, or the Instagram/TikTok in-app audio library for trending sounds, where they are licensed for platform use. Shall I fetch a licensed alternative?"
        }

        // 2. Final approval -> project cleanup.
        if cmd.contains("final hai") || cmd.contains("final approve")
            || cmd.contains("approve karta") || cmd.contains("approve karti") {
            let project = lifecycle.inferredCurrentProject
            guard !project.isEmpty else {
                return hindi
                    ? "Sir, final approve note kar liya, lekin project ka naam nahi mila. Asset Scout me project naam likh kar 'Final hai — approve & clean' daba dijiye, ya pehle project set kar dijiye."
                    : "Sir, noted as final, but I do not have the project name. Set it in Asset Scout and tap 'Final hai — approve & clean'."
            }
            let report = lifecycle.approveFinalAndClean(project: project)
            return report.spokenSummary
        }

        // 3. Orphan sweep proposal / approval.
        if cmd.contains("cleanup approve") || cmd.contains("orphan saaf") {
            if lifecycle.proposedOrphans.isEmpty {
                _ = lifecycle.proposeOrphanSweep()
                return lifecycle.statusLine
            }
            let report = lifecycle.cleanApprovedOrphans()
            return lifecycle.statusLine + " (\(report.freedSummary) free, sir.)"
        }
        if cmd.contains("space saaf") || cmd.contains("orphan") {
            _ = lifecycle.proposeOrphanSweep()
            return lifecycle.statusLine
        }

        // 4. Auto-download standing permission controls.
        if cmd.contains("auto download") {
            if cmd.contains("band") || cmd.contains("off") || cmd.contains("disable") {
                scout.autoDownloadEnabled = false
                return hindi
                    ? "Auto-download band kar diya, sir. Ab manual mode hai — candidates list me aayenge, download aapke tap par hoga."
                    : "Auto-download is off, sir. Manual mode: candidates wait for your tap."
            }
            if cmd.contains("pause") || cmd.contains("rok") {
                scout.isPaused = true
                return hindi ? "Auto-download pause kar diya, sir." : "Auto-download paused, sir."
            }
            if cmd.contains("resume") || cmd.contains("chalu") || cmd.contains("on") {
                scout.autoDownloadEnabled = true
                scout.isPaused = false
                return hindi
                    ? "Auto-download chalu hai, sir. Licensed best match khud fetch karke ledger me note kar dunga, unclear licence wala skip ho jayega."
                    : "Auto-download is on, sir. I will fetch the best clearly-licensed match and ledger it; unclear licences are skipped."
            }
        }

        // 5. Undo last fetch.
        if cmd.contains("last download hatao") || cmd.contains("download undo")
            || cmd.contains("fetch undo") {
            return scout.removeLastFetched()
        }

        // 6. Attribution sheet.
        if cmd.contains("attribution") || cmd.contains("credit batao") {
            let project = lifecycle.inferredCurrentProject
            return scout.attributionSheet(project: project.isEmpty ? "Untitled edit" : project)
        }

        // 7. Trending / meme sound: preview only + platform library.
        if cmd.contains("trending") || cmd.contains("meme sound") || cmd.contains("viral sound") {
            let query = extractQuery(from: cmd,
                                     removing: ["trending sound", "meme sound", "viral sound",
                                                "trending", "dhundho", "dhundo", "search karo",
                                                "search", "kholo", "batao", "sound"])
            return scout.previewTrendingSound(query: query.isEmpty ? "trending reel sound" : query)
        }

        // 8. Licensed sound-alike.
        if cmd.contains("sound-alike") || cmd.contains("sound alike")
            || cmd.contains("jaisa sound") || cmd.contains("usi style") {
            let style = extractQuery(from: cmd,
                                     removing: ["sound-alike", "sound alike", "jaisa sound",
                                                "usi style ka", "usi style", "fetch karo",
                                                "dhundho", "dhundo", "le aao", "sound"])
            let project = lifecycle.inferredCurrentProject.isEmpty
                ? "Untitled edit" : lifecycle.inferredCurrentProject
            Task {
                scout.statusLine = await scout.fetchLicensedSoundAlike(
                    styleDescription: style.isEmpty ? "funny upbeat" : style,
                    project: project)
            }
            return hindi
                ? "Sir, usi style ka licensed sound-alike fetch kar raha hoon. Ho jate hi bata dunga kya mila aur kahan se."
                : "Fetching a licensed sound-alike in that style, sir. I will report what arrived and from where."
        }

        // 9. YouTube Audio Library.
        if cmd.contains("audio library") {
            return gatedChrome(action: "open YouTube Audio Library", hindi: hindi) {
                _ = ChromeControl.openYouTubeAudioLibrary()
                scout.armDownloadsWatcher(
                    source: .youtubeAudioLibrary,
                    licence: "YouTube Audio Library terms (check attribution on track page)",
                    project: lifecycle.inferredCurrentProject.isEmpty
                        ? "Untitled edit" : lifecycle.inferredCurrentProject)
                return ChromeControl.audioLibraryGuidance
            }
        }

        // 10. Scout intent (async; sync path returns the holding line).
        if isScoutIntent(cmd) {
            Task {
                scout.statusLine = await runScoutIntent(
                    transcript: transcript, brief: brief, hindi: hindi)
            }
            return hindi
                ? "Sir, licensed sources me dhundh raha hoon. "
                    + (scout.autoDownloadEnabled && !scout.isPaused
                       ? "Best clearly-licensed match khud fetch karke bata dunga kya mila, kahan se mila. Unclear licence wala skip ho jayega."
                       : "Candidates list me ready kar dunga, download aapke approve par hoga.")
                : "Searching licensed sources, sir. "
                    + (scout.autoDownloadEnabled && !scout.isPaused
                       ? "I will fetch the best clearly-licensed match and report what arrived and from where."
                       : "Candidates will wait in the list for your approval.")
        }

        // 11. YouTube search (listen only).
        if cmd.contains("youtube") && (cmd.contains("dhundho") || cmd.contains("dhundo")
            || cmd.contains("search") || cmd.contains("chalao") || cmd.contains("dikhao")) {
            let query = extractQuery(from: cmd,
                                     removing: ["youtube pe", "youtube par", "youtube me",
                                                "youtube", "dhundho", "dhundo", "search karo",
                                                "search", "chalao", "dikhao"])
            guard !query.isEmpty else {
                return hindi ? "Sir, YouTube par kya dhundhun?" : "What shall I search on YouTube, sir?"
            }
            return gatedChrome(action: "YouTube search \"\(query)\"", hindi: hindi) {
                _ = ChromeControl.youtubeSearch(query)
                return hindi
                    ? "YouTube par \"\(query)\" search kar diya, sir. Sunne/dekhne ke liye hai — wahan se download main nahi karunga; licensed chahiye to boliye, fetch kar dunga."
                    : "Searched YouTube for \"\(query)\", sir. That is for listening/viewing; say the word and I will fetch a licensed version instead."
            }
        }
        if cmd.contains("youtube") && (cmd.contains("kholo") || cmd.contains("open")) {
            return gatedChrome(action: "open YouTube", hindi: hindi) {
                _ = ChromeControl.openURL(URL(string: "https://www.youtube.com")!, newTab: true)
                return hindi ? "YouTube khol diya, sir." : "YouTube is open, sir."
            }
        }

        // 12. Chrome: current tab / search / open.
        if cmd.contains("chrome") && (cmd.contains("kya khula") || cmd.contains("current tab")
            || cmd.contains("tab batao") || cmd.contains("kya chal raha")) {
            return gatedChrome(action: "read current Chrome tab", hindi: hindi) {
                if let tab = ChromeControl.currentTab() {
                    return hindi
                        ? "Sir, Chrome me \"\(tab.title)\" khula hai. \(tab.url)"
                        : "Chrome has \"\(tab.title)\" open, sir. \(tab.url)"
                }
                return hindi
                    ? "Sir, Chrome ka current tab padh nahi paya. Chrome khula hai aur Automation permission mili hai, ye check kar lijiye."
                    : "I could not read Chrome's current tab, sir. Please check Chrome is open and Automation permission is granted."
            }
        }
        if cmd.contains("chrome") && (cmd.contains("search") || cmd.contains("dhundho") || cmd.contains("dhundo")) {
            let query = extractQuery(from: cmd,
                                     removing: ["chrome pe", "chrome par", "chrome me",
                                                "chrome", "search karo", "search",
                                                "dhundho", "dhundo"])
            guard !query.isEmpty else {
                return hindi ? "Sir, Chrome par kya search karun?" : "What shall I search in Chrome, sir?"
            }
            return gatedChrome(action: "Chrome search \"\(query)\"", hindi: hindi) {
                _ = ChromeControl.search(query)
                return hindi ? "Chrome me \"\(query)\" search kar diya, sir."
                             : "Searched Chrome for \"\(query)\", sir."
            }
        }

        // 13. Managed app open (access-gated).
        if cmd.contains("kholo") || cmd.contains("open") || cmd.contains("chalu karo") {
            if let app = ManagedApp.fromSpoken(cmd) {
                var reply = ""
                let gateReply = AppAccessStore.shared.gate(
                    app, action: "open \(app.displayName)", hindi: hindi) {
                    let ok = app == .chrome
                        ? ChromeControl.openChrome()
                        : SystemControl.launchApp(named: app.systemControlName)
                    BrowserAssetAudit.log("app open \(app.displayName) -> \(ok ? "ok" : "FAILED")")
                    reply = ok
                        ? (hindi ? "\(app.displayName) khol diya, sir."
                                 : "\(app.displayName) is open, sir.")
                        : (hindi ? "Sir, \(app.displayName) nahi mila. Installed hai kya, check kar lijiye."
                                 : "I could not find \(app.displayName), sir. Please check it is installed.")
                }
                return gateReply ?? reply
            }
        }

        return nil
    }

    // MARK: Scout intent (async)

    private static func runScoutIntent(transcript: String,
                                       brief: AssetBrief?,
                                       hindi: Bool) async -> String {
        let cmd = transcript.lowercased()
        let scout = AssetScout.shared
        let lifecycle = AssetLifecycleStore.shared

        let effectiveBrief: AssetBrief
        if let brief {
            effectiveBrief = brief
        } else {
            // Derive mood/SFX kinds from the spoken words.
            var mood = "funny upbeat"
            if cmd.contains("romantic") || cmd.contains("love") { mood = "romantic soft" }
            else if cmd.contains("sad") || cmd.contains("emotional") { mood = "sad emotional piano" }
            else if cmd.contains("energetic") || cmd.contains("energy") { mood = "energetic comedy" }
            else if cmd.contains("calm") || cmd.contains("peaceful") { mood = "calm gentle" }
            else if cmd.contains("suspense") || cmd.contains("thriller") { mood = "suspense tense" }
            else if cmd.contains("funny") || cmd.contains("comedy") { mood = "funny upbeat comedy" }

            let knownSFX = ["whoosh", "pop", "ding", "hit", "riser", "swoosh",
                            "boing", "scratch", "impact", "click"]
            var kinds = knownSFX.filter { cmd.contains($0) }
            let wantsSFX = cmd.contains("sfx") || cmd.contains("sound effect") || !kinds.isEmpty
            let wantsMusic = cmd.contains("music") || cmd.contains("gaana")
                || cmd.contains("background") || !wantsSFX
            if wantsSFX && kinds.isEmpty { kinds = ["whoosh", "pop"] }

            effectiveBrief = AssetBrief(
                projectName: lifecycle.inferredCurrentProject.isEmpty
                    ? "Untitled edit" : lifecycle.inferredCurrentProject,
                mood: mood,
                bpm: wantsMusic ? 120 : nil,
                sfxKinds: wantsSFX ? kinds : [],
                wantMusic: wantsMusic)
        }
        lifecycle.currentProject = effectiveBrief.projectName
        BrowserAssetAudit.log("voice scout project=\"\(effectiveBrief.projectName)\" mood=\"\(effectiveBrief.mood)\" sfx=\(effectiveBrief.sfxKinds.joined(separator: ","))")
        return await scout.scout(brief: effectiveBrief)
    }

    // MARK: Helpers

    /// Run a Chrome action through the access gate; returns the spoken
    /// reply either way (gate prompt/refusal, or the action's reply).
    private static func gatedChrome(action: String,
                                    hindi: Bool,
                                    perform: @escaping () -> String) -> String {
        var reply = ""
        let gateReply = AppAccessStore.shared.gate(.chrome, action: action, hindi: hindi) {
            reply = perform()
        }
        return gateReply ?? reply
    }

    private static func extractQuery(from cmd: String, removing markers: [String]) -> String {
        var result = cmd
        for marker in markers.sorted(by: { $0.count > $1.count }) {
            result = result.replacingOccurrences(of: marker, with: " ")
        }
        return result
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?"))
    }
}
