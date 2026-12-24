// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import AppKit
import ServiceManagement
import SwiftUI

private let hudWindowID = "hud"
/// Setup / Downloads gets its OWN normal window (not a sheet inside the
/// HUD): a sheet on the old floating, all-Spaces HUD window sat above
/// every other app, so other apps looked like they would not open
/// until Setup was closed. Internal (not private) so HUDView can open
/// it via @Environment(\.openWindow).
let setupWindowID = "setup-centre"

// MARK: - Login item

/// Applies the "start at login" setting through SMAppService.
/// Errors are swallowed (and audited) because registration legitimately
/// fails when running as a bare SwiftPM executable outside an .app bundle.
enum LoginItemHelper {
    static func apply(enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                switch service.status {
                case .enabled, .requiresApproval:
                    break // already registered, or waiting on Jay in System Settings
                default:
                    try service.register()
                }
            } else if service.status == .enabled {
                try service.unregister()
            }
        } catch {
            AuditLog.append(
                "SYSTEM: start-at-login \(enabled ? "register" : "unregister") failed: \(error.localizedDescription)"
            )
        }
    }
}

// MARK: - App

@main
@MainActor
struct JarvisApp: App {
    @StateObject private var state: AppState
    @StateObject private var voice: VoiceEngine
    @StateObject private var voiceprint: VoiceprintManager
    // CommandRouter is not an ObservableObject. A plain `let` is correct:
    // the @main App instance (and this stored property) lives for the whole
    // process, so the single router instance is preserved. This also avoids
    // depending on the @State macro for a non-view value.
    private let router: CommandRouter

    init() {
        let state = AppState()
        let router = CommandRouter(state: state)
        let voice = VoiceEngine(state: state, router: router)
        router.voice = voice
        let voiceprint = VoiceprintManager(state: state)

        _state = StateObject(wrappedValue: state)
        _voice = StateObject(wrappedValue: voice)
        _voiceprint = StateObject(wrappedValue: voiceprint)
        self.router = router

        LoginItemHelper.apply(enabled: state.settings.startAtLogin)
        state.addLog(speaker: "SYSTEM", text: "Jarvis online. HUD ready, sir.")
        // v0.8.0: NO health scan on launch, no battery/storage
        // report unless Jay explicitly asks (smooth + quiet).
        // Phase 3: periodic orphan-download sweep proposals (propose-only)
        // and autonomous Setup Centre module downloads in the background
        // (standing permission, checksum-verified; pause in Settings).
        AssetLifecycleStore.shared.startPeriodicSweep()
        DownloadManager.shared.autoStartDownloads()
        // Phase 4: morning briefing schedule survives relaunch.
        WorkflowEngine.shared.restoreMorningBriefingSchedule()
        // Phase 5: defaults seeded (merge-only, never overwrites Jay's),
        // live state engine, front-app context tracking. All user data
        // stays in Application Support — upgrade preserves downloads.
        _ = JarvisDefaults.seedIfNeeded()
        LiveState.shared.onSpokenAlert = { [weak voice] alert in voice?.speak(alert.spokenText) }
        // Every typed reply is also spoken unless Jay muted (v0.6.0).
        state.onSpokenReply = { [weak voice] text in voice?.speakLoggedReply(text) }
        LiveState.shared.start()
        ContextEngine.shared.startObservingFrontApp()
    }

    private var menuBarIcon: String {
        switch state.assistantState {
        case .idle: return "circle.dotted"
        case .listening: return "mic.circle.fill"
        case .thinking: return "ellipsis.circle"
        case .speaking: return "speaker.wave.2.circle.fill"
        case .confirming: return "exclamationmark.circle.fill"
        }
    }

    var body: some Scene {
        Window("Jarvis HUD", id: hudWindowID) {
            HUDView(state: state, voice: voice, router: router)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1060, height: 690)

        // Setup / Downloads: a plain, non-modal window at the normal
        // window level with a standard title bar. It can sit behind
        // other apps, be minimised, and never blocks them from opening.
        // No .floating level, no all-Spaces behaviour, no sheet.
        Window("Setup / Downloads", id: setupWindowID) {
            SetupCentreView(manager: DownloadManager.shared)
                .frame(minWidth: 760, minHeight: 560)
                .preferredColorScheme(.dark)
                .environment(\.jarvisFontScale, state.settings.fontSize.scale)
                .environment(\.dynamicTypeSize, state.settings.fontSize.dynamicTypeSize)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 980, height: 680)

        MenuBarExtra("Jarvis", systemImage: menuBarIcon) {
            MenuBarContentView(state: state, voice: voice, router: router)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(state: state, voiceprint: voiceprint, voice: voice)
        }
        .windowResizability(.contentMinSize)
    }
}

// MARK: - Menu bar menu

private struct MenuBarContentView: View {
    @ObservedObject var state: AppState
    @ObservedObject var voice: VoiceEngine
    let router: CommandRouter

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Text("\(state.theme.displayName) — \(state.assistantState.label)")
            .font(.caption)

        Divider()

        Button("Open HUD") {
            openWindow(id: hudWindowID)
            NSApp.activate()
        }
        .keyboardShortcut("h", modifiers: [.command, .shift])

        Button(voice.isListening ? "Stop Listening" : "Start Listening") {
            voice.toggleListening()
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])

        Button(voice.isMuted ? "Unmute Jarvis (Cmd+Option+M)" : "Mute Jarvis (Cmd+Option+M)") {
            voice.toggleMute()
        }
        .keyboardShortcut("m", modifiers: [.command, .option])

        Button("Refresh Health Scan") {
            HealthModule.refresh(state: state)
        }

        Divider()

        Button("Learning") { state.hudMode = .learning; openWindow(id: hudWindowID) }
        Button("Edit Studio") { state.hudMode = .editStudio; openWindow(id: hudWindowID) }
        Button("Photo Studio") { state.hudMode = .photoStudio; openWindow(id: hudWindowID) }
        Button("Asset Scout") { state.hudMode = .assetScout; openWindow(id: hudWindowID) }
        Button("Brain — All-Rounder") { state.hudMode = .brain; openWindow(id: hudWindowID) }
        Button("Creative Studio") { state.hudMode = .creativeStudio; openWindow(id: hudWindowID) }
        Button("Workflow") { state.hudMode = .workflow; openWindow(id: hudWindowID) }
        Button("YouTube Learning") { state.hudMode = .youtubeLearning; openWindow(id: hudWindowID) }
        // Setup opens its own normal window directly — it does not go
        // through the HUD or the Studios sheet anymore.
        Button("Setup Centre — Downloads") { openWindow(id: setupWindowID) }

        Divider()

        Button {
            setTheme(.jarvis)
        } label: {
            if state.theme == .jarvis {
                Label("Jarvis Theme", systemImage: "checkmark")
            } else {
                Text("Jarvis Theme")
            }
        }

        Button {
            setTheme(.ultron)
        } label: {
            if state.theme == .ultron {
                Label("Ultron Theme", systemImage: "checkmark")
            } else {
                Text("Ultron Theme")
            }
        }

        Divider()

        Button("Settings…") {
            openSettings()
            NSApp.activate()
        }
        .keyboardShortcut(",", modifiers: .command)

        Button("Quit Jarvis") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: .command)
    }

    private func setTheme(_ theme: ThemeMode) {
        state.settings.theme = theme
        state.saveSettings()
    }
}
