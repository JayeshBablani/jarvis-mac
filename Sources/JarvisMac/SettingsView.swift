// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import AppKit
import AVFoundation
import SwiftUI

struct SettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var voiceprint: VoiceprintManager
    @ObservedObject var voice: VoiceEngine

    @State private var newTrustedName: String = ""
    @State private var enrolName: String = ""
    @State private var permissionRows: [PermissionRow] = []

    private struct PermissionRow: Identifiable {
        let id = UUID()
        let name: String
        let granted: Bool?
        let settingsURL: String
    }

    var body: some View {
        Form {
            assistantSection
            behaviourSection
            integrationsSection
            trustedVoicesSection
            voiceprintSection
            permissionsSection
            appAccessSection
            AppDelegationSettingsView(state: state)
            aboutSection

            Section {
                Text("Settings save automatically as you change them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 600, idealWidth: 640, minHeight: 640)
        .onAppear(perform: refreshPermissions)
    }

    // MARK: Binding helper — every change persists immediately

    private func binding<T>(_ keyPath: WritableKeyPath<JarvisSettings, T>) -> Binding<T> {
        Binding(
            get: { state.settings[keyPath: keyPath] },
            set: { newValue in
                state.settings[keyPath: keyPath] = newValue
                state.saveSettings()
            }
        )
    }

    // MARK: Assistant

    private var assistantSection: some View {
        Section("Assistant") {
            TextField("Wake phrase", text: binding(\.wakePhrase))
                .help("Say this, then your command. Hinglish commands work too.")

            Picker("Recognition language", selection: binding(\.localeID)) {
                Text("English (India) — en-IN").tag("en-IN")
                Text("English (UK) — en-GB").tag("en-GB")
                Text("Hindi (India) — hi-IN").tag("hi-IN")
            }

            Picker("Theme", selection: binding(\.theme)) {
                ForEach(ThemeMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 4) {
                Picker("Font size", selection: binding(\.fontSize)) {
                    ForEach(HUDFontSize.allCases, id: \.self) { size in
                        Text(size.displayName).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                // Live preview at the conversation size for the choice.
                Text("Conversation preview — bolo “Jarvis”, sir.")
                    .font(.system(size: 14 * state.settings.fontSize.scale,
                                  design: .rounded))
                Text("Applies to the HUD and Setup window. Medium is the balanced default (body ~13pt, conversation 14pt).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Picker("Voice profile", selection: binding(\.voiceProfile)) {
                ForEach(VoiceProfile.allCases, id: \.self) { profile in
                    Text(profile.displayName).tag(profile)
                }
            }

            // v0.9.2: ONE locked voice per reply, chosen from the
            // reply's dominant language — Hindi-dominant uses the
            // Hindi voice below, English-dominant uses Daniel.
            // Never switches male/female mid-reply.
            Picker("Hindi / Hinglish voice",
                   selection: binding(\.hindiVoiceIdentifier)) {
                Text("Auto — best Hindi voice").tag("")
                ForEach(Self.voices(languagePrefix: "hi"), id: \.identifier) { v in
                    Text("\(v.name) (\(v.language))").tag(v.identifier)
                }
            }
            Picker("English voice", selection: binding(\.voiceIdentifier)) {
                Text("Auto — Daniel (en-GB)").tag("")
                ForEach(Self.voices(languagePrefix: "en"), id: \.identifier) { v in
                    Text("\(v.name) (\(v.language))").tag(v.identifier)
                }
            }
            HStack(spacing: 10) {
                Button("Test Hindi voice") { voice.testVoice(hindi: true) }
                Button("Test English voice") { voice.testVoice(hindi: false) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Better voice chahiye? System Settings → Accessibility → Spoken Content → System Voice → Manage Voices → Hindi me Lekha (Enhanced) aur English (UK) me Daniel (Enhanced) download karo. Download ke baad yahan picker me dikhegi, Jarvis khud best wali chunege. Normal speed, saaf punctuation pauses ke saath bolega.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Spoken Content settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    private static func voices(languagePrefix: String)
        -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix(languagePrefix) }
            .sorted { $0.name < $1.name }
    }

    // MARK: Behaviour

    private var behaviourSection: some View {
        Section("Behaviour") {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Continuous listening", isOn: Binding(
                    get: { state.settings.continuousListening },
                    set: { on in
                        state.settings.continuousListening = on
                        state.saveSettings()
                        voice.setContinuousListening(on)
                    }))
                VoiceDiagnosticsView(state: state, voice: voice)
                Text("Keeps the microphone open so the wake phrase works hands-free. "
                     + "Turn off to listen only when you press Listen or the hotkey.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle("Start at login", isOn: startAtLoginBinding)

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Confirm dangerous commands", isOn: binding(\.confirmDangerous))
                Text("Deleting files, emptying Trash, quitting apps and similar actions "
                     + "ask for confirmation first. Strongly recommended.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var startAtLoginBinding: Binding<Bool> {
        Binding(
            get: { state.settings.startAtLogin },
            set: { newValue in
                state.settings.startAtLogin = newValue
                state.saveSettings()
                LoginItemHelper.apply(enabled: newValue)
            }
        )
    }

    // MARK: Integrations

    private var integrationsSection: some View {
        Section("Integrations") {
            VStack(alignment: .leading, spacing: 4) {
                TextField("Simulator URL", text: binding(\.simulatorURL))
                Text("Your Reel + Shorts Performance Simulator address, opened by voice command.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            TextField("Muse URL", text: binding(\.claudeURL))

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Auto-send prompts to Muse", isOn: binding(\.autoSendToClaude))
                if state.settings.autoSendToClaude {
                    Label(
                        "Warning: Jarvis will press Enter for you, submitting dictated prompts "
                        + "to Muse without you reviewing them first.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                } else {
                    Text("Off: Jarvis types the prompt and you press Enter yourself. Safer.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                TextField("Screenshot folder", text: binding(\.screenshotFolder))
                Button("Choose…", action: chooseScreenshotFolder)
            }
        }
    }

    private func chooseScreenshotFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Where should Jarvis save screenshots?"
        if panel.runModal() == .OK, let url = panel.url {
            state.settings.screenshotFolder = (url.path as NSString).abbreviatingWithTildeInPath
            state.saveSettings()
        }
    }

    // MARK: Trusted voices (names)

    private var trustedVoicesSection: some View {
        Section("Trusted voices") {
            Text("People whose commands Jarvis should obey. A name here is only trusted "
                 + "once that person has also enrolled a voiceprint below.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if state.settings.trustedVoiceNames.isEmpty {
                Text("No trusted voices yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.settings.trustedVoiceNames, id: \.self) { name in
                    HStack {
                        Image(systemName: voiceprint.enrolledNames.contains(name)
                              ? "person.wave.2.fill" : "person")
                            .foregroundStyle(voiceprint.enrolledNames.contains(name)
                                             ? Color.green : Color.secondary)
                        Text(name)
                        if !voiceprint.enrolledNames.contains(name) {
                            Text("not enrolled")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            removeTrusted(name)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove \(name) from trusted voices")
                    }
                }
            }

            HStack {
                TextField("Add a name (e.g. Ankit, Sia)", text: $newTrustedName)
                    .onSubmit(addTrusted)
                Button("Add", action: addTrusted)
                    .disabled(trimmed(newTrustedName).isEmpty)
            }
        }
    }

    private func addTrusted() {
        let name = trimmed(newTrustedName)
        guard !name.isEmpty else { return }
        addTrustedName(name)
        newTrustedName = ""
    }

    private func addTrustedName(_ name: String) {
        guard !state.settings.trustedVoiceNames.contains(
            where: { $0.caseInsensitiveCompare(name) == .orderedSame }
        ) else { return }
        state.settings.trustedVoiceNames.append(name)
        state.saveSettings()
    }

    private func removeTrusted(_ name: String) {
        state.settings.trustedVoiceNames.removeAll {
            $0.caseInsensitiveCompare(name) == .orderedSame
        }
        state.saveSettings()
    }

    // MARK: Voiceprint enrolment

    private var voiceprintSection: some View {
        Section("Voiceprint enrolment") {
            Text("Enrol a voice so Jarvis recognises who is speaking and only obeys "
                 + "trusted people. Enrolling also adds the person to trusted voices.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                TextField("Name to enrol (e.g. Jay)", text: $enrolName)
                    .onSubmit(enrol)
                Button("Enrol voice", action: enrol)
                    .disabled(trimmed(enrolName).isEmpty)
            }

            Label(voiceprint.statusText, systemImage: "waveform")
                .font(.callout)
                .foregroundStyle(.secondary)

            if voiceprint.enrolledNames.isEmpty {
                Text("No voiceprints enrolled yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(voiceprint.enrolledNames, id: \.self) { name in
                    HStack {
                        Image(systemName: "person.wave.2.fill")
                            .foregroundStyle(.green)
                        Text(name)
                        Spacer()
                        Button(role: .destructive) {
                            voiceprint.remove(name: name)
                            removeTrusted(name)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Delete \(name)'s voiceprint and untrust them")
                    }
                }
            }
        }
    }

    private func enrol() {
        let name = trimmed(enrolName)
        guard !name.isEmpty else { return }
        voiceprint.enrol(name: name)
        addTrustedName(name)
        enrolName = ""
    }

    // MARK: Permissions

    private var permissionsSection: some View {
        Section("Permissions") {
            if permissionRows.isEmpty {
                Text("Checking permissions…")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(permissionRows) { row in
                    HStack(spacing: 10) {
                        Image(systemName: permissionIcon(row.granted))
                            .foregroundStyle(permissionColor(row.granted))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.name)
                            Text(permissionLabel(row.granted))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !row.settingsURL.isEmpty {
                            Button("Open Settings") {
                                PermissionsHelper.openSettings(row.settingsURL)
                            }
                        }
                    }
                }
            }

            if !state.permissionsSummary.isEmpty {
                Text(state.permissionsSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button("Refresh permission status", action: refreshPermissions)
        }
    }

    private func refreshPermissions() {
        permissionRows = PermissionsHelper.statuses().map {
            PermissionRow(name: $0.name, granted: $0.granted, settingsURL: $0.settingsURL)
        }
    }

    private func permissionIcon(_ granted: Bool?) -> String {
        switch granted {
        case .some(true): return "checkmark.circle.fill"
        case .some(false): return "xmark.circle.fill"
        case .none: return "questionmark.circle.fill"
        }
    }

    private func permissionColor(_ granted: Bool?) -> Color {
        switch granted {
        case .some(true): return .green
        case .some(false): return .red
        case .none: return .gray
        }
    }

    private func permissionLabel(_ granted: Bool?) -> String {
        switch granted {
        case .some(true): return "Granted"
        case .some(false): return "Denied — Jarvis needs this to work"
        case .none: return "Not determined yet"
        }
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Phase 3 — app access, auto-download, about/signature

    private var appAccessSection: some View {
        Section("App access & autonomous downloads") {
            AppAccessSettingsView(theme: state.theme)
            Toggle("Auto-download Setup modules (standing permission)",
                   isOn: Binding(
                    get: { DownloadManager.shared.autoDownloadEnabled },
                    set: { DownloadManager.shared.autoDownloadEnabled = $0 }))
            Text("ON by default per your instruction: licensed SFX/music and Setup Centre modules download by themselves, checksum/license logged, with after-notification and undo. Pause or disable anytime here or by voice. Copyrighted/unclear-rights sounds are never downloaded.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var aboutSection: some View {
        Section("About & signature") {
            Text("Jarvis for Mac — Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.8.0")")
            Text("Bundle ID: \(Bundle.main.bundleIdentifier ?? "com.jayeshbablani.jarvis")")
                .font(.caption).foregroundStyle(.secondary)
            Text("Created by Jayesh Bablani. © 2026 Jayesh Bablani. All rights reserved.")
            Text("Signed with Jayesh Bablani's own code-signing certificate (self-signed, free). Verify in Terminal: codesign -dvv /Applications/Jarvis.app — expect Authority=Jayesh Bablani. Self-signed is not Apple notarisation; Gatekeeper may warn on other Macs. See docs/SIGNING.md.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
