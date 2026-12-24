// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import SwiftUI

// MARK: - Shared contract for all Jarvis modules.
// Every module (HUD, voice, commands, health, voiceprint) builds against
// the types in this file. Keep names stable.

enum AssistantState: String {
    case idle
    case listening
    case thinking
    case speaking
    case confirming

    var label: String {
        switch self {
        case .idle: return "STANDBY"
        case .listening: return "LISTENING"
        case .thinking: return "PROCESSING"
        case .speaking: return "SPEAKING"
        case .confirming: return "CONFIRMATION REQUIRED"
        }
    }
}

enum ThemeMode: String, Codable, CaseIterable {
    case jarvis
    case ultron

    var displayName: String {
        switch self {
        case .jarvis: return "Jarvis"
        case .ultron: return "Ultron"
        }
    }

    /// Primary holographic colour. Original palette inspired by
    /// sci-fi HUD aesthetics; no Marvel assets are used anywhere.
    var primary: Color {
        switch self {
        case .jarvis: return Color(red: 0.20, green: 0.85, blue: 1.00)
        case .ultron: return Color(red: 1.00, green: 0.22, blue: 0.18)
        }
    }

    var secondary: Color {
        switch self {
        case .jarvis: return Color(red: 0.05, green: 0.45, blue: 0.85)
        case .ultron: return Color(red: 0.85, green: 0.35, blue: 0.05)
        }
    }

    var background: Color {
        switch self {
        case .jarvis: return Color(red: 0.01, green: 0.05, blue: 0.10)
        case .ultron: return Color(red: 0.08, green: 0.01, blue: 0.01)
        }
    }
}

enum VoiceProfile: String, Codable, CaseIterable {
    case jarvis
    case ultron

    var displayName: String {
        switch self {
        case .jarvis: return "Jarvis (calm British butler)"
        case .ultron: return "Ultron (deep, slow)"
        }
    }
}

/// HUD text size (Jay, v0.6.3: fonts were too big). Medium is the
/// balanced default — body ~13pt, conversation 14pt, modest headings.
/// Small/Large scale every HUD font by `scale` (see HUDView.hudFont)
/// and set Dynamic Type for semantic fonts in embedded studio views.
enum HUDFontSize: String, Codable, CaseIterable {
    case small
    case medium
    case large

    var displayName: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    var scale: CGFloat {
        switch self {
        case .small: return 0.92
        case .medium: return 1.0
        case .large: return 1.12
        }
    }

    /// For semantic fonts (.caption, .body, …) in views that don't use
    /// the HUD's explicit sizes. Medium maps to the macOS default.
    var dynamicTypeSize: DynamicTypeSize {
        switch self {
        case .small: return .medium
        case .medium: return .large
        case .large: return .xLarge
        }
    }
}

/// Environment carrier for HUDFontSize.scale, so subviews that don't
/// observe AppState (e.g. HUDPanel) can size their fonts the same way.
private struct JarvisFontScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1.0
}

extension EnvironmentValues {
    var jarvisFontScale: CGFloat {
        get { self[JarvisFontScaleKey.self] }
        set { self[JarvisFontScaleKey.self] = newValue }
    }
}

enum CommandRisk {
    case safe
    case moderate
    case dangerous
}

struct LogEntry: Identifiable {
    let id = UUID()
    let date = Date()
    let speaker: String   // "JAY", "JARVIS", "SYSTEM"
    let text: String
}

struct PendingConfirmation: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let risk: CommandRisk
    let action: () -> Void
}

// MARK: - Settings

struct JarvisSettings: Codable {
    var wakePhrase: String = "Jarvis"
    var localeID: String = "en-IN"          // en-IN, en-GB, hi-IN
    var theme: ThemeMode = .jarvis
    var voiceProfile: VoiceProfile = .jarvis
    var voiceIdentifier: String = ""        // empty = auto-pick best English voice
    var hindiVoiceIdentifier: String = ""   // legacy, unused v0.9.3 (one constant voice)
    var speechRateMultiplier: Double = 1.0  // v0.9.3 tez/slow bolo, persisted
    var continuousListening: Bool = true
    var startAtLogin: Bool = true
    var confirmDangerous: Bool = true
    var simulatorURL: String = ""
    var claudeURL: String = "https://muse.ai"
    var autoSendToClaude: Bool = false      // default: type only, Jay presses Enter
    var screenshotFolder: String = "~/Desktop"
    var trustedVoiceNames: [String] = []
    // Phase 2
    var setupCompleted: Bool = false
    var sfxFolder: String = ""
    var lastEditProfileName: String = ""
    // Phase 5.1 app delegation. Jarvis plans/learns; Jay's Mac apps
    // execute/export. Fallbacks are explicit opt-ins, default OFF.
    var preferredApps: [String: String] = [:] // DelegationCategory -> app id
    var allowInJarvisVideoRender: Bool = false
    var allowInJarvisPhotoExport: Bool = false
    var exportWatchFolder: String = "~/Movies"
    // HUD text size. Additive: settings saved before this key existed
    // decode as .medium (decodeIfPresent below), nothing else resets.
    var fontSize: HUDFontSize = .medium

    enum CodingKeys: String, CodingKey {
        case wakePhrase, localeID, theme, voiceProfile, voiceIdentifier
        case hindiVoiceIdentifier, speechRateMultiplier
        case continuousListening, startAtLogin, confirmDangerous
        case simulatorURL, claudeURL, autoSendToClaude
        case screenshotFolder, trustedVoiceNames
        case setupCompleted, sfxFolder, lastEditProfileName
        case preferredApps, allowInJarvisVideoRender
        case allowInJarvisPhotoExport, exportWatchFolder
        case fontSize
    }

    init() {}

    // decodeIfPresent everywhere so settings saved by older versions
    // (missing newer keys) still load instead of resetting.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wakePhrase = try c.decodeIfPresent(String.self, forKey: .wakePhrase) ?? "Jarvis"
        localeID = try c.decodeIfPresent(String.self, forKey: .localeID) ?? "en-IN"
        theme = try c.decodeIfPresent(ThemeMode.self, forKey: .theme) ?? .jarvis
        voiceProfile = try c.decodeIfPresent(VoiceProfile.self, forKey: .voiceProfile) ?? .jarvis
        voiceIdentifier = try c.decodeIfPresent(String.self, forKey: .voiceIdentifier) ?? ""
        hindiVoiceIdentifier = try c.decodeIfPresent(String.self, forKey: .hindiVoiceIdentifier) ?? ""
        speechRateMultiplier = min(1.6, max(0.6, try c.decodeIfPresent(Double.self, forKey: .speechRateMultiplier) ?? 1.0))
        continuousListening = try c.decodeIfPresent(Bool.self, forKey: .continuousListening) ?? true
        startAtLogin = try c.decodeIfPresent(Bool.self, forKey: .startAtLogin) ?? true
        confirmDangerous = try c.decodeIfPresent(Bool.self, forKey: .confirmDangerous) ?? true
        simulatorURL = try c.decodeIfPresent(String.self, forKey: .simulatorURL) ?? ""
        claudeURL = try c.decodeIfPresent(String.self, forKey: .claudeURL) ?? "https://muse.ai"
        autoSendToClaude = try c.decodeIfPresent(Bool.self, forKey: .autoSendToClaude) ?? false
        screenshotFolder = try c.decodeIfPresent(String.self, forKey: .screenshotFolder) ?? "~/Desktop"
        trustedVoiceNames = try c.decodeIfPresent([String].self, forKey: .trustedVoiceNames) ?? []
        setupCompleted = try c.decodeIfPresent(Bool.self, forKey: .setupCompleted) ?? false
        sfxFolder = try c.decodeIfPresent(String.self, forKey: .sfxFolder) ?? ""
        lastEditProfileName = try c.decodeIfPresent(String.self, forKey: .lastEditProfileName) ?? ""
        preferredApps = try c.decodeIfPresent([String: String].self, forKey: .preferredApps) ?? [:]
        allowInJarvisVideoRender = try c.decodeIfPresent(Bool.self, forKey: .allowInJarvisVideoRender) ?? false
        allowInJarvisPhotoExport = try c.decodeIfPresent(Bool.self, forKey: .allowInJarvisPhotoExport) ?? false
        exportWatchFolder = try c.decodeIfPresent(String.self, forKey: .exportWatchFolder) ?? "~/Movies"
        fontSize = try c.decodeIfPresent(HUDFontSize.self, forKey: .fontSize) ?? .medium
    }
}

// MARK: - HUD modes (Phase 2)

enum HUDMode: String, CaseIterable {
    case command
    case learning
    case editStudio
    case photoStudio
    case assetScout
    case brain
    case creativeStudio
    case workflow
    case youtubeLearning
    case setup

    var label: String {
        switch self {
        case .command: return "Command"
        case .learning: return "Learning"
        case .editStudio: return "Edit Studio"
        case .photoStudio: return "Photo Studio"
        case .assetScout: return "Asset Scout"
        case .brain: return "Brain"
        case .creativeStudio: return "Creative"
        case .workflow: return "Workflow"
        case .youtubeLearning: return "YT Learn"
        case .setup: return "Setup"
        }
    }

    var icon: String {
        switch self {
        case .command: return "waveform.circle"
        case .learning: return "brain.head.profile"
        case .editStudio: return "film.stack"
        case .photoStudio: return "photo.stack"
        case .assetScout: return "music.note.list"
        case .brain: return "brain"
        case .creativeStudio: return "lightbulb"
        case .workflow: return "checklist"
        case .youtubeLearning: return "play.rectangle.on.rectangle"
        case .setup: return "arrow.down.circle"
        }
    }
}

enum SettingsStore {
    private static let key = "JarvisSettings.v1"

    static func load() -> JarvisSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(JarvisSettings.self, from: data)
        else { return JarvisSettings() }
        return decoded
    }

    static func save(_ settings: JarvisSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// MARK: - Health data types

struct BatteryInfo {
    var percent: Int?
    var isCharging: Bool = false
    var cycleCount: Int?
    var maxCapacityPercent: Int?
    var condition: String = "Unknown"
    var summary: String {
        var parts: [String] = []
        if let p = percent { parts.append("\(p)%\(isCharging ? " (charging)" : "")") }
        if let c = cycleCount { parts.append("\(c) cycles") }
        if let m = maxCapacityPercent { parts.append("max capacity \(m)%") }
        parts.append("condition: \(condition)")
        return parts.joined(separator: ", ")
    }
}

struct StorageInfo {
    var totalGB: Double = 0
    var freeGB: Double = 0
    var usedGB: Double { max(0, totalGB - freeGB) }
    var usedPercent: Double { totalGB > 0 ? usedGB / totalGB * 100 : 0 }
}

struct FileItem: Identifiable {
    let id = UUID()
    let path: String
    let sizeBytes: Int64
    let modified: Date?
    let lastUsed: Date?      // Spotlight last-used metadata when available
    var displaySize: String { ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) }
    var name: String { (path as NSString).lastPathComponent }
}

struct ProcessItem: Identifiable {
    let id = UUID()
    let pid: Int
    let name: String
    let cpuPercent: Double
    let memoryMB: Double
}

struct HealthSnapshot {
    var battery = BatteryInfo()
    var storage = StorageInfo()
    var topProcesses: [ProcessItem] = []
    var suggestions: [String] = []
    var generatedAt = Date()
}

// MARK: - Audit log

enum AuditLog {
    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let dir = base.appendingPathComponent("JarvisMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("audit.log")
    }

    static func append(_ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(stamp)] \(message)\n"
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: fileURL, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - App state (single source of truth for UI)

@MainActor
final class AppState: ObservableObject {
    @Published var assistantState: AssistantState = .idle
    @Published var transcript: String = ""
    @Published var lastReply: String = "At your service, sir."
    @Published var log: [LogEntry] = []
    @Published var settings: JarvisSettings = SettingsStore.load()
    @Published var pendingConfirmation: PendingConfirmation?
    @Published var health = HealthSnapshot()
    @Published var healthLoading: Bool = false
    @Published var largestFiles: [FileItem] = []
    @Published var staleFiles: [FileItem] = []
    @Published var cacheItems: [FileItem] = []
    @Published var voiceprintStatus: String = "Not enrolled"
    @Published var permissionsSummary: String = ""
    @Published var hudMode: HUDMode = .command

    var theme: ThemeMode { settings.theme }

    func saveSettings() { SettingsStore.save(settings) }

    func addLog(speaker: String, text: String) {
        // v0.9.1: SYSTEM diagnostics go to the audit log ONLY,
        // never the conversation UI (fragment/echo/fuzzy spam).
        if speaker != "SYSTEM" {
            log.append(LogEntry(speaker: speaker, text: text))
            if log.count > 200 { log.removeFirst(log.count - 200) }
        }
        AuditLog.append("\(speaker): \(text)")
    }

    /// Jay's rule: every reply is typed AND spoken by default; only
    /// explicit mute makes replies text-only. VoiceEngine wires this
    /// hook at launch; speak() passes announce:false because it is
    /// already speaking the same text (no double voice).
    var onSpokenReply: ((String) -> Void)?

    func reply(_ text: String, announce: Bool = true) {
        lastReply = text
        addLog(speaker: theme == .ultron ? "ULTRON" : "JARVIS", text: text)
        if announce { onSpokenReply?(text) }
    }
}
