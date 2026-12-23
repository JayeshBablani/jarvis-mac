// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import AppKit
import Foundation
import SwiftUI

// MARK: - App Delegation (Phase 5.1)
//
// Jay's rule: "all the features that can be done via macbook apps should
// be done here only not on the jarvis like editing, exporting videos and
// all etc."
//
// Jarvis is the brain: it listens, learns, analyses, plans and prepares.
// Jay's Mac apps are the hands: editing, exporting, browsing, writing,
// calendar, music and files happen IN those apps. This router maps a
// task category to Jay's preferred installed app, opens it at the right
// place with the prepared files, and watches for the finished export.
// In-Jarvis rendering/exporting exists only as an explicit opt-in
// fallback (Settings, default OFF) for when no suitable app is present.

enum DelegationCategory: String, CaseIterable, Identifiable {
    case videoEdit
    case photoEdit
    case browsing
    case documents
    case calendar
    case reminders
    case music
    case files
    case messages
    case mail

    var id: String { rawValue }

    var label: String {
        switch self {
        case .videoEdit: return "Video editing & export"
        case .photoEdit: return "Photo editing & export"
        case .browsing: return "Browsing & search"
        case .documents: return "Documents & scripts"
        case .calendar: return "Calendar"
        case .reminders: return "Reminders"
        case .music: return "Music"
        case .files: return "Files"
        case .messages: return "Messages (draft only)"
        case .mail: return "Mail (draft only)"
        }
    }

    var hindiLabel: String {
        switch self {
        case .videoEdit: return "video edit/export"
        case .photoEdit: return "photo edit/export"
        case .browsing: return "browsing"
        case .documents: return "document/script"
        case .calendar: return "calendar"
        case .reminders: return "reminders"
        case .music: return "music"
        case .files: return "files"
        case .messages: return "message draft"
        case .mail: return "mail draft"
        }
    }
}

struct DelegatedApp: Identifiable, Equatable {
    let id: String            // stable preference key
    let name: String
    let bundleID: String?     // nil when it varies (CapCut); name lookup
    let appNames: [String]    // .app bundle names to probe in /Applications

    init(id: String, name: String, bundleID: String?, appNames: [String]? = nil) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.appNames = appNames ?? [name]
    }
}

@MainActor
final class AppDelegationRouter: ObservableObject {
    static let shared = AppDelegationRouter()

    @Published var statusLine: String =
        "Jarvis plan karega, kaam aapke Mac apps me hoga, sir."
    @Published var lastHandoff: String = ""
    @Published var lastExportDetected: String = ""
    @Published var isWatchingExports: Bool = false

    private var exportTimer: Timer?
    private var exportSnapshot: [String: Date] = [:]
    private var exportFolder: URL?

    // MARK: Catalog (ordered = default preference)

    static func catalog(for category: DelegationCategory) -> [DelegatedApp] {
        switch category {
        case .videoEdit:
            return [
                DelegatedApp(id: "finalcut", name: "Final Cut Pro",
                             bundleID: "com.apple.FinalCut"),
                DelegatedApp(id: "davinci", name: "DaVinci Resolve",
                             bundleID: "com.blackmagic-design.DaVinciResolve"),
                DelegatedApp(id: "capcut", name: "CapCut", bundleID: nil),
                DelegatedApp(id: "imovie", name: "iMovie",
                             bundleID: "com.apple.iMovieApp"),
            ]
        case .photoEdit:
            return [
                DelegatedApp(id: "photos", name: "Photos",
                             bundleID: "com.apple.Photos"),
                DelegatedApp(id: "preview", name: "Preview",
                             bundleID: "com.apple.Preview"),
                DelegatedApp(id: "pixelmator", name: "Pixelmator Pro",
                             bundleID: "com.pixelmatorteam.pixelmator.x"),
                DelegatedApp(id: "affinity", name: "Affinity Photo 2",
                             bundleID: "com.seriflabs.affinityphoto2",
                             appNames: ["Affinity Photo 2", "Affinity Photo"]),
                DelegatedApp(id: "photoshop", name: "Adobe Photoshop",
                             bundleID: "com.adobe.Photoshop",
                             appNames: ["Adobe Photoshop 2026",
                                        "Adobe Photoshop 2025",
                                        "Adobe Photoshop"]),
                DelegatedApp(id: "lightroom", name: "Lightroom",
                             bundleID: "com.adobe.lightroomCC",
                             appNames: ["Adobe Lightroom", "Lightroom"]),
            ]
        case .browsing:
            return [
                DelegatedApp(id: "chrome", name: "Google Chrome",
                             bundleID: "com.google.Chrome",
                             appNames: ["Google Chrome", "Chrome"]),
                DelegatedApp(id: "safari", name: "Safari",
                             bundleID: "com.apple.Safari"),
                DelegatedApp(id: "arc", name: "Arc",
                             bundleID: "company.thebrowser.Browser"),
            ]
        case .documents:
            return [
                DelegatedApp(id: "pages", name: "Pages",
                             bundleID: "com.apple.iWork.Pages"),
                DelegatedApp(id: "word", name: "Microsoft Word",
                             bundleID: "com.microsoft.Word",
                             appNames: ["Microsoft Word", "Word"]),
                DelegatedApp(id: "textedit", name: "TextEdit",
                             bundleID: "com.apple.TextEdit"),
                DelegatedApp(id: "notes", name: "Notes",
                             bundleID: "com.apple.Notes"),
            ]
        case .calendar:
            return [
                DelegatedApp(id: "calendar", name: "Calendar",
                             bundleID: "com.apple.iCal"),
                DelegatedApp(id: "fantastical", name: "Fantastical",
                             bundleID: "com.flexibits.fantastical2.mac"),
            ]
        case .reminders:
            return [
                DelegatedApp(id: "reminders", name: "Reminders",
                             bundleID: "com.apple.reminders"),
            ]
        case .music:
            return [
                DelegatedApp(id: "spotify", name: "Spotify",
                             bundleID: "com.spotify.client"),
                DelegatedApp(id: "music", name: "Music",
                             bundleID: "com.apple.Music"),
            ]
        case .files:
            return [
                DelegatedApp(id: "finder", name: "Finder",
                             bundleID: "com.apple.finder"),
            ]
        case .messages:
            return [
                DelegatedApp(id: "messages", name: "Messages",
                             bundleID: "com.apple.MobileSMS"),
            ]
        case .mail:
            return [
                DelegatedApp(id: "mail", name: "Mail",
                             bundleID: "com.apple.mail"),
            ]
        }
    }

    // MARK: Detection

    func appURL(for app: DelegatedApp) -> URL? {
        if let bundleID = app.bundleID,
           let url = NSWorkspace.shared.urlForApplication(
               withBundleIdentifier: bundleID) {
            return url
        }
        let roots = ["/Applications",
                     NSHomeDirectory() + "/Applications",
                     "/System/Applications"]
        for root in roots {
            for name in app.appNames {
                let path = "\(root)/\(name).app"
                if FileManager.default.fileExists(atPath: path) {
                    return URL(fileURLWithPath: path)
                }
            }
        }
        return nil
    }

    func isInstalled(_ app: DelegatedApp) -> Bool { appURL(for: app) != nil }

    func installedApps(for category: DelegationCategory) -> [DelegatedApp] {
        Self.catalog(for: category).filter { isInstalled($0) }
    }

    /// Jay's preferred app if installed, else the first installed app in
    /// catalog order, else nil. An explicit spoken app wins when present.
    func resolve(category: DelegationCategory,
                 explicitAppID: String? = nil,
                 settings: JarvisSettings) -> DelegatedApp? {
        let catalog = Self.catalog(for: category)
        if let explicitAppID,
           let explicit = catalog.first(where: { $0.id == explicitAppID }),
           isInstalled(explicit) {
            return explicit
        }
        if let preferredID = settings.preferredApps[category.rawValue],
           let preferred = catalog.first(where: { $0.id == preferredID }),
           isInstalled(preferred) {
            return preferred
        }
        return catalog.first(where: { isInstalled($0) })
    }

    func preferredLabel(category: DelegationCategory,
                        settings: JarvisSettings) -> String {
        resolve(category: category, settings: settings)?.name
            ?? "koi app installed nahi"
    }

    // MARK: Opening / handoff

    @discardableResult
    func open(app: DelegatedApp, files: [URL] = []) -> Bool {
        // Respect Jay's per-app access gate for managed apps.
        if let managed = Self.managedApp(for: app) {
            var opened = false
            let refusal = AppAccessStore.shared.gate(
                managed, action: "delegate work to \(app.name)", hindi: true) {
                opened = self.performOpen(app: app, files: files)
            }
            if let refusal {
                statusLine = refusal
                return false
            }
            return opened
        }
        return performOpen(app: app, files: files)
    }

    private static func managedApp(for app: DelegatedApp) -> ManagedApp? {
        switch app.id {
        case "chrome": return .chrome
        case "finalcut": return .finalCut
        case "davinci": return .davinciResolve
        case "capcut": return .capCut
        case "photos": return .photos
        case "finder": return .finder
        case "preview": return .preview
        default: return nil
        }
    }

    @discardableResult
    private func performOpen(app: DelegatedApp, files: [URL] = []) -> Bool {
        guard let appURL = appURL(for: app) else {
            statusLine = "\(app.name) installed nahi mila, sir."
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        if files.isEmpty {
            NSWorkspace.shared.openApplication(
                at: appURL, configuration: configuration) { [weak self] _, error in
                Task { @MainActor in
                    if let error {
                        self?.statusLine =
                            "\(app.name) khul nahi paya, sir: \(error.localizedDescription)"
                    }
                }
            }
        } else {
            NSWorkspace.shared.open(files, withApplicationAt: appURL,
                                    configuration: configuration) { [weak self] _, error in
                Task { @MainActor in
                    if let error {
                        self?.statusLine =
                            "\(app.name) me file khul nahi payi, sir: \(error.localizedDescription)"
                    }
                }
            }
        }
        lastHandoff = "\(app.name) — \(Date().formatted(date: .omitted, time: .shortened))"
        statusLine = "\(app.name) me khol diya, sir. Kaam wahi hoga, main yahan se guide karunga."
        AuditLog.append("DELEGATION: opened \(app.name) files=\(files.map(\.lastPathComponent).joined(separator: ","))")
        return true
    }

    /// Open the preferred app for a category, optionally with prepared
    /// files. Returns a spoken reply.
    func open(category: DelegationCategory, files: [URL] = [],
              explicitAppID: String? = nil,
              settings: JarvisSettings) -> String {
        guard let app = resolve(category: category,
                                explicitAppID: explicitAppID,
                                settings: settings) else {
            let names = Self.catalog(for: category).map(\.name)
                .joined(separator: " / ")
            statusLine = "\(category.label) ke liye koi app installed nahi (\(names))."
            return "Sir, \(category.hindiLabel) ke liye \(names) me se koi app installed nahi mila. Settings me fallback on kar sakte hain, ya app install karke boliye."
        }
        _ = open(app: app, files: files)
        return "\(app.name) me khol diya, sir — \(category.hindiLabel) wahi hoga."
    }

    /// Browsing always delegates to the browser app.
    func openURL(_ url: URL, settings: JarvisSettings) -> String {
        guard let app = resolve(category: .browsing, settings: settings),
              let appURL = appURL(for: app) else {
            NSWorkspace.shared.open(url)
            return "Browser me khol diya, sir."
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: appURL,
                                configuration: configuration) { _, _ in }
        statusLine = "\(app.name) me khola, sir: \(url.host ?? url.absoluteString)"
        AuditLog.append("DELEGATION: browsing -> \(app.name) \(url.absoluteString)")
        return "\(app.name) me khol diya, sir."
    }

    /// Mail/Messages: draft only. The text goes to the clipboard and the
    /// app opens; Jay pastes, reviews and sends himself. Never auto-send.
    func prepareDraft(category: DelegationCategory, text: String,
                      settings: JarvisSettings) -> String {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let reply = open(category: category, settings: settings)
        return reply + " Draft clipboard me hai — paste karke, check karke, aap hi send kijiye. Main khud send nahi karta."
    }

    // MARK: Export watcher

    /// Watches Jay's export folder while the editor app works; when a new
    /// video/photo file lands and stops growing, Jarvis reports it live.
    func startExportWatch(settings: JarvisSettings) {
        stopExportWatch()
        let expanded = (settings.exportWatchFolder as NSString)
            .expandingTildeInPath
        let folder = URL(fileURLWithPath: expanded, isDirectory: true)
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        exportFolder = folder
        exportSnapshot = Self.snapshot(folder: folder)
        isWatchingExports = true
        statusLine = "Export watch chalu, sir: \(folder.path). Editor app me export kijiye, file aate hi bataunga."
        AuditLog.append("DELEGATION: export watch started \(folder.path)")
        exportTimer = Timer.scheduledTimer(withTimeInterval: 3.0,
                                           repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollExports() }
        }
    }

    func stopExportWatch() {
        exportTimer?.invalidate()
        exportTimer = nil
        isWatchingExports = false
    }

    private static func snapshot(folder: URL) -> [String: Date] {
        let extensions: Set<String> = ["mp4", "mov", "m4v", "jpg", "jpeg",
                                       "png", "heic"]
        var result: [String: Date] = [:]
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles])) ?? []
        for item in items where extensions.contains(item.pathExtension.lowercased()) {
            let date = (try? item.resourceValues(
                forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            result[item.path] = date
        }
        return result
    }

    private func pollExports() {
        guard let folder = exportFolder else { return }
        let current = Self.snapshot(folder: folder)
        for (path, date) in current {
            if let known = exportSnapshot[path] {
                if date > known {
                    // Still being written; wait for it to settle.
                    exportSnapshot[path] = date
                }
            } else {
                exportSnapshot[path] = date
                let name = URL(fileURLWithPath: path).lastPathComponent
                lastExportDetected = name
                statusLine = "Export mil gaya, sir: \(name). Final hai to boliye “final hai, approve karta hu”, faltu downloads saaf kar dunga."
                AuditLog.append("DELEGATION: export detected \(path)")
            }
        }
    }

    // MARK: Voice

    /// Explicit delegation phrases. Returns nil for non-matching commands
    /// so the rest of routing still applies.
    func handleVoiceCommand(_ transcript: String,
                            settings: JarvisSettings) -> String? {
        let cmd = transcript.lowercased()

        func explicitVideoApp() -> String? {
            if cmd.contains("final cut") || cmd.contains("fcp") { return "finalcut" }
            if cmd.contains("davinci") || cmd.contains("resolve") { return "davinci" }
            if cmd.contains("capcut") || cmd.contains("cap cut") { return "capcut" }
            return nil
        }

        let editorWords: [String] = ["final cut", "davinci", "capcut", "cap cut"]
        let actionWords: [String] = ["edit", "export", "kholo", "me kholo", "mein kholo"]
        let namesEditor: Bool = editorWords.contains(where: { cmd.contains($0) })
        let namesAction: Bool = actionWords.contains(where: { cmd.contains($0) })
        if namesEditor && namesAction {
            startExportWatch(settings: settings)
            if EditEngine.shared.lastPlan != nil {
                return "Plan ready hai, sir. Edit Studio se “Prepare & open” dabaiye — timeline seedha editor app me khulegi, export bhi wahi hoga. Main export folder watch kar raha hoon."
            }
            let reply = open(category: .videoEdit,
                             explicitAppID: explicitVideoApp(),
                             settings: settings)
            return reply + " Edit aur export wahi hoga; main plan, style aur SFX taiyaar karke dunga."
        }
        if cmd.contains("photos me kholo") || cmd.contains("photos mein kholo")
            || cmd.contains("photos me edit") || cmd.contains("photo app kholo") {
            return open(category: .photoEdit, explicitAppID: "photos",
                        settings: settings)
                + " Photo ka final edit/export Photos me hoga; style/preset main taiyaar kar dunga."
        }
        if cmd.contains("export watch") || cmd.contains("export dekhte raho") {
            startExportWatch(settings: settings)
            return statusLine
        }
        if cmd.contains("calendar kholo") || cmd.contains("calendar app") {
            return open(category: .calendar, settings: settings)
        }
        if cmd.contains("reminders kholo") || cmd.contains("reminder app") {
            return open(category: .reminders, settings: settings)
        }
        if cmd.contains("spotify kholo") || cmd.contains("music app kholo")
            || cmd.contains("gaana chalao") || cmd.contains("music chalao") {
            return open(category: .music, settings: settings)
        }
        if cmd.contains("finder kholo") || cmd.contains("files kholo") {
            return open(category: .files, settings: settings)
        }
        if cmd.contains("mail kholo") {
            return open(category: .mail, settings: settings)
                + " Draft main bana dunga, send aap karenge."
        }
        if cmd.contains("messages kholo") || cmd.contains("imessage kholo") {
            return open(category: .messages, settings: settings)
                + " Draft main bana dunga, send aap karenge."
        }
        return nil
    }
}

// MARK: - Settings UI

struct AppDelegationSettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var router = AppDelegationRouter.shared

    var body: some View {
        Section("App delegation — kaam Mac apps me, brain Jarvis") {
            Text("Editing, exporting, browsing, documents, calendar, music aur files Jay ke Mac apps me honge. Jarvis seekhega, plan karega, taiyaar karke sahi app me kholega aur export watch karega.")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(DelegationCategory.allCases) { category in
                Picker(category.label, selection: preferenceBinding(category)) {
                    Text("Auto (\(router.preferredLabel(category: category, settings: state.settings)))")
                        .tag("")
                    ForEach(AppDelegationRouter.catalog(for: category)) { app in
                        Text(router.isInstalled(app)
                             ? app.name
                             : "\(app.name) (not installed)")
                            .tag(app.id)
                    }
                }
            }

            Toggle("Fallback: render video inside Jarvis (ffmpeg)",
                   isOn: fallbackBinding(\.allowInJarvisVideoRender))
            Toggle("Fallback: export photos inside Jarvis",
                   isOn: fallbackBinding(\.allowInJarvisPhotoExport))
            Text("Dono fallback default OFF hain. Sirf tab on kijiye jab editor app available na ho — warna edit/export hamesha Final Cut/DaVinci/CapCut/Photos me hoga.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                TextField("Export watch folder",
                          text: Binding(
                            get: { state.settings.exportWatchFolder },
                            set: { state.settings.exportWatchFolder = $0
                                   state.saveSettings() }))
                Button(router.isWatchingExports ? "Watching…" : "Watch exports") {
                    router.startExportWatch(settings: state.settings)
                }
            }
            if !router.lastExportDetected.isEmpty {
                Text("Last export detected: \(router.lastExportDetected)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(router.statusLine)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func preferenceBinding(_ category: DelegationCategory) -> Binding<String> {
        Binding(
            get: { state.settings.preferredApps[category.rawValue] ?? "" },
            set: { newValue in
                if newValue.isEmpty {
                    state.settings.preferredApps.removeValue(forKey: category.rawValue)
                } else {
                    state.settings.preferredApps[category.rawValue] = newValue
                }
                state.saveSettings()
            })
    }

    private func fallbackBinding(
        _ keyPath: WritableKeyPath<JarvisSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { state.settings[keyPath: keyPath] },
            set: { state.settings[keyPath: keyPath] = $0
                   state.saveSettings() })
    }
}
