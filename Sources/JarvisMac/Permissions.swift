// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import AppKit
import AVFoundation
import Speech
import ApplicationServices
import CoreGraphics

// MARK: - macOS privacy permissions
//
// Jarvis needs several macOS privacy grants to listen, dictate, and
// control the Mac. This helper reports each grant honestly:
//   true  = granted
//   false = denied / not granted
//   nil   = cannot be determined programmatically (not yet asked, or
//           macOS only decides per-app at first use) — the UI should
//           say "not set yet" rather than guessing.
// Each row carries the System Settings deep link for that pane so Jay
// can fix a missing grant in one click. Jarvis never grants itself
// anything; only Jay can flip these switches.

enum PermissionsHelper {

    // System Settings → Privacy & Security deep links (modern anchors).
    static let microphoneSettingsURL =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
    static let speechRecognitionSettingsURL =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
    static let accessibilitySettingsURL =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    static let fullDiskAccessSettingsURL =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    static let screenRecordingSettingsURL =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    static let automationSettingsURL =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"

    /// Current status of every permission Jarvis cares about, in the
    /// order the settings UI should show them.
    static func statuses() -> [(name: String, granted: Bool?, settingsURL: String)] {
        [
            (name: "Microphone",
             granted: microphoneStatus(),
             settingsURL: microphoneSettingsURL),
            (name: "Speech Recognition",
             granted: speechRecognitionStatus(),
             settingsURL: speechRecognitionSettingsURL),
            (name: "Accessibility",
             granted: AXIsProcessTrusted(),
             settingsURL: accessibilitySettingsURL),
            (name: "Full Disk Access",
             granted: fullDiskAccessStatus(),
             settingsURL: fullDiskAccessSettingsURL),
            (name: "Screen Recording",
             granted: CGPreflightScreenCaptureAccess(),
             settingsURL: screenRecordingSettingsURL),
            (name: "Automation",
             granted: nil,   // per-app; see note below
             settingsURL: automationSettingsURL)
        ]
    }

    /// One-line summary for AppState.permissionsSummary, e.g.
    /// "Microphone ✓ · Speech Recognition ✓ · Accessibility ✗ · …".
    static func summary() -> String {
        statuses().map { row in
            let mark: String
            switch row.granted {
            case .some(true): mark = "✓"
            case .some(false): mark = "✗"
            case .none: mark = "?"
            }
            return "\(row.name) \(mark)"
        }.joined(separator: " · ")
    }

    /// v0.9.9 fresh re-read every call — never cached. macOS may
    /// need an app relaunch after granting; UI says so honestly.
    static func screenRecordingGranted() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Opens the System Settings pane for a settings URL from
    /// `statuses()`. No-op if the URL is malformed.
    static func openSettings(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Individual checks

    private static func microphoneStatus() -> Bool? {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .denied, .restricted: return false
        case .notDetermined: return nil   // macOS will prompt on first use
        @unknown default: return nil
        }
    }

    private static func speechRecognitionStatus() -> Bool? {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .denied, .restricted: return false
        case .notDetermined: return nil   // macOS will prompt on first use
        @unknown default: return nil
        }
    }

    /// Full Disk Access has no public API. Best-effort probe: try to
    /// read a TCC-protected file that exists on most Macs
    /// (~/Library/Safari/Bookmarks.plist, falling back to listing
    /// ~/Library/Mail). Reading succeeds only with Full Disk Access.
    /// Returns nil when neither probe target exists, so the UI can say
    /// "unknown" instead of guessing.
    private static func fullDiskAccessStatus() -> Bool? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let bookmarks = home.appendingPathComponent("Library/Safari/Bookmarks.plist")
        if FileManager.default.fileExists(atPath: bookmarks.path) {
            return (try? Data(contentsOf: bookmarks)) != nil
        }
        let mail = home.appendingPathComponent("Library/Mail", isDirectory: true)
        if FileManager.default.fileExists(atPath: mail.path) {
            return (try? FileManager.default.contentsOfDirectory(atPath: mail.path)) != nil
        }
        return nil
    }

    // Automation note: macOS grants Automation per target app (Jarvis →
    // Finder, Jarvis → Music, …) the first time Jarvis sends that app
    // an Apple Event, and there is no API to enumerate those grants.
    // statuses() therefore reports nil for Automation; the settings
    // link shows Jay the per-app list. A denied Automation grant
    // surfaces as that one app refusing a command, not a global block.
}
