// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import AppKit
import CoreGraphics

// MARK: - SystemControl
//
// Allowlist-only system actions. There is deliberately NO generic shell
// entry point here: voice input can only reach the fixed operations below,
// and `runProcess` refuses any executable that is not on the allowlist.
// Typing / synthetic keys need macOS Accessibility permission for this app
// (System Settings > Privacy & Security > Accessibility); without it macOS
// silently drops the events, which callers should mention if nothing happens.

enum SystemControl {

    // MARK: Allowlisted process runner

    /// The only executables this module will ever launch (blueutil is
    /// checked against `blueutilCandidatePaths` instead, because its
    /// primary home is inside Application Support).
    private static let allowedExecutables: Set<String> = [
        "/usr/sbin/networksetup",
        "/usr/sbin/screencapture",
        "/usr/bin/osascript",
        "/usr/bin/pmset",
        "/System/Library/CoreServices/Menu Extras/User.menu/Contents/Resources/CGSession"
    ]

    /// blueutil locations, in order: the copy the Setup Centre
    /// auto-installs (required module), then Homebrew, then PATH.
    static var blueutilCandidatePaths: [String] {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        var paths = [
            base.appendingPathComponent(
                "JarvisMac/tools/blueutil/blueutil").path,
            "/opt/homebrew/bin/blueutil",
            "/usr/local/bin/blueutil"
        ]
        let pathEnv = ProcessInfo.processInfo.environment["PATH"]
            ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        for dir in pathEnv.split(separator: ":") {
            let candidate = "\(dir)/blueutil"
            if !paths.contains(candidate) { paths.append(candidate) }
        }
        return paths
    }

    private static func isAllowedExecutable(_ executable: String) -> Bool {
        allowedExecutables.contains(executable)
            || blueutilCandidatePaths.contains(executable)
    }

    struct ProcessResult {
        let status: Int32
        let output: String
        var succeeded: Bool { status == 0 }
    }

    /// Runs an allowlisted executable with fixed arguments. Never use this
    /// with a shell; arguments are passed as an argv array, not interpreted.
    @discardableResult
    static func runProcess(executable: String, arguments: [String]) -> ProcessResult {
        guard isAllowedExecutable(executable) else {
            return ProcessResult(status: -1, output: "Refused: \(executable) is not on the allowlist.")
        }
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            return ProcessResult(status: -2, output: "Not found or not executable: \(executable)")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return ProcessResult(status: -3, output: "Launch failed: \(error.localizedDescription)")
        }
        // Outputs here are small (networksetup/osascript), so reading to EOF
        // before waiting cannot deadlock in practice.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        return ProcessResult(status: process.terminationStatus,
                             output: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: App catalogue

    /// Spoken name -> (display name, bundle identifier if known).
    /// Resolution tries the .app bundle by name first, then bundle ID,
    /// then a scan of /Applications, so a wrong bundle ID is not fatal.
    private static let knownApps: [String: (name: String, bundleID: String?)] = [
        "chrome": ("Google Chrome", "com.google.Chrome"),
        "google chrome": ("Google Chrome", "com.google.Chrome"),
        "final cut": ("Final Cut Pro", "com.apple.FinalCut"),
        "final cut pro": ("Final Cut Pro", "com.apple.FinalCut"),
        "capcut": ("CapCut", nil),
        "davinci": ("DaVinci Resolve", "com.blackmagic-design.DaVinciResolve"),
        "davinci resolve": ("DaVinci Resolve", "com.blackmagic-design.DaVinciResolve"),
        "resolve": ("DaVinci Resolve", "com.blackmagic-design.DaVinciResolve"),
        "instagram": ("Instagram", "com.burbn.instagram"),
        "whatsapp": ("WhatsApp", "net.whatsapp.WhatsApp"),
        "spotify": ("Spotify", "com.spotify.client"),
        "finder": ("Finder", "com.apple.finder"),
        "safari": ("Safari", "com.apple.Safari"),
        "settings": ("System Settings", "com.apple.systempreferences"),
        "system settings": ("System Settings", "com.apple.systempreferences"),
        "terminal": ("Terminal", "com.apple.Terminal"),
        "xcode": ("Xcode", "com.apple.dt.Xcode"),
        "notes": ("Notes", "com.apple.Notes"),
        "music": ("Music", "com.apple.Music"),
        "apple music": ("Music", "com.apple.Music"),
        "photos": ("Photos", "com.apple.Photos"),
        "mail": ("Mail", "com.apple.mail"),
        "calendar": ("Calendar", "com.apple.iCal"),
        "jarvis": ("Jarvis", "com.jayeshbablani.jarvis"),
        "finalcut": ("Final Cut Pro", "com.apple.FinalCut"),
        "google": ("Google Chrome", "com.google.Chrome"),
        "vs code": ("Visual Studio Code", "com.microsoft.VSCode"),
        "vscode": ("Visual Studio Code", "com.microsoft.VSCode"),
        "premiere": ("Adobe Premiere Pro", nil),
        "photoshop": ("Adobe Photoshop", nil),
        "reminders": ("Reminders", "com.apple.reminders"),
        "preview": ("Preview", "com.apple.Preview"),
        "activity monitor": ("Activity Monitor", "com.apple.ActivityMonitor")
    ]

    private static func normalised(_ name: String) -> String {
        name.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " app", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Finds the .app URL for a spoken app name, or nil.
    static func appURL(named rawName: String) -> URL? {
        let key = normalised(rawName)
        let entry = knownApps[key]
        let displayName = entry?.name ?? rawName.trimmingCharacters(in: .whitespacesAndNewlines)

        let searchDirs = [
            "/Applications",
            "\(NSHomeDirectory())/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            "/Applications/Utilities"
        ]
        for dir in searchDirs {
            let candidate = URL(fileURLWithPath: "\(dir)/\(displayName).app")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        if let bundleID = entry?.bundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url
        }
        // Fallback: fuzzy scan of app folders (names only, fast).
        var best: (URL, Int)?
        for dir in searchDirs {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let base = String(item.dropLast(4))
                let score = max(nameScore(query: displayName, candidate: base),
                                nameScore(query: rawName, candidate: base))
                if score >= 30, score > (best?.1 ?? 0) {
                    best = (URL(fileURLWithPath: "\(dir)/\(item)"), score)
                }
            }
        }
        return best?.0
    }

    /// v0.9.6 fuzzy name score: exact > contains > token overlap >
    /// small edit distance (ASR "terminl", "finalcut", "chrom").
    static func nameScore(query: String, candidate: String) -> Int {
        let q = normalised(query).replacingOccurrences(of: " ", with: "")
        let c = candidate.lowercased().replacingOccurrences(of: " ", with: "")
        guard !q.isEmpty, !c.isEmpty else { return 0 }
        if q == c { return 100 }
        if c.contains(q) || q.contains(c) { return 80 }
        let qTokens = Set(normalised(query).split(separator: " ").map(String.init))
        let cTokens = Set(candidate.lowercased().split(separator: " ").map(String.init))
        let overlap = qTokens.intersection(cTokens).count
        if overlap > 0 { return 50 + overlap * 10 }
        let distance = FuzzyFileFinder.levenshtein(q, c)
        if distance <= 2 { return 40 - distance * 5 }
        if q.count >= 4, c.hasPrefix(String(q.prefix(4))) { return 30 }
        return 0
    }

    private static func runningApp(named rawName: String) -> NSRunningApplication? {
        let key = normalised(rawName)
        let entry = knownApps[key]
        if let bundleID = entry?.bundleID,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            return app
        }
        let display = entry?.name ?? rawName
        let scored = NSWorkspace.shared.runningApplications
            .compactMap { app -> (NSRunningApplication, Int)? in
                guard let name = app.localizedName else { return nil }
                let score = max(nameScore(query: display, candidate: name),
                                nameScore(query: rawName, candidate: name))
                return score >= 30 ? (app, score) : nil
            }
            .sorted { $0.1 > $1.1 }
        return scored.first?.0
    }

    /// Resolved display name for spoken confirmations.
    static func resolvedAppName(named rawName: String) -> String {
        if let running = runningApp(named: rawName),
           let name = running.localizedName { return name }
        if let url = appURL(named: rawName) {
            return url.deletingPathExtension().lastPathComponent
        }
        return rawName
    }

    /// Launches the app, or brings it to the front if already running.
    @discardableResult
    static func launchApp(named rawName: String) -> Bool {
        if let running = runningApp(named: rawName) {
            return running.activate(from: .current, options: [.activateAllWindows])
        }
        guard let url = appURL(named: rawName) else { return false }
        return NSWorkspace.shared.open(url)
    }

    /// Asks the app to quit gracefully (it may prompt about unsaved work).
    @discardableResult
    static func quitApp(named rawName: String) -> Bool {
        guard let running = runningApp(named: rawName) else { return false }
        return running.terminate()
    }

    static func isAppRunning(named rawName: String) -> Bool {
        runningApp(named: rawName) != nil
    }

    // MARK: URLs

    @discardableResult
    static func openURL(_ url: URL, inChrome: Bool) -> Bool {
        if inChrome, let chrome = appURL(named: "chrome") {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open([url], withApplicationAt: chrome, configuration: config) { _, _ in }
            return true
        }
        return NSWorkspace.shared.open(url)
    }

    @discardableResult
    static func openURLString(_ string: String, inChrome: Bool) -> Bool {
        guard let url = URL(string: string) else { return false }
        return openURL(url, inChrome: inChrome)
    }

    // MARK: Typing (needs Accessibility permission)

    /// Types text into the frontmost app via synthetic Unicode key events.
    /// Works for Hinglish/English and any Unicode; the receiving field must
    /// already have keyboard focus.
    static func typeText(_ text: String) {
        guard !text.isEmpty,
              let source = CGEventSource(stateID: .hidSystemState) else { return }
        let utf16 = Array(text.utf16)
        let chunkSize = 16
        var index = 0
        while index < utf16.count {
            let chunk = Array(utf16[index..<min(index + chunkSize, utf16.count)])
            for keyDown in [true, false] {
                if let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown) {
                    event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                    event.post(tap: .cghidEventTap)
                }
            }
            index += chunkSize
        }
    }

    static func pressEnter() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        for keyDown in [true, false] {
            if let event = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: keyDown) {
                event.post(tap: .cghidEventTap)
            }
        }
    }

    // MARK: Wi-Fi

    /// Detects the Wi-Fi interface (usually en0) from hardware ports.
    static func wifiInterface() -> String? {
        let result = runProcess(executable: "/usr/sbin/networksetup",
                                arguments: ["-listallhardwareports"])
        guard result.succeeded else { return nil }
        var inWiFiBlock = false
        for line in result.output.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Hardware Port:") {
                let port = trimmed.replacingOccurrences(of: "Hardware Port:", with: "")
                    .trimmingCharacters(in: .whitespaces)
                inWiFiBlock = (port == "Wi-Fi" || port == "AirPort")
            } else if inWiFiBlock && trimmed.hasPrefix("Device:") {
                return trimmed.replacingOccurrences(of: "Device:", with: "")
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    static func setWiFi(on: Bool) -> String {
        guard let device = wifiInterface() else {
            return "Sir, I could not find a Wi-Fi interface on this Mac."
        }
        let result = runProcess(executable: "/usr/sbin/networksetup",
                                arguments: ["-setairportpower", device, on ? "on" : "off"])
        if result.succeeded {
            return on ? "Wi-Fi is on, sir." : "Wi-Fi is off, sir."
        }
        return "Sir, Wi-Fi could not be turned \(on ? "on" : "off"). \(result.output)"
    }

    // MARK: Bluetooth

    /// macOS has no built-in CLI for Bluetooth power. Uses blueutil:
    /// first the copy the Setup Centre auto-installs as a required
    /// module, then any Homebrew/PATH copy. If every copy fails (or
    /// none exists yet) it says so honestly with the fallback route
    /// instead of pretending success.
    static func setBluetooth(on: Bool) -> String {
        var lastFailure: String?
        for path in blueutilCandidatePaths
        where FileManager.default.isExecutableFile(atPath: path) {
            let result = runProcess(executable: path,
                                    arguments: ["-p", on ? "1" : "0"])
            if result.succeeded {
                return on ? "Bluetooth is on, sir." : "Bluetooth is off, sir."
            }
            // Try the next copy (e.g. a stale Jarvis copy vs Homebrew)
            // before giving up.
            lastFailure = result.output
        }
        if let lastFailure {
            return "Sir, blueutil failed: \(lastFailure) Setup Centre me blueutil check kijiye, ya Control Centre se Bluetooth toggle kar dijiye."
        }
        return "Sir, blueutil abhi installed nahi hai — ye required module hai aur Setup Centre use auto-download karta hai, wahan status check kijiye. Fallback: Terminal me 'brew install blueutil', ya Control Centre se Bluetooth toggle kar dijiye. I will not pretend otherwise."
    }

    // MARK: Screenshot

    /// Saves a timestamped PNG into `folder` (~/Desktop by default).
    /// Returns a spoken-ready result string including the file name.
    static func takeScreenshot(folder: String) -> String {
        let expanded = (folder as NSString).expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: expanded,
                                                 withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "Jarvis-Screenshot-\(formatter.string(from: Date())).png"
        let path = (expanded as NSString).appendingPathComponent(name)
        let result = runProcess(executable: "/usr/sbin/screencapture",
                                arguments: ["-x", path])
        if result.succeeded && FileManager.default.fileExists(atPath: path) {
            return "Screenshot saved as \(name), sir."
        }
        return "Sir, the screenshot failed. \(result.output)"
    }

    // MARK: Volume

    static func currentVolume() -> Int? {
        let result = runProcess(executable: "/usr/bin/osascript",
                                arguments: ["-e", "output volume of (get volume settings)"])
        return Int(result.output)
    }

    static func setVolume(percent: Int) -> String {
        let clamped = min(100, max(0, percent))
        let result = runProcess(executable: "/usr/bin/osascript",
                                arguments: ["-e", "set volume output volume \(clamped)"])
        return result.succeeded
            ? "Volume set to \(clamped) percent, sir."
            : "Sir, I could not change the volume. \(result.output)"
    }

    static func adjustVolume(delta: Int) -> String {
        guard let current = currentVolume() else {
            return "Sir, I could not read the current volume."
        }
        return setVolume(percent: current + delta)
    }

    static func mute() -> String {
        let result = runProcess(executable: "/usr/bin/osascript",
                                arguments: ["-e", "set volume with output muted"])
        return result.succeeded ? "Muted, sir." : "Sir, muting failed. \(result.output)"
    }

    static func unmute() -> String {
        let result = runProcess(executable: "/usr/bin/osascript",
                                arguments: ["-e", "set volume without output muted"])
        return result.succeeded ? "Sound is back, sir." : "Sir, unmuting failed. \(result.output)"
    }

    // MARK: Brightness (best effort)

    /// Posts the same system-defined key events the physical brightness keys
    /// send (NX_KEYTYPE_BRIGHTNESS_UP/DOWN). This is best effort: macOS may
    /// ignore synthetic media keys on some setups, and there is no public
    /// API to read back the level, so the result string says so honestly.
    /// `delta` is treated as approximate percentage points; each key press
    /// is roughly 6 points (16 steps across the full range).
    static func adjustBrightness(delta: Int) -> String {
        let steps = min(16, max(1, Int((Double(abs(delta)) / 6.25).rounded())))
        let keyType: Int32 = delta >= 0 ? 2 : 3 // NX_KEYTYPE_BRIGHTNESS_UP / _DOWN
        var posted = 0
        for _ in 0..<steps {
            if postSpecialKey(keyType) { posted += 1 }
        }
        if posted == 0 {
            return "Sir, macOS would not accept synthetic brightness keys here. The F1 and F2 keys remain the reliable route."
        }
        return delta >= 0
            ? "Brightness raised, sir — best effort, as macOS offers no direct control."
            : "Brightness lowered, sir — best effort, as macOS offers no direct control."
    }

    private static func postSpecialKey(_ keyType: Int32) -> Bool {
        var success = true
        for keyDown in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: 0xa00)
            let data1 = (Int(keyType) << 16) | ((keyDown ? 0xa : 0xb) << 8)
            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ), let cgEvent = event.cgEvent else {
                success = false
                continue
            }
            cgEvent.post(tap: .cghidEventTap)
        }
        return success
    }

    // MARK: Lock / sleep / shutdown / restart
    //
    // Callers (CommandRouter) must gate sleep/shutdown/restart behind
    // AppState.pendingConfirmation. macOS itself may also prompt or cancel
    // if apps have unsaved work.

    static func lockScreen() -> String {
        let cgSession = "/System/Library/CoreServices/Menu Extras/User.menu/Contents/Resources/CGSession"
        if FileManager.default.isExecutableFile(atPath: cgSession) {
            let result = runProcess(executable: cgSession, arguments: ["-suspend"])
            if result.succeeded { return "Locking the Mac, sir." }
        }
        // Fallback: Control+Command+Q, the standard lock shortcut.
        let result = runProcess(
            executable: "/usr/bin/osascript",
            arguments: ["-e", "tell application \"System Events\" to keystroke \"q\" using {control down, command down}"])
        return result.succeeded
            ? "Locking the Mac, sir."
            : "Sir, I could not lock the screen. \(result.output)"
    }

    static func sleepMac() -> String {
        let result = runProcess(executable: "/usr/bin/osascript",
                                arguments: ["-e", "tell application \"System Events\" to sleep"])
        return result.succeeded ? "Putting the Mac to sleep, sir."
                                : "Sir, sleep failed. \(result.output)"
    }

    static func shutdownMac() -> String {
        let result = runProcess(executable: "/usr/bin/osascript",
                                arguments: ["-e", "tell application \"System Events\" to shut down"])
        return result.succeeded ? "Shutting down, sir. Goodbye."
                                : "Sir, shutdown was refused. \(result.output)"
    }

    static func restartMac() -> String {
        let result = runProcess(executable: "/usr/bin/osascript",
                                arguments: ["-e", "tell application \"System Events\" to restart"])
        return result.succeeded ? "Restarting, sir."
                                : "Sir, restart was refused. \(result.output)"
    }
}
