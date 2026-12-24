// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import SwiftUI

// MARK: - VoiceDiagnosticsView (v0.5.0)
//
// Drop-in diagnostics panel for Settings or HUD. Integrator: pass the same
// VoiceEngine instance the app uses, e.g. in SettingsView:
//   VoiceDiagnosticsView(state: state, voice: voice)
// (SettingsView currently receives only state + voiceprint, so JarvisApp
// needs to pass voice into SettingsView first.)
//
// Shows: live status + plain-language explanation, mic/speech permission
// with one-tap fix, input level meter, live partial + last heard
// transcript, recogniser state (locale / on-device / sessions / last
// restart), selected TTS voice, last speak attempt (engine + result,
// including /usr/bin/say fallback and muted/deduped explanations),
// continuous-listening + voice-mute toggles, and Test Mic / Test
// Speaker / Simulate Wake / Restart actions. Test Speaker uses the
// exact same speak path as replies (watchdog + say fallback).

struct VoiceDiagnosticsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var voice: VoiceEngine

    init(state: AppState, voice: VoiceEngine) {
        self.state = state
        self.voice = voice
    }

    var body: some View {
        Form {
            statusSection
            permissionsSection
            liveInputSection
            recognizerSection
            speakDiagnosticsSection
            controlsSection
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, idealWidth: 600)
        .onAppear { voice.refreshPermissions() }
    }

    // MARK: Sections

    private var statusSection: some View {
        Section("Voice status") {
            HStack(spacing: 10) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 12, height: 12)
                VStack(alignment: .leading, spacing: 2) {
                    Text(voice.status.label)
                        .font(.headline)
                    Text(voice.status.plainText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if voice.isMuted {
                    // Mute = text-only replies; the mic stays ON.
                    Label("Voice muted (text-only)", systemImage: "speaker.slash.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if voice.isListening {
                    Label("Mic open", systemImage: "mic.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
            if voice.status.isError {
                if !voice.recoveryHint.isEmpty {
                    Text(voice.recoveryHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Fix it") { voice.performRecoveryAction() }
            }
            if let lastWake = voice.lastWakeAt {
                LabeledContent("Last wake heard",
                               value: lastWake.formatted(date: .omitted, time: .standard))
            }
            if let lastCommand = voice.lastCommandAt {
                LabeledContent("Last command routed",
                               value: lastCommand.formatted(date: .omitted, time: .standard))
            }
        }
    }

    private var permissionsSection: some View {
        Section("Permissions") {
            permissionRow(name: "Microphone",
                          permission: voice.micPermission,
                          openSettings: { voice.openMicrophoneSettings() })
            permissionRow(name: "Speech Recognition",
                          permission: voice.speechPermission,
                          openSettings: { voice.openSpeechSettings() })
            if voice.micPermission == .notDetermined
                || voice.speechPermission == .notDetermined {
                Button("Request permission & start listening") {
                    voice.startListening()
                }
            }
            Text("After the first grant, continuous listening turns ON and Jarvis starts listening automatically at launch. If you grant permission in System Settings while Jarvis is open, listening starts by itself.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func permissionRow(name: String,
                               permission: VoicePermissionState,
                               openSettings: @escaping () -> Void) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(permission.displayName)
                .foregroundStyle(permission == .granted ? .green : .secondary)
            if permission == .denied || permission == .restricted {
                Button("Open Settings") { openSettings() }
            }
        }
    }

    private var liveInputSection: some View {
        Section("Live input") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Mic level")
                    Spacer()
                    Text("Peak \(Int(voice.peakInputLevel * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.secondary.opacity(0.2))
                        RoundedRectangle(cornerRadius: 4)
                            .fill(voice.inputLevel > 0.75 ? Color.orange : Color.green)
                            .frame(width: geometry.size.width * CGFloat(voice.inputLevel))
                    }
                }
                .frame(height: 10)
                Text(voice.isListening
                     ? "Bolo kuch, sir — bar hilna chahiye. Bar flat hai to mic/input device check karo."
                     : "Mic band hai. Test Mic dabao ya “hello Jarvis” ke liye listening start karo.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Hearing now",
                           value: voice.partialTranscript.isEmpty ? "—" : voice.partialTranscript)
            LabeledContent("Last heard",
                           value: voice.lastHeardTranscript.isEmpty ? "—" : voice.lastHeardTranscript)
            if voice.isSpeaking {
                LabeledContent("Speaking",
                               value: voice.speakingText.isEmpty ? "—" : voice.speakingText)
            }
        }
    }

    private var recognizerSection: some View {
        Section("Recogniser & voice") {
            LabeledContent("Recogniser",
                           value: voice.recognizerAvailable ? "Available" : "Unavailable / not started")
            LabeledContent("Language",
                           value: voice.recognizerLocale.isEmpty
                               ? state.settings.localeID : voice.recognizerLocale)
            LabeledContent("On-device recognition",
                           value: voice.onDeviceRecognition
                               ? "Yes — audio stays on this Mac"
                               : "No — Apple speech service may be used for this locale")
            LabeledContent("Speaking voice",
                           value: voice.selectedVoiceName.isEmpty
                               ? "Auto (Daniel en-GB preferred)" : voice.selectedVoiceName)
            LabeledContent("Recognition sessions",
                           value: "\(voice.sessionRestartCount)")
            if !voice.lastRestartReason.isEmpty {
                LabeledContent("Last session restart", value: voice.lastRestartReason)
            }
            if !voice.lastError.isEmpty, !voice.status.isError {
                LabeledContent("Last error", value: voice.lastError)
            }
        }
    }

    /// Last speak attempt end-to-end: which engine spoke (or why
    /// nothing spoke — muted/deduped), didStart/finish/fallback
    /// result, system volume at last check, fallback count.
    private var speakDiagnosticsSection: some View {
        Section("Speech output (TTS)") {
            LabeledContent("Voice mute (text-only)",
                           value: voice.isMuted
                               ? "ON — replies typed only this session"
                               : "OFF — typed + spoken (default)")
            if let attempt = voice.lastSpeakAttemptAt {
                LabeledContent("Last speak attempt",
                               value: attempt.formatted(date: .omitted,
                                                        time: .standard))
            } else {
                LabeledContent("Last speak attempt", value: "None yet")
            }
            LabeledContent("Last spoken text",
                           value: voice.lastSpeakText.isEmpty
                               ? "—" : voice.lastSpeakText)
            LabeledContent("Engine used", value: voice.lastSpeakEngine)
            LabeledContent("Result", value: voice.lastSpeakResult)
            LabeledContent("System volume at last check",
                           value: voice.systemVolumeAtLastSpeak
                               .map { "\($0)%" } ?? "unknown")
            LabeledContent("say fallbacks this launch",
                           value: "\(voice.sayFallbackCount)")
            Text("If AVSpeechSynthesizer gives no didStart within 1 second, Jarvis automatically re-speaks via /usr/bin/say in the SAME locked voice as the reply (never the default voice). Test Speaker below uses this same path — watch Engine/Result change here.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var controlsSection: some View {
        Section("Controls & tests") {
            Toggle("Continuous listening (wake word always on)",
                   isOn: Binding(
                       get: { voice.continuousEnabled },
                       set: { voice.setContinuousListening($0) }
                   ))
            Text("ON by default after first permission grant. Mic indicator above shows whenever the mic is open. Turn OFF for push-to-talk only (Listen button / Cmd+Option+J).")
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle("Mute voice — text-only replies (Cmd+Option+M)",
                   isOn: Binding(
                       get: { voice.isMuted },
                       set: { voice.setMuted($0, announce: true) }
                   ))
            Text("Mute only silences spoken replies; listening stays ON so \"unmute\" is heard. Session-only: every launch starts unmuted (typed + spoken).")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button(voice.isListening ? "Stop Listening" : "Start Listening") {
                    voice.toggleListening()
                }
                Button("Restart Listening") { voice.restartListening() }
            }
            HStack {
                Button("Test Mic") { voice.testMicrophone() }
                Button("Test Speaker") { voice.testSpeaker() }
                Button("Simulate “Hello Jarvis”") { voice.simulateWake() }
            }
            Text("Test script: 1) Test Speaker — awaaz sunai deni chahiye; upar Speech output section me Engine/Result dekho (synthesizer ya say fallback). 2) Test Mic, bolo “hello Jarvis” — level bar + “Hearing now” turant update, phir “Yes, sir?” 3) Bina button dabaye bolo “hello Jarvis, Chrome kholo” — ek hi saans mein command chalni chahiye. 4) Lamba reply chalte hue bolo “Jarvis, stop” — turant rukna chahiye.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var statusColor: Color {
        switch voice.status {
        case .listening: return .green
        case .hearing: return .cyan
        case .thinking: return .yellow
        case .speaking: return .blue
        case .confirming: return .orange
        case .muted: return .orange
        case .requestingPermission: return .yellow
        case .error: return .red
        case .idle: return .gray
        }
    }
}
