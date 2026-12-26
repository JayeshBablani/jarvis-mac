// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import SwiftUI
import AppKit
import CryptoKit

// MARK: - In-app Setup Centre / downloader
//
// Jay installs Jarvis from a DMG, then this screen shows everything else
// Jarvis can use (voice models, ffmpeg, wake word, ...) and downloads it
// directly inside the app, so there is no hunting for files in a browser
// and no broken half-downloads from a dropped connection.
//
// Rules built in here:
//  * Free items only, from the official / upstream source for each item.
//  * Sizes in the catalog are ESTIMATES (labelled as such in the UI).
//  * No checksum is invented. Where no official checksum was verified,
//    checksumSHA256 is nil and the flow is trust-on-first-use: the app
//    computes a SHA-256 fingerprint, shows it, and only installs after
//    Jay taps "Confirm install". Later downloads must match that
//    fingerprint or they are refused.
//  * Downloaded code is never executed for real work automatically.
//    The one exception (Jay's v0.6.3 instruction): the two CLI tools
//    (ffmpeg, blueutil) are verify-run in staging with fixed, harmless
//    arguments only (`ffmpeg -version`, `blueutil --help`) before they
//    may be marked installed — a binary that does not run on this Mac
//    (wrong architecture, corrupt) is rejected and the next mirror is
//    tried. No shell, no other arguments, ever.
//  * Everything lands under
//    ~/Library/Application Support/JarvisMac/tools|models/<installSubpath>
//    and works offline after download. Remove deletes it again.

// MARK: Catalog types (public interface — keep names stable)

struct DownloadItem: Identifiable, Codable {
    let id: String
    let name: String
    let purpose: String
    let urlString: String?
    let sizeEstimateMB: Double
    let required: Bool
    let licence: String
    let installSubpath: String
    let kind: String            // "model" | "tool" | "voice" | "guide"
    /// v0.8.0: heavy/optional items NEVER auto-download (Qwen
    /// 14B/32B). Manual explicit tap only, with warning in UI.
    var manualOnly: Bool = false
    let guideText: String?
    /// Only set when verified from the official source. Nil = the app
    /// uses trust-on-first-use with a confirmation step (see header).
    var checksumSHA256: String? = nil
    /// Extra files that must come with the main file (e.g. a Piper
    /// voice needs its .onnx.json config next to the .onnx model).
    var companionURLStrings: [String] = []
    /// Fallback download sources for the main file, tried sequentially
    /// when the primary stalls, errors, returns HTTP >= 400, or the
    /// downloaded tool fails its verify-run. Empty = single source.
    var mirrorURLStrings: [String] = []
}

enum DownloadState: Equatable {
    case notDownloaded
    case downloading(progress: Double)
    case paused
    case verifying
    case installed
    case failed(String)
    case guideOnly
}

/// Live detail for one in-flight (or stall-paused) download, published
/// by DownloadManager.downloadActivity so the HUD / Setup Centre can
/// show speed, ETA and stall state instead of a frozen percentage.
/// Every catalog item is optional: a stalled item pauses itself after
/// bounded retries and never blocks Jarvis or the other downloads.
struct DownloadActivity: Identifiable, Equatable {
    let id: String
    var name: String
    var progress: Double = 0
    var bytesDownloaded: Int64 = 0
    var totalBytes: Int64 = 0
    var speedBytesPerSecond: Double = 0
    var etaSeconds: Double?
    var statusText: String = ""
    var isStalled: Bool = false
    var isPausedAfterStall: Bool = false
    var retryAttempt: Int = 0
    var isRequired: Bool = false
    var lastProgressAt: Date = Date()

    var speedText: String {
        if speedBytesPerSecond >= 1_000_000 {
            return String(format: "%.1f MB/s", speedBytesPerSecond / 1_000_000)
        }
        if speedBytesPerSecond >= 1_000 {
            return String(format: "%.0f KB/s", speedBytesPerSecond / 1_000)
        }
        return String(format: "%.0f B/s", speedBytesPerSecond)
    }
    var etaText: String? {
        guard let etaSeconds, etaSeconds.isFinite, etaSeconds > 0 else { return nil }
        if etaSeconds < 60 { return "\(Int(etaSeconds.rounded()))s" }
        if etaSeconds < 3600 {
            return "\(Int(etaSeconds) / 60)m \(Int(etaSeconds) % 60)s"
        }
        return "\(Int(etaSeconds) / 3600)h \((Int(etaSeconds) % 3600) / 60)m"
    }
    /// "8% · 120 KB/s · ETA 3m 10s" / stall / paused variants.
    var detailText: String {
        let pct = Int((progress * 100).rounded())
        if isPausedAfterStall {
            if isRequired {
                return "Paused at \(pct)% after repeated stalls — ye required module hai (Bluetooth control), baaki Jarvis chalega. Resume dabane par phir try hoga."
            }
            return "Paused at \(pct)% after repeated stalls — optional hai, Jarvis bina iske chalega. Resume dabane par wahin se aage badhega."
        }
        if isStalled {
            if retryAttempt == 0 {
                return "\(pct)% · slow — kuch der se koi data nahi aa raha"
            }
            return "\(pct)% · stalled (koi data nahi aa raha) — auto-retry \(retryAttempt)/\(DownloadManager.maxStallRetries)"
        }
        var text = "\(pct)%"
        if speedBytesPerSecond > 0 { text += " · \(speedText)" }
        if let etaText { text += " · ETA \(etaText)" }
        return text
    }
}

// MARK: - Download manager

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published var states: [String: DownloadState] = [:]
    @Published var statusLine: String = "Setup Centre ready."
    /// Set when a download finished and is waiting for Jay to confirm
    /// the fingerprint before anything is installed (trust-on-first-use).
    @Published var pendingConfirmation: DownloadItem?
    /// SHA-256 fingerprint of the staged download awaiting confirmation,
    /// keyed by item id, shown in the confirmation dialog.
    @Published var fingerprints: [String: String] = [:]
    /// Speed / ETA / stall detail per active or stall-paused item.
    @Published var downloadActivity: [String: DownloadActivity] = [:]
    /// One-time note when an item gives up after repeated stalls and
    /// parks itself paused. Shown once per stall episode (persisted,
    /// so a relaunch does not re-nag); acknowledgeStallNote() clears
    /// the banner, a manual Resume re-arms it for a future episode.
    @Published var stallNote: String?
    @Published var stallNoteItemID: String?

    // Stall policy: no byte progress for 30s => cancel with resume
    // data and auto-resume after backoff, at most 3 retries. After
    // that the item parks paused (resume data kept) instead of
    // sitting at a frozen percentage forever (v0.5.4: FFmpeg 8%).
    static let stallTimeoutSeconds: TimeInterval = 30
    static let maxStallRetries = 3
    static let stallBackoffSeconds: [TimeInterval] = [5, 15, 45]
    private static let watchdogIntervalSeconds: TimeInterval = 5
    private static let stallPausedKey = "JarvisSetup.stallPausedIDs.v1"
    private static let stallNotifiedKey = "JarvisSetup.stallNotifiedIDs.v1"
    /// Browser-like UA: some static-build hosts stall or refuse
    /// unknown app UAs (the old "JarvisMac-SetupCentre" string).
    static let downloadUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"

    let catalog: [DownloadItem] = DownloadManager.makeCatalog()

    // MARK: Internal job bookkeeping

    private struct RemoteFile: Codable {
        var urlString: String
        /// Path relative to the staged install root.
        var relativePath: String
        var expectedBytes: Int64
        /// Mirror sources for this file (optional so job manifests
        /// written by older versions still decode).
        var mirrorURLStrings: [String]? = nil
        /// 0 = primary urlString as first built; 1... = mirror index+1.
        /// urlString always holds the ACTIVE source.
        var mirrorIndex: Int? = nil
    }

    private struct Job: Codable {
        var itemID: String
        var files: [RemoteFile]
        var index: Int
        var completedBytes: Int64
    }

    private var jobs: [String: Job] = [:]
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var itemIDByTaskID: [Int: String] = [:]
    private var pausingIDs: Set<String> = []
    private var pendingQueue: [DownloadItem] = []

    // Stall watchdog bookkeeping (all main-actor).
    private struct TransferSample {
        var lastBytes: Int64 = 0          // completedBytes + current written
        var lastProgressAt: Date = Date()
        var lastSampleAt: Date = Date()
        var lastSampleBytes: Int64 = 0
        var speedBytesPerSecond: Double = 0
        var lastPublishedAt: Date = .distantPast
        var bytesAtLastStall: Int64 = 0
    }
    private var samples: [String: TransferSample] = [:]
    private var stallRetryCounts: [String: Int] = [:]
    private var stallRestartIDs: Set<String> = []
    private var retryWorkItems: [String: DispatchWorkItem] = [:]
    private var watchdogTimer: Timer?
    private var stallPausedIDs: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: DownloadManager.stallPausedKey) ?? [])
    private var stallNotifiedIDs: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: DownloadManager.stallNotifiedKey) ?? [])

    private let bridge = DownloadBridge()
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        // Inactivity bound only; the 30s no-progress watchdog below is
        // what actually detects and restarts a stalled transfer.
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 60 * 60 * 6
        return URLSession(configuration: config, delegate: bridge, delegateQueue: nil)
    }()

    init() {
        bridge.onProgress = { [weak self] taskID, written, expected in
            Task { @MainActor in self?.handleProgress(taskID: taskID, written: written, expected: expected) }
        }
        bridge.onComplete = { [weak self] taskID, statusCode, error, resumeData in
            Task { @MainActor in
                self?.handleComplete(taskID: taskID, statusCode: statusCode,
                                     error: error, resumeData: resumeData)
            }
        }
        refreshStates()
        startWatchdog()
    }

    // MARK: Stall watchdog

    private func startWatchdog() {
        watchdogTimer?.invalidate()
        let timer = Timer(timeInterval: Self.watchdogIntervalSeconds,
                          repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchdogTick() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        watchdogTimer = timer
    }

    private func watchdogTick(now: Date = Date()) {
        // Snapshot keys: handleStall mutates `samples` during the loop.
        for itemID in Array(samples.keys) where tasks[itemID] != nil {
            guard let sample = samples[itemID] else { continue }
            guard let item = catalog.first(where: { $0.id == itemID }),
                  !stallRestartIDs.contains(itemID),
                  !pausingIDs.contains(itemID) else { continue }
            let idle = now.timeIntervalSince(sample.lastProgressAt)
            if idle >= Self.stallTimeoutSeconds {
                handleStall(item, idleSeconds: idle)
            } else if idle >= 10, var activity = downloadActivity[itemID],
                      !activity.isStalled {
                // Honest early warning + decayed speed, before the
                // 30s restart threshold.
                activity.isStalled = true
                activity.speedBytesPerSecond = 0
                activity.etaSeconds = nil
                activity.statusText = "Slow — \(Int(idle))s se koi data nahi"
                downloadActivity[itemID] = activity
            }
        }
    }

    /// No bytes for 30s. Retry from resume data with backoff (max 3);
    /// after that park paused with resume data preserved and a
    /// one-time note. Never blocks anything else — every item in the
    /// catalog is optional, FFmpeg included.
    private func handleStall(_ item: DownloadItem, idleSeconds: TimeInterval) {
        guard let task = tasks[item.id] else { return }
        let attempt = (stallRetryCounts[item.id] ?? 0) + 1
        stallRestartIDs.insert(item.id)
        if var sample = samples[item.id] {
            sample.bytesAtLastStall = sample.lastBytes
            samples[item.id] = sample
        }
        AuditLog.append("SetupCentre stall \(item.id): no progress for \(Int(idleSeconds))s, attempt \(attempt)")
        task.cancel(byProducingResumeData: { [weak self] data in
            Task { @MainActor in
                guard let self else { return }
                if let data, !data.isEmpty {
                    try? FileManager.default.createDirectory(
                        at: self.workDir(for: item), withIntermediateDirectories: true)
                    try? data.write(to: self.resumeDataURL(for: item))
                }
                self.cleanupTask(for: item)
                self.stallRestartIDs.remove(item.id)
                // A stalled source is a bad source: switch mirror
                // first (fresh download — resume data is URL-specific
                // and cannot carry across mirrors), retry the same
                // source only when no mirror is left.
                if self.tryAdvanceMirror(item, reason: "stall") {
                    return
                }
                if attempt <= Self.maxStallRetries {
                    self.stallRetryCounts[item.id] = attempt
                    let backoff = Self.stallBackoffSeconds[
                        min(attempt - 1, Self.stallBackoffSeconds.count - 1)]
                    self.updateActivity(for: item, speed: 0, stalled: true,
                                        retryAttempt: attempt,
                                        status: "Stalled — \(Int(backoff))s me auto-retry \(attempt)/\(Self.maxStallRetries)")
                    self.statusLine = "\(item.name) stalled — \(Int(backoff))s me auto-retry \(attempt)/\(Self.maxStallRetries) hoga. \(Self.blockingNote(for: item))"
                    let work = DispatchWorkItem { [weak self] in
                        Task { @MainActor in
                            guard let self else { return }
                            self.retryWorkItems[item.id] = nil
                            // Only auto-resume if still parked in the
                            // downloading state (Jay may have paused /
                            // removed it during the backoff).
                            if case .downloading = self.states[item.id] ?? .notDownloaded {
                                self.resume(item, isStallRetry: true)
                            }
                        }
                    }
                    self.retryWorkItems[item.id] = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + backoff,
                                                  execute: work)
                } else {
                    self.parkAfterStalls(item)
                }
            }
        })
    }

    private func parkAfterStalls(_ item: DownloadItem) {
        stallRetryCounts[item.id] = Self.maxStallRetries
        stallPausedIDs.insert(item.id)
        persistStallSets()
        states[item.id] = .paused
        updateActivity(for: item, speed: 0, stalled: true, pausedAfterStall: true,
                       retryAttempt: Self.maxStallRetries,
                       status: "Paused after repeated stalls")
        statusLine = "\(item.name) baar-baar stall ho raha tha, isliye paused hai — \(Self.blockingNote(for: item)) Setup Centre se Resume dabane par phir try hoga."
        if !stallNotifiedIDs.contains(item.id), stallNote == nil {
            stallNotifiedIDs.insert(item.id)
            persistStallSets()
            stallNoteItemID = item.id
            stallNote = statusLine
        }
        AuditLog.append("SetupCentre parked after stalls \(item.id)")
    }

    /// Honest blocking wording: blueutil is required (Bluetooth only),
    /// everything else — ffmpeg included — never blocks Jarvis.
    static func blockingNote(for item: DownloadItem) -> String {
        item.required
            ? "Ye required module hai, par sirf usi feature ke liye — baaki Jarvis chalega."
            : "Ye optional hai, Jarvis bina iske chalega."
    }

    // MARK: Mirror fallback

    /// If the current job file has an untried mirror, switch to it and
    /// restart that file fresh. Returns true when a switch happened.
    /// Caller must already have cleaned up any running task.
    @discardableResult
    private func tryAdvanceMirror(_ item: DownloadItem, reason: String) -> Bool {
        if jobs[item.id] == nil { jobs[item.id] = loadJob(for: item) }
        guard var job = jobs[item.id] else { return false }
        // The mirrored file is the main file; during download it is
        // job.index, after download (verify failure) index == count.
        guard let fileIndex = job.files.firstIndex(where: {
            !($0.mirrorURLStrings ?? []).isEmpty
        }) else { return false }
        var file = job.files[fileIndex]
        let mirrors = file.mirrorURLStrings ?? []
        let current = file.mirrorIndex ?? 0
        guard current < mirrors.count else { return false }
        let next = current + 1
        // Drop the old source's staged bytes and resume data: neither
        // is valid for a different URL.
        let staged = stagedRoot(for: item)
        try? FileManager.default.removeItem(
            at: staged.appendingPathComponent(file.relativePath))
        try? FileManager.default.removeItem(
            at: staged.appendingPathComponent("_extracted"))
        if item.kind == "tool" {
            try? FileManager.default.removeItem(
                at: staged.appendingPathComponent(item.id))
        }
        try? FileManager.default.removeItem(at: resumeDataURL(for: item))
        try? FileManager.default.removeItem(at: readyMarkerURL(for: item))
        fingerprints[item.id] = nil
        file.urlString = mirrors[next - 1]
        file.mirrorIndex = next
        let name = URL(string: file.urlString)?.lastPathComponent ?? item.id
        file.relativePath = Self.stagedRelativePath(item: item, fileName: name)
        file.expectedBytes = Int64(item.sizeEstimateMB * 1_000_000)
        job.files[fileIndex] = file
        job.index = fileIndex
        job.completedBytes = 0
        jobs[item.id] = job
        saveJob(job, for: item)
        stallRetryCounts[item.id] = 0
        clearStallState(for: item, resetRetries: true)
        samples[item.id] = nil
        states[item.id] = .downloading(progress: 0)
        statusLine = "\(item.name): pehla source \(reason) ho gaya — mirror \(next + 1)/\(mirrors.count + 1) se fresh download try ho raha hai. \(Self.blockingNote(for: item))"
        AuditLog.append("SetupCentre mirror switch \(item.id) -> \(next + 1)/\(mirrors.count + 1) (\(reason))")
        startCurrentFile(for: item)
        return true
    }

    func acknowledgeStallNote() {
        stallNote = nil
        stallNoteItemID = nil
    }

    private func persistStallSets() {
        UserDefaults.standard.set(Array(stallPausedIDs).sorted(),
                                  forKey: Self.stallPausedKey)
        UserDefaults.standard.set(Array(stallNotifiedIDs).sorted(),
                                  forKey: Self.stallNotifiedKey)
    }

    private func clearStallState(for item: DownloadItem, resetRetries: Bool) {
        retryWorkItems[item.id]?.cancel()
        retryWorkItems[item.id] = nil
        stallPausedIDs.remove(item.id)
        stallNotifiedIDs.remove(item.id)
        persistStallSets()
        if stallNoteItemID == item.id { acknowledgeStallNote() }
        if resetRetries { stallRetryCounts[item.id] = 0 }
    }

    private func updateActivity(for item: DownloadItem,
                                progress: Double? = nil,
                                bytes: Int64? = nil,
                                total: Int64? = nil,
                                speed: Double? = nil,
                                stalled: Bool? = nil,
                                pausedAfterStall: Bool? = nil,
                                retryAttempt: Int? = nil,
                                status: String? = nil) {
        var activity = downloadActivity[item.id]
            ?? DownloadActivity(id: item.id, name: item.name)
        activity.isRequired = item.required
        if let progress { activity.progress = progress }
        if let bytes { activity.bytesDownloaded = bytes }
        if let total, total > 0 { activity.totalBytes = total }
        if let speed { activity.speedBytesPerSecond = speed }
        if let stalled { activity.isStalled = stalled }
        if let pausedAfterStall { activity.isPausedAfterStall = pausedAfterStall }
        if let retryAttempt { activity.retryAttempt = retryAttempt }
        if let status { activity.statusText = status }
        if let sample = samples[item.id] {
            activity.lastProgressAt = sample.lastProgressAt
        }
        if activity.speedBytesPerSecond > 0, activity.totalBytes > activity.bytesDownloaded {
            activity.etaSeconds = Double(activity.totalBytes - activity.bytesDownloaded)
                / activity.speedBytesPerSecond
        } else if activity.isStalled || activity.speedBytesPerSecond <= 0 {
            activity.etaSeconds = nil
        }
        downloadActivity[item.id] = activity
    }

    // MARK: Catalog

    private static func makeCatalog() -> [DownloadItem] {
        baseCatalog() + BrainCatalog.downloadItems
    }

    private static func baseCatalog() -> [DownloadItem] {
        [
            DownloadItem(
                id: "ffmpeg",
                name: "FFmpeg (Apple Silicon)",
                purpose: "OPTIONAL lekin AUTO: Jarvis khud download try karega, par ye kabhi block nahi karega — bina ffmpeg ke bhi native AVFoundation analysis (loudness approx, silence, transients) chalega. Sirf analysis ke liye hai; edit/export aapke editor app (Final Cut/DaVinci/CapCut) me hoga. Agar Mac par pehle se ffmpeg hai (Homebrew/PATH), wahi use hoga, download nahi hoga.",
                urlString: "https://www.osxexperts.net/ffmpeg80arm.zip",
                sizeEstimateMB: 32,
                required: false,
                licence: "FFmpeg is LGPL-2.1+ (some builds include GPL components — check the build's licence file). Free for personal use. Mirrors, tried in order: OSXExperts native arm64, martin-riedl.de arm64, then evermeet.cx (Intel x86_64, needs Rosetta — only kept if it actually runs here).",
                installSubpath: "ffmpeg/ffmpeg",
                kind: "tool",
                guideText: "Teen mirror sources hain: ek stall/error ho toh Jarvis khud agla mirror try karega, aur binary ko '-version' chala kar verify kiye bina installed nahi manega. Jarvis uses it only to analyse reference/clip audio and cuts; editing/exporting happens in your editor app.",
                mirrorURLStrings: [
                    "https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/ffmpeg.zip",
                    "https://evermeet.cx/ffmpeg/getrelease/zip"
                ]
            ),
            DownloadItem(
                id: "daniel-voice",
                name: "Daniel — British system voice",
                purpose: "Jarvis ki asli butler wali awaaz. Ye macOS ki apni voice hai, isliye app ise download nahi kar sakta — System Settings se ek baar download karna padega, phir hamesha offline chalegi.",
                urlString: nil,
                sizeEstimateMB: 0,
                required: false,
                licence: "Included free with macOS by Apple. Size varies by voice quality (Enhanced/Premium), chosen in System Settings.",
                installSubpath: "",
                kind: "guide",
                guideText: "System Settings → Accessibility → Spoken Content → System Voice → Manage Voices → English (UK) → download Daniel (Enhanced or Premium). Jarvis picks it automatically. Apps cannot download Apple system voices for you — Apple only allows it from System Settings."
            ),
            DownloadItem(
                id: "whisper-large-v3-turbo",
                name: "Whisper large-v3-turbo (WhisperKit CoreML)",
                purpose: "Offline speech-to-text, Hindi + English dono samajhta hai. Badi file hai, lekin ek baar download ho gayi toh bina internet ke dictation aur transcription chalega, aur awaaz Mac se bahar nahi jayegi.",
                urlString: "https://huggingface.co/argmaxinc/whisperkit-coreml/tree/main/openai_whisper-large-v3-v20240930_626MB",
                sizeEstimateMB: 626,
                required: false,
                licence: "MIT (OpenAI Whisper model; CoreML conversion by Argmax / WhisperKit).",
                installSubpath: "whisper/openai_whisper-large-v3-v20240930_626MB",
                kind: "model",
                guideText: "Compressed large-v3-turbo CoreML model folder from Argmax's official Hugging Face repo. It is a folder of model files, so Jarvis downloads each file from that folder inside the app."
            ),
            DownloadItem(
                id: "sherpa-speaker-verification",
                name: "Speaker verification model (sherpa-onnx)",
                purpose: "Voiceprint ke liye — Jarvis pehchanega ki bolne wala Jay hai ya koi aur. Dangerous commands (shutdown, delete) sirf tumhari awaaz par khulenge.",
                urlString: "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx",
                sizeEstimateMB: 38,
                required: false,
                licence: "Apache-2.0 (sherpa-onnx by k2-fsa; 3D-Speaker ERes2Net embedding model).",
                installSubpath: "speaker/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx",
                kind: "model",
                guideText: "Official k2-fsa sherpa-onnx GitHub release asset (note: upstream spells the release tag 'speaker-recongition-models')."
            ),
            DownloadItem(
                id: "openwakeword-hey-jarvis",
                name: "Wake word — “Hey Jarvis” (openWakeWord)",
                purpose: "Hands-free jagane ke liye. Bina button dabaye bolo “Hey Jarvis” aur Jarvis sunna shuru karega. Chhoti file hai, pura offline chalta hai.",
                urlString: "https://github.com/dscripka/openWakeWord/releases/download/v0.5.1/hey_jarvis_v0.1.onnx",
                sizeEstimateMB: 3,
                required: false,
                licence: "CC BY-NC-SA 4.0 for the pre-trained models (non-commercial, share-alike, attribution to openWakeWord / David Scripka). Personal use on your own Mac is fine; do not ship these model files in a commercial product. openWakeWord code itself is Apache-2.0.",
                installSubpath: "wakeword/hey_jarvis_v0.1.onnx",
                kind: "model",
                guideText: "Downloads hey_jarvis_v0.1.onnx plus the two shared openWakeWord files it needs (melspectrogram.onnx, embedding_model.onnx) from the official v0.5.1 GitHub release.",
                companionURLStrings: [
                    "https://github.com/dscripka/openWakeWord/releases/download/v0.5.1/melspectrogram.onnx",
                    "https://github.com/dscripka/openWakeWord/releases/download/v0.5.1/embedding_model.onnx"
                ]
            ),
            DownloadItem(
                id: "piper-en-gb-alan",
                name: "Piper voice — British male (en_GB-alan-medium)",
                purpose: "Ek aur offline British awaaz, Daniel se alag. Jab Piper TTS wired hoga toh Jarvis isi se bol sakta hai, bina internet ke.",
                urlString: "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_GB/alan/medium/en_GB-alan-medium.onnx",
                sizeEstimateMB: 63,
                required: false,
                licence: "Piper voices repo (rhasspy/piper-voices): alan-medium model card lists CC0-1.0 for the model, with the source dataset under Mycroft non-commercial terms — fine for personal use; re-check the MODEL_CARD before any commercial redistribution.",
                installSubpath: "piper/en_GB-alan-medium.onnx",
                kind: "voice",
                guideText: "Downloads the .onnx voice plus its .onnx.json config from the official rhasspy/piper-voices Hugging Face repo.",
                companionURLStrings: [
                    "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_GB/alan/medium/en_GB-alan-medium.onnx.json"
                ]
            ),
            DownloadItem(
                id: "blueutil",
                name: "blueutil — Bluetooth control",
                purpose: "Bluetooth on/off voice command ke liye. Sach ye hai: blueutil ke GitHub releases me macOS binary hota hi nahi (v0.8.0 me verify kiya), isliye Jarvis ise download kar hi nahi sakta — pehle wala auto-download isiliye fail hota tha. Ek baar Homebrew se install karna padega, steps neeche hain. Baaki Jarvis bina iske pura chalega.",
                urlString: nil,
                sizeEstimateMB: 1,
                required: false,
                licence: "MIT (toy/blueutil), free via Homebrew.",
                installSubpath: "blueutil/blueutil",
                kind: "guide",
                guideText: "Step 1: Terminal kholo (Cmd+Space, Terminal likho). Step 2: Homebrew nahi hai toh ye paste karo: /bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\"  Step 3: brew install blueutil  Step 4: Jarvis restart karo — Bluetooth command chal jayega. Dono commands copy karne ke buttons neeche hain."
            )
        ]
    }

    // MARK: Paths

    private var appSupportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base.appendingPathComponent("JarvisMac", isDirectory: true)
    }

    private func baseDir(for item: DownloadItem) -> URL {
        switch item.kind {
        case "tool": return appSupportDir.appendingPathComponent("tools", isDirectory: true)
        default: return appSupportDir.appendingPathComponent("models", isDirectory: true)
        }
    }

    /// Final on-disk location of an installed item (file, or the model
    /// folder for Whisper). Nil for guide-only items.
    func installedURL(for item: DownloadItem) -> URL? {
        guard item.kind != "guide", !item.installSubpath.isEmpty else { return nil }
        return baseDir(for: item).appendingPathComponent(item.installSubpath)
    }

    /// Directory that staged files are moved into on confirmation.
    private func installRoot(for item: DownloadItem) -> URL? {
        guard let dest = installedURL(for: item) else { return nil }
        if item.id == "whisper-large-v3-turbo" { return dest }
        return dest.deletingLastPathComponent()
    }

    private func workDir(for item: DownloadItem) -> URL {
        appSupportDir.appendingPathComponent("downloads/\(item.id)", isDirectory: true)
    }
    private func stagedRoot(for item: DownloadItem) -> URL {
        workDir(for: item).appendingPathComponent("staged", isDirectory: true)
    }
    private func resumeDataURL(for item: DownloadItem) -> URL {
        workDir(for: item).appendingPathComponent("resume.data")
    }
    private func jobManifestURL(for item: DownloadItem) -> URL {
        workDir(for: item).appendingPathComponent("job.json")
    }
    private func readyMarkerURL(for item: DownloadItem) -> URL {
        workDir(for: item).appendingPathComponent("ready.txt")
    }

    /// Existing system copy of a CLI tool (Homebrew / PATH), if any.
    /// When one exists Jarvis uses it and never downloads its own.
    static func externalToolPath(named name: String) -> String? {
        let fm = FileManager.default
        for path in ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)"]
        where fm.isExecutableFile(atPath: path) {
            return path
        }
        let pathEnv = ProcessInfo.processInfo.environment["PATH"]
            ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        for dir in pathEnv.split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    /// Where the usable copy of ffmpeg/blueutil lives (Jarvis's own
    /// tools folder first, then an existing system copy), for UI text.
    func installedToolPath(for item: DownloadItem) -> String? {
        guard ["ffmpeg", "blueutil", "llama-cpp-server"].contains(item.id) else { return nil }
        if let dest = installedURL(for: item),
           FileManager.default.isExecutableFile(atPath: dest.path) {
            return dest.path
        }
        return Self.externalToolPath(
            named: item.id == "llama-cpp-server" ? "llama-server" : item.id)
    }

    /// Homebrew binary if present (Apple Silicon / Intel / PATH).
    static func brewPath() -> String? {
        externalToolPath(named: "brew")
    }

    private func isInstalledOnDisk(_ item: DownloadItem) -> Bool {
        if ["ffmpeg", "blueutil", "llama-cpp-server"].contains(item.id) {
            // Own copy OR an existing Homebrew/PATH copy both count:
            // already-installed modules are never re-downloaded.
            return installedToolPath(for: item) != nil
        }
        guard let dest = installedURL(for: item) else { return false }
        let fm = FileManager.default
        if item.id == "whisper-large-v3-turbo" {
            return ["AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc"]
                .allSatisfy { fm.fileExists(atPath: dest.appendingPathComponent($0).path) }
        }
        guard fm.fileExists(atPath: dest.path),
              let size = (try? fm.attributesOfItem(atPath: dest.path))?[.size] as? NSNumber,
              size.int64Value > 0 else { return false }
        // Companion files must sit next to the main file.
        for companion in item.companionURLStrings {
            guard let name = URL(string: companion)?.lastPathComponent else { continue }
            let sibling = dest.deletingLastPathComponent().appendingPathComponent(name)
            if !fm.fileExists(atPath: sibling.path) { return false }
        }
        return true
    }

    // MARK: Public state

    /// Standing auto-download permission (Jay's instruction, ON by
    /// default): required catalog modules download in the background
    /// after launch and install automatically once the SHA-256
    /// fingerprint verifies. A changed fingerprint is still refused.
    /// Jay can pause/disable in Settings; progress shows in Setup Centre.
    @Published var autoDownloadEnabled: Bool = {
        UserDefaults.standard.object(forKey: "JarvisSetup.autoDownloadEnabled") as? Bool ?? true
    }() {
        didSet {
            UserDefaults.standard.set(autoDownloadEnabled,
                                      forKey: "JarvisSetup.autoDownloadEnabled")
            AuditLog.append("SetupCentre auto-download \(autoDownloadEnabled ? "ENABLED (standing permission)" : "disabled")")
            if autoDownloadEnabled { autoStartDownloads() }
        }
    }

    /// Kick off background downloads for every not-yet-installed,
    /// non-guide catalog item. Safe to call repeatedly.
    /// Items Jay paused/removed/declined: NEVER auto-restart,
    /// across launches, until he explicitly taps Download again.
    var declinedIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(
            forKey: "JarvisSetup.declinedIDs") ?? []) }
        set { UserDefaults.standard.set(Array(newValue),
              forKey: "JarvisSetup.declinedIDs") }
    }

    func autoStartDownloads() {
        guard autoDownloadEnabled else { return }
        refreshStates()
        for item in catalog where item.kind != "guide"
            && item.id != "llama-cpp-server"  // manual Download tap only
            && !item.manualOnly
            && !declinedIDs.contains(item.id)
            && !isInstalledOnDisk(item) {
            // A stall-parked OPTIONAL item stays paused until Jay taps
            // Resume. A REQUIRED item (blueutil) must install, so each
            // launch retries it with a fresh mirror cycle (bounded
            // retries, then it parks again — never blocks Jarvis).
            if stallPausedIDs.contains(item.id), !item.required { continue }
            if tasks[item.id] == nil, retryWorkItems[item.id] == nil {
                download(item)
            }
        }
    }

    func refreshStates() {
        for item in catalog {
            if let current = states[item.id] {
                switch current {
                case .downloading, .verifying: continue
                default: break
                }
            }
            if item.kind == "guide" {
                states[item.id] = isInstalledOnDisk(item) ? .installed : .guideOnly
            } else if isInstalledOnDisk(item) {
                states[item.id] = .installed
            } else if FileManager.default.fileExists(atPath: readyMarkerURL(for: item).path) {
                states[item.id] = .verifying
                if pendingConfirmation == nil, !pendingQueue.contains(where: { $0.id == item.id }) {
                    pendingQueue.append(item)
                    advancePendingQueue()
                }
                if fingerprints[item.id] == nil,
                   let saved = try? String(contentsOf: readyMarkerURL(for: item), encoding: .utf8) {
                    fingerprints[item.id] = saved.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else if FileManager.default.fileExists(atPath: resumeDataURL(for: item).path) {
                states[item.id] = .paused
                if stallPausedIDs.contains(item.id),
                   downloadActivity[item.id]?.isPausedAfterStall != true {
                    updateActivity(for: item, stalled: true,
                                   pausedAfterStall: true,
                                   retryAttempt: Self.maxStallRetries,
                                   status: "Paused after repeated stalls")
                }
            } else if case .failed = states[item.id] ?? .notDownloaded {
                continue
            } else {
                states[item.id] = .notDownloaded
            }
        }
    }

    func totalInstalledMB() -> Double {
        var total: Int64 = 0
        for item in catalog where item.kind != "guide" {
            guard let root = installRoot(for: item) else { continue }
            total += Self.directorySize(root)
        }
        return Double(total) / 1_000_000.0
    }

    private static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        }
        var total: Int64 = 0
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
            for case let file as URL in enumerator {
                let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
            }
        }
        return total
    }

    // MARK: Download / pause / resume / remove

    func download(_ item: DownloadItem) {
        // Explicit tap = Jay changed his mind: un-decline.
        var declined = declinedIDs
        declined.remove(item.id)
        declinedIDs = declined
        guard item.kind != "guide", item.urlString != nil else {
            statusLine = "\(item.name): ye guide item hai — neeche diye steps follow karo."
            return
        }
        if tasks[item.id] != nil { return }
        if item.required, stallPausedIDs.contains(item.id) {
            // Previous cycle exhausted its mirrors/retries: start the
            // mirror list from the top instead of resuming a dead URL.
            jobs[item.id] = nil
            try? FileManager.default.removeItem(at: workDir(for: item))
        }
        clearStallState(for: item, resetRetries: true)
        if isInstalledOnDisk(item) {
            states[item.id] = .installed
            statusLine = "\(item.name) pehle se installed hai."
            return
        }
        // Resume an interrupted job if we have one.
        if FileManager.default.fileExists(atPath: resumeDataURL(for: item).path),
           loadJob(for: item) != nil {
            resume(item)
            return
        }
        states[item.id] = .downloading(progress: 0)
        statusLine = "\(item.name) download shuru ho raha hai…"
        Task { @MainActor in
            do {
                let files = try await self.buildFileList(for: item)
                let job = Job(itemID: item.id, files: files, index: 0, completedBytes: 0)
                self.jobs[item.id] = job
                self.saveJob(job, for: item)
                try FileManager.default.createDirectory(
                    at: self.stagedRoot(for: item), withIntermediateDirectories: true)
                self.startCurrentFile(for: item)
            } catch {
                self.fail(item, message: Self.friendlyError(error))
            }
        }
    }

    func pause(_ item: DownloadItem) {
        var declined = declinedIDs
        declined.insert(item.id)
        declinedIDs = declined
        if tasks[item.id] == nil, retryWorkItems[item.id] != nil {
            retryWorkItems[item.id]?.cancel()
            retryWorkItems[item.id] = nil
            states[item.id] = .paused
            updateActivity(for: item, speed: 0, stalled: false,
                           status: "Paused")
            statusLine = "\(item.name) paused. Resume dabane par wahin se aage badhega."
            return
        }
        guard let task = tasks[item.id] else { return }
        pausingIDs.insert(item.id)
        statusLine = "\(item.name) pause ho raha hai…"
        task.cancel(byProducingResumeData: { [weak self] data in
            Task { @MainActor in
                guard let self else { return }
                if let data {
                    try? FileManager.default.createDirectory(
                        at: self.workDir(for: item), withIntermediateDirectories: true)
                    try? data.write(to: self.resumeDataURL(for: item))
                }
                self.cleanupTask(for: item)
                self.pausingIDs.remove(item.id)
                self.states[item.id] = .paused
                self.updateActivity(for: item, speed: 0, stalled: false,
                                    status: "Paused")
                self.statusLine = "\(item.name) paused. Resume dabane par wahin se aage badhega."
            }
        })
    }

    func resume(_ item: DownloadItem) {
        resume(item, isStallRetry: false)
    }

    private func resume(_ item: DownloadItem, isStallRetry: Bool) {
        guard tasks[item.id] == nil else { return }
        if !isStallRetry, stallPausedIDs.contains(item.id) {
            // Jay tapped Resume after repeated stalls: if every
            // mirror was already tried, restart the mirror cycle
            // fresh rather than resuming the last dead source.
            if jobs[item.id] == nil { jobs[item.id] = loadJob(for: item) }
            let exhausted = jobs[item.id]?.files.contains {
                let mirrors = $0.mirrorURLStrings ?? []
                return !mirrors.isEmpty && ($0.mirrorIndex ?? 0) >= mirrors.count
            } ?? false
            if exhausted {
                jobs[item.id] = nil
                try? FileManager.default.removeItem(at: workDir(for: item))
                clearStallState(for: item, resetRetries: true)
                download(item)
                return
            }
        }
        if !isStallRetry {
            // Jay explicitly asked: fresh retry budget, note re-armed.
            clearStallState(for: item, resetRetries: true)
        }
        if jobs[item.id] == nil { jobs[item.id] = loadJob(for: item) }
        guard jobs[item.id] != nil else {
            // No saved job (e.g. resume data without manifest): start fresh.
            try? FileManager.default.removeItem(at: resumeDataURL(for: item))
            download(item)
            return
        }
        states[item.id] = .downloading(progress: progressFraction(for: item, currentWritten: 0))
        statusLine = "\(item.name) resume ho raha hai…"
        startCurrentFile(for: item, useResumeData: true)
    }

    func remove(_ item: DownloadItem) {
        var declined = declinedIDs
        declined.insert(item.id)
        declinedIDs = declined
        // A Homebrew/PATH copy is not Jarvis's to delete.
        if (item.id == "ffmpeg" || item.id == "blueutil"),
           let dest = installedURL(for: item),
           !FileManager.default.fileExists(atPath: dest.path),
           let external = Self.externalToolPath(named: item.id) {
            states[item.id] = .installed
            statusLine = "\(item.name) system par pehle se hai (\(external)) — Jarvis use hi use karega, delete nahi karega."
            return
        }
        if let task = tasks[item.id] {
            pausingIDs.insert(item.id)   // swallow the cancellation callback
            task.cancel()
            cleanupTask(for: item)
            pausingIDs.remove(item.id)
        }
        jobs[item.id] = nil
        clearStallState(for: item, resetRetries: true)
        samples[item.id] = nil
        downloadActivity[item.id] = nil
        try? FileManager.default.removeItem(at: workDir(for: item))
        if item.kind != "guide", let root = installRoot(for: item) {
            try? FileManager.default.removeItem(at: root)
        }
        if pendingConfirmation?.id == item.id { pendingConfirmation = nil }
        pendingQueue.removeAll { $0.id == item.id }
        fingerprints[item.id] = nil
        states[item.id] = item.kind == "guide" ? .guideOnly : .notDownloaded
        statusLine = "\(item.name) hata diya. Storage free ho gaya."
        advancePendingQueue()
    }

    // MARK: Confirmation (trust-on-first-use)

    func confirmPendingInstall() {
        guard let item = pendingConfirmation else { return }
        pendingConfirmation = nil
        do {
            guard let root = installRoot(for: item) else {
                throw NSError(domain: "JarvisSetup", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Install path nahi mila."])
            }
            let fm = FileManager.default
            try fm.createDirectory(at: root.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            if fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) }
            try fm.moveItem(at: stagedRoot(for: item), to: root)
            // Tools get the executable bit only now, after confirmation.
            // Nothing is executed here — ever.
            if item.kind == "tool", let dest = installedURL(for: item) {
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
            }
            if let fingerprint = fingerprints[item.id] {
                Self.storeFingerprint(fingerprint, for: item.id)
            }
            try? fm.removeItem(at: workDir(for: item))
            states[item.id] = .installed
            statusLine = "\(item.name) installed ✓ Ab ye offline chalega."
            AuditLog.append("SetupCentre installed \(item.id)")
        } catch {
            fail(item, message: "Install nahi ho paya: \(error.localizedDescription)")
        }
        advancePendingQueue()
    }

    func discardPendingInstall() {
        guard let item = pendingConfirmation else { return }
        pendingConfirmation = nil
        try? FileManager.default.removeItem(at: workDir(for: item))
        fingerprints[item.id] = nil
        states[item.id] = .notDownloaded
        statusLine = "\(item.name) discard kar diya — kuch install nahi hua."
        advancePendingQueue()
    }

    private func advancePendingQueue() {
        guard pendingConfirmation == nil, !pendingQueue.isEmpty else { return }
        pendingConfirmation = pendingQueue.removeFirst()
    }

    // MARK: File list construction

    private func buildFileList(for item: DownloadItem) async throws -> [RemoteFile] {
        guard let urlString = item.urlString else { return [] }
        if item.id == "whisper-large-v3-turbo" {
            return try await whisperFileList()
        }
        if item.id == "blueutil" {
            return try await blueutilFileList(for: item)
        }
        if item.id == "llama-cpp-server" {
            return try await llamaFileList(for: item)
        }
        var files: [RemoteFile] = []
        let mainName = URL(string: urlString)?.lastPathComponent ?? item.id
        files.append(RemoteFile(
            urlString: urlString,
            relativePath: Self.stagedRelativePath(item: item, fileName: mainName),
            expectedBytes: Int64(item.sizeEstimateMB * 1_000_000),
            mirrorURLStrings: item.mirrorURLStrings,
            mirrorIndex: 0))
        for companion in item.companionURLStrings {
            let name = URL(string: companion)?.lastPathComponent ?? "companion"
            files.append(RemoteFile(urlString: companion, relativePath: name, expectedBytes: 0))
        }
        return files
    }

    /// WhisperKit models are a folder of CoreML files on Hugging Face,
    /// not one zip. Ask the HF API for the folder listing, then download
    /// every file into the same relative layout.
    private func whisperFileList() async throws -> [RemoteFile] {
        let folder = "openai_whisper-large-v3-v20240930_626MB"
        let api = "https://huggingface.co/api/models/argmaxinc/whisperkit-coreml/tree/main/\(folder)?recursive=true"
        guard let apiURL = URL(string: api) else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(from: apiURL)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw NSError(domain: "JarvisSetup", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "Hugging Face ne HTTP \(http.statusCode) diya. Thodi der baad retry karo."])
        }
        struct Entry: Decodable { let path: String; let type: String; let size: Int64? }
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        let files = entries.filter { $0.type == "file" }.map { entry -> RemoteFile in
            let relative = entry.path.hasPrefix(folder + "/")
                ? String(entry.path.dropFirst(folder.count + 1)) : entry.path
            let encoded = entry.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? entry.path
            return RemoteFile(
                urlString: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/main/\(encoded)",
                relativePath: relative,
                expectedBytes: entry.size ?? 0)
        }
        guard !files.isEmpty else {
            throw NSError(domain: "JarvisSetup", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Model folder khaali mila — Hugging Face par kuch badla hoga. Baad me retry karo."])
        }
        return files
    }

    /// blueutil ships through the official toy/blueutil GitHub
    /// releases. The exact asset name varies by release, so ask the
    /// GitHub API for the latest release and take its macOS binary
    /// asset(s) — first as primary, the rest as mirrors — instead of
    /// guessing a versioned URL. No binary asset = honest failure
    /// with the Homebrew fallback, never a source tarball passed off
    /// as a binary.
    private func blueutilFileList(for item: DownloadItem) async throws -> [RemoteFile] {
        let api = "https://api.github.com/repos/toy/blueutil/releases/latest"
        guard let apiURL = URL(string: api) else { throw URLError(.badURL) }
        var request = URLRequest(url: apiURL)
        request.setValue(Self.downloadUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw NSError(domain: "JarvisSetup", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "GitHub ne HTTP \(http.statusCode) diya. Thodi der baad Retry karo, ya Terminal me 'brew install blueutil' chala do."])
        }
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int64?
        }
        struct Release: Decodable { let assets: [Asset] }
        let release = try JSONDecoder().decode(Release.self, from: data)
        let candidates = release.assets.filter { asset in
            let name = asset.name.lowercased()
            guard name.contains("blueutil"), !name.contains("source") else { return false }
            if Self.isArchiveName(name) { return true }
            // Raw binary asset (possibly version-named, e.g.
            // "blueutil-2.11.0"): accept unless it is clearly not one.
            let ext = (name as NSString).pathExtension
            return !["dmg", "pkg", "sha256", "txt", "md", "sig",
                      "asc", "json", "plist"].contains(ext)
        }.sorted { a, b in
            // Prefer an explicitly macOS / universal / arm64 asset.
            func score(_ name: String) -> Int {
                let n = name.lowercased()
                var value = 0
                if n.contains("arm64") || n.contains("universal") { value += 3 }
                if n.contains("macos") || n.contains("darwin") || n.contains("osx") { value += 2 }
                if n.hasSuffix(".zip") { value += 1 }
                return value
            }
            return score(a.name) > score(b.name)
        }
        guard let primary = candidates.first else {
            throw NSError(domain: "JarvisSetup", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "blueutil ke latest GitHub release me macOS binary asset nahi mila. Fallback: Terminal me 'brew install blueutil' chala do, ya Control Centre se Bluetooth toggle karo. Jarvis baad me phir try karega."])
        }
        let mirrors = candidates.dropFirst().map { $0.browser_download_url }
        let isArchive = Self.isArchiveName(primary.name)
        return [RemoteFile(
            urlString: primary.browser_download_url,
            relativePath: isArchive ? "_archive/\(primary.name)" : "blueutil",
            expectedBytes: primary.size ?? Int64(item.sizeEstimateMB * 1_000_000),
            mirrorURLStrings: mirrors,
            mirrorIndex: 0)]
    }

    /// llama.cpp official release: pick macOS arm64 archive asset.
    private func llamaFileList(for item: DownloadItem) async throws -> [RemoteFile] {
        let api = "https://api.github.com/repos/ggml-org/llama.cpp/releases/latest"
        guard let apiURL = URL(string: api) else { throw URLError(.badURL) }
        var request = URLRequest(url: apiURL)
        request.setValue(Self.downloadUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw NSError(domain: "JarvisSetup", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "GitHub ne HTTP \(http.statusCode) diya. Thodi der baad Retry karo, ya Terminal me 'brew install llama.cpp' chala do."])
        }
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int64?
        }
        struct Release: Decodable { let assets: [Asset] }
        let release = try JSONDecoder().decode(Release.self, from: data)
        let candidates = release.assets.filter { asset in
            let n = asset.name.lowercased()
            return n.contains("macos") && n.contains("arm64")
                && Self.isArchiveName(n)
        }.sorted { a, b in
            // Prefer plain bin build over xcframework/kleidiai variants.
            func score(_ n: String) -> Int {
                var v = 0
                if n.contains("bin-macos") { v += 3 }
                if n.hasSuffix(".zip") { v += 1 }
                if n.contains("xcframework") { v -= 5 }
                return v
            }
            return score(a.name.lowercased()) > score(b.name.lowercased())
        }
        guard let primary = candidates.first else {
            throw NSError(domain: "JarvisSetup", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: "llama.cpp latest release me macOS arm64 archive nahi mila. Fallback: Terminal me 'brew install llama.cpp'."])
        }
        return [RemoteFile(
            urlString: primary.browser_download_url,
            relativePath: "_archive/\(primary.name)",
            expectedBytes: primary.size ?? Int64(item.sizeEstimateMB * 1_000_000),
            mirrorURLStrings: candidates.dropFirst().map { $0.browser_download_url },
            mirrorIndex: 0)]
    }

    /// Staged path for a downloaded main file. Archive endpoints
    /// whose URL does not end in .zip (evermeet.cx .../getrelease/zip)
    /// still stage as an archive so finalize unpacks them.
    private static func stagedRelativePath(item: DownloadItem,
                                           fileName: String) -> String {
        if isArchiveName(fileName) { return "_archive/\(fileName)" }
        if item.id == "ffmpeg" { return "_archive/ffmpeg.zip" }
        return fileName
    }

    private static func isArchiveName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".zip") || lower.hasSuffix(".tar.bz2")
            || lower.hasSuffix(".tgz") || lower.hasSuffix(".tar.gz")
            || lower.hasSuffix(".tar.xz") || lower.hasSuffix(".txz")
    }

    // MARK: Task engine

    private func startCurrentFile(for item: DownloadItem, useResumeData: Bool = false) {
        guard var job = jobs[item.id] else { return }
        guard job.index < job.files.count else {
            finalize(item)
            return
        }
        let file = job.files[job.index]
        guard let url = URL(string: file.urlString) else {
            fail(item, message: "Download link galat hai. App update karke retry karo.")
            return
        }
        let stagedFile = stagedRoot(for: item).appendingPathComponent(file.relativePath)
        try? FileManager.default.createDirectory(
            at: stagedFile.deletingLastPathComponent(), withIntermediateDirectories: true)

        let task: URLSessionDownloadTask
        if useResumeData,
           let data = try? Data(contentsOf: resumeDataURL(for: item)), !data.isEmpty {
            task = session.downloadTask(withResumeData: data)
            try? FileManager.default.removeItem(at: resumeDataURL(for: item))
        } else {
            var request = URLRequest(url: url)
            request.setValue(Self.downloadUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            task = session.downloadTask(with: request)
        }
        tasks[item.id] = task
        itemIDByTaskID[task.taskIdentifier] = item.id
        var sample = samples[item.id] ?? TransferSample()
        sample.lastBytes = job.completedBytes
        sample.lastSampleBytes = job.completedBytes
        sample.lastProgressAt = Date()
        sample.lastSampleAt = Date()
        samples[item.id] = sample
        let totalBytes = job.files.reduce(Int64(0)) { $0 + $1.expectedBytes }
        let mirrorTotal = (file.mirrorURLStrings ?? []).count + 1
        let mirrorNow = (file.mirrorIndex ?? 0) + 1
        updateActivity(for: item,
                       progress: progressFraction(for: item, currentWritten: 0),
                       bytes: job.completedBytes, total: totalBytes,
                       stalled: false, pausedAfterStall: false,
                       retryAttempt: stallRetryCounts[item.id] ?? 0,
                       status: mirrorTotal > 1
                           ? "Downloading (mirror \(mirrorNow)/\(mirrorTotal))"
                           : "Downloading")
        bridge.registerStagingPath(stagedFile, forTaskID: task.taskIdentifier)
        job = jobs[item.id] ?? job
        saveJob(job, for: item)
        task.resume()
    }

    private func handleProgress(taskID: Int, written: Int64, expected: Int64) {
        guard let itemID = itemIDByTaskID[taskID],
              let item = catalog.first(where: { $0.id == itemID }) else { return }
        if expected > 0, var job = jobs[itemID], job.index < job.files.count,
           job.files[job.index].expectedBytes != expected {
            job.files[job.index].expectedBytes = expected
            jobs[itemID] = job
        }
        let fraction = progressFraction(for: item, currentWritten: written)
        let totalBytes = (jobs[itemID]?.files ?? [])
            .reduce(Int64(0)) { $0 + $1.expectedBytes }
        let doneBytes = (jobs[itemID]?.completedBytes ?? 0) + written
        let now = Date()
        var sample = samples[itemID] ?? TransferSample()
        if doneBytes > sample.lastBytes {
            sample.lastBytes = doneBytes
            sample.lastProgressAt = now
            // Sustained real progress earns a fresh stall-retry budget;
            // a few trickled bytes between stalls do not.
            if doneBytes - sample.bytesAtLastStall > 5_000_000,
               (stallRetryCounts[itemID] ?? 0) > 0 {
                stallRetryCounts[itemID] = 0
                sample.bytesAtLastStall = doneBytes
            }
        }
        let sampleInterval = now.timeIntervalSince(sample.lastSampleAt)
        if sampleInterval >= 0.5, doneBytes >= sample.lastSampleBytes {
            let instant = Double(doneBytes - sample.lastSampleBytes) / sampleInterval
            sample.speedBytesPerSecond = sample.speedBytesPerSecond <= 0
                ? instant
                : sample.speedBytesPerSecond * 0.7 + instant * 0.3
            sample.lastSampleAt = now
            sample.lastSampleBytes = doneBytes
        }
        // Throttle @Published churn to ~2/s: publishing on every
        // URLSession callback re-renders the HUD constantly (and was
        // part of why its view-local timer never fired).
        let shouldPublish = now.timeIntervalSince(sample.lastPublishedAt) >= 0.5
        if shouldPublish { sample.lastPublishedAt = now }
        samples[itemID] = sample
        guard shouldPublish else { return }
        states[itemID] = .downloading(progress: fraction)
        updateActivity(for: item, progress: fraction, bytes: doneBytes,
                       total: totalBytes, speed: sample.speedBytesPerSecond,
                       stalled: false,
                       retryAttempt: stallRetryCounts[itemID] ?? 0,
                       status: "Downloading")
        if let activity = downloadActivity[itemID] {
            statusLine = "\(item.name) download ho raha hai… \(activity.detailText)"
        }
    }

    private func progressFraction(for item: DownloadItem, currentWritten: Int64) -> Double {
        guard let job = jobs[item.id] else { return 0 }
        let total = job.files.reduce(Int64(0)) { $0 + $1.expectedBytes }
        let done = job.completedBytes + currentWritten
        guard total > 0 else { return 0 }
        return min(0.99, Double(done) / Double(total))
    }

    private func handleComplete(taskID: Int, statusCode: Int, error: Error?, resumeData: Data?) {
        guard let itemID = itemIDByTaskID[taskID],
              let item = catalog.first(where: { $0.id == itemID }) else { return }
        if pausingIDs.contains(itemID) { return }   // pause() owns this path
        if stallRestartIDs.contains(itemID) { return }  // watchdog owns it
        cleanupTask(for: item)

        if let error {
            let nsError = error as NSError
            // Source-side failures (timeout / cannot connect / DNS /
            // TLS) go to the next mirror. A local connectivity loss
            // keeps resume data and retries the same source instead —
            // burning mirrors while Wi-Fi is down helps nobody.
            let localOutage = nsError.code == NSURLErrorNotConnectedToInternet
                || nsError.code == NSURLErrorNetworkConnectionLost
                || nsError.code == NSURLErrorCancelled
            if !localOutage, tryAdvanceMirror(item, reason: "error") {
                return
            }
            if let resumeData, !resumeData.isEmpty {
                // Preserve progress and use the same bounded
                // retry/park policy as a stall instead of failing
                // outright or sitting frozen.
                try? FileManager.default.createDirectory(
                    at: workDir(for: item), withIntermediateDirectories: true)
                try? resumeData.write(to: resumeDataURL(for: item))
                if nsError.code == NSURLErrorCancelled {
                    states[itemID] = .paused
                    updateActivity(for: item, speed: 0, stalled: false,
                                   status: "Paused")
                    statusLine = "\(item.name) ruk gaya — Resume se aage badhao."
                } else {
                    states[itemID] = .downloading(
                        progress: downloadActivity[itemID]?.progress ?? 0)
                    handleStallRetryAfterError(item, error: error)
                }
                return
            }
            fail(item, message: Self.friendlyError(error))
            return
        }
        if statusCode >= 400 {
            // The staged file is an error page, not the real download.
            if let job = jobs[itemID], job.index < job.files.count {
                let staged = stagedRoot(for: item)
                    .appendingPathComponent(job.files[job.index].relativePath)
                try? FileManager.default.removeItem(at: staged)
            }
            if tryAdvanceMirror(item, reason: "HTTP \(statusCode)") {
                return
            }
            fail(item, message: "Server ne HTTP \(statusCode) diya, aur koi mirror bhi nahi bacha. Link badla hoga ya server busy hai — thodi der baad Retry karo. \(Self.blockingNote(for: item))")
            return
        }
        guard var job = jobs[itemID], job.index < job.files.count else { return }
        let staged = stagedRoot(for: item).appendingPathComponent(job.files[job.index].relativePath)
        let size = ((try? FileManager.default.attributesOfItem(atPath: staged.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            if tryAdvanceMirror(item, reason: "khaali download") { return }
            fail(item, message: "Download khaali aaya. Internet check karke Retry karo.")
            return
        }
        job.completedBytes += size
        job.index += 1
        jobs[itemID] = job
        saveJob(job, for: item)
        if job.index < job.files.count {
            states[itemID] = .downloading(progress: progressFraction(for: item, currentWritten: 0))
            startCurrentFile(for: item)
        } else {
            finalize(item)
        }
    }

    /// Transient failure with resume data: same backoff budget as a
    /// stall, then park paused. The task is already cleaned up here.
    private func handleStallRetryAfterError(_ item: DownloadItem, error: Error) {
        let attempt = (stallRetryCounts[item.id] ?? 0) + 1
        guard attempt <= Self.maxStallRetries else {
            parkAfterStalls(item)
            return
        }
        stallRetryCounts[item.id] = attempt
        let backoff = Self.stallBackoffSeconds[
            min(attempt - 1, Self.stallBackoffSeconds.count - 1)]
        updateActivity(for: item, speed: 0, stalled: true, retryAttempt: attempt,
                       status: "Connection gaya — \(Int(backoff))s me auto-retry")
        statusLine = "\(item.name): \(Self.friendlyError(error)) \(Int(backoff))s me auto-retry \(attempt)/\(Self.maxStallRetries) hoga."
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.retryWorkItems[item.id] = nil
                if case .downloading = self.states[item.id] ?? .notDownloaded {
                    self.resume(item, isStallRetry: true)
                }
            }
        }
        retryWorkItems[item.id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + backoff, execute: work)
    }

    private func cleanupTask(for item: DownloadItem) {
        if let task = tasks[item.id] {
            itemIDByTaskID[task.taskIdentifier] = nil
            bridge.unregisterStagingPath(forTaskID: task.taskIdentifier)
        }
        tasks[item.id] = nil
    }

    private func fail(_ item: DownloadItem, message: String) {
        retryWorkItems[item.id]?.cancel()
        retryWorkItems[item.id] = nil
        downloadActivity[item.id] = nil
        samples[item.id] = nil
        states[item.id] = .failed(message)
        statusLine = "\(item.name): \(message)"
        AuditLog.append("SetupCentre failed \(item.id): \(message)")
    }

    static func friendlyError(_ error: Error) -> String {
        let nsError = error as NSError
        switch nsError.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
            return "Internet connection gaya. Wi-Fi check karo, phir Resume/Retry dabao — download wahin se aage badhega jahan ruka tha."
        case NSURLErrorTimedOut:
            return "Server slow hai, time out ho gaya. Thodi der baad Retry karo."
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return "Server nahi mila (DNS). Internet ya VPN check karke Retry karo."
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted:
            return "Secure connection fail hua. Public Wi-Fi par ho toh dusra network try karo."
        case NSURLErrorCancelled:
            return "Download cancel ho gaya. Retry dabao jab ready ho."
        default:
            return "Download fail: \(error.localizedDescription) Retry kar sakte ho."
        }
    }

    // MARK: Finalize: unpack, fingerprint, ask before installing

    private func finalize(_ item: DownloadItem) {
        downloadActivity[item.id] = nil
        samples[item.id] = nil
        clearStallState(for: item, resetRetries: true)
        states[item.id] = .verifying
        statusLine = "\(item.name) download ho gaya — verify ho raha hai…"
        let staged = stagedRoot(for: item)
        Task { @MainActor in
            do {
                // Unpack archives (ffmpeg zip) into the staged root.
                if let job = self.jobs[item.id],
                   let archive = job.files.first(where: { Self.isArchiveName($0.relativePath) }) {
                    let archiveURL = staged.appendingPathComponent(archive.relativePath)
                    let extractDir = staged.appendingPathComponent("_extracted", isDirectory: true)
                    try await Self.extractArchive(at: archiveURL, to: extractDir)
                    try self.normalizeExtractedTool(item: item, extractDir: extractDir, staged: staged)
                    try? FileManager.default.removeItem(at: staged.appendingPathComponent("_archive"))
                    try? FileManager.default.removeItem(at: extractDir)
                }
                self.normalizeLooseToolBinary(item: item, staged: staged)
                // CLI tools must actually RUN on this Mac before they
                // count as installed (wrong-arch/corrupt mirror builds
                // are rejected here and the next mirror is tried).
                var verifiedTool = false
                if ["ffmpeg", "blueutil", "llama-cpp-server"].contains(item.id) {
                    verifiedTool = await Self.verifyToolRuns(item: item, staged: staged)
                    if !verifiedTool {
                        if self.tryAdvanceMirror(item, reason: "verify fail") {
                            return
                        }
                        try? FileManager.default.removeItem(at: self.workDir(for: item))
                        self.fail(item, message: item.id == "ffmpeg"
                            ? "Downloaded ffmpeg is Mac par chala nahi (galat architecture ya corrupt), aur mirror bhi nahi bacha. Installed nahi mana gaya — native AVFoundation analysis phir bhi chalega. Retry karo, ya 'brew install ffmpeg' kar do."
                            : (item.id == "llama-cpp-server"
                               ? "Downloaded llama-server is Mac par chala nahi. Retry karo, ya Terminal me 'brew install llama.cpp' chala do."
                               : "Downloaded blueutil is Mac par chala nahi, aur mirror bhi nahi bacha. Installed nahi mana gaya. Retry karo, ya Terminal me 'brew install blueutil' chala do."))
                        return
                    }
                    AuditLog.append("SetupCentre verify-run OK \(item.id)")
                }
                // Fingerprint everything that would be installed.
                let fingerprint = try await Self.sha256OfTree(at: staged)
                self.fingerprints[item.id] = fingerprint

                if let known = item.checksumSHA256?.lowercased(), known != fingerprint {
                    try? FileManager.default.removeItem(at: self.workDir(for: item))
                    self.fail(item, message: "Checksum match nahi hua — file corrupt ya badli hui hai. Kuch install nahi kiya. Retry karo.")
                    return
                }
                // A verify-run tool may legitimately differ from the
                // last fingerprint (different mirror/version bytes);
                // the run check above is its gate, and the new
                // fingerprint is stored on install.
                if !verifiedTool,
                   let trusted = Self.storedFingerprint(for: item.id), trusted != fingerprint {
                    try? FileManager.default.removeItem(at: self.workDir(for: item))
                    self.fail(item, message: "Pehle download se fingerprint alag hai — suraksha ke liye rok diya. Agar tumne jaanbujhkar naya version manga hai toh item Remove karke phir download karo.")
                    return
                }
                try fingerprint.write(to: self.readyMarkerURL(for: item),
                                      atomically: true, encoding: .utf8)
                self.jobs[item.id] = nil
                try? FileManager.default.removeItem(at: self.jobManifestURL(for: item))
                self.states[item.id] = .verifying
                if self.autoDownloadEnabled {
                    // Standing permission: fingerprint already verified
                    // above (known checksum + trust-on-first-use), so
                    // install without a per-item approval tap.
                    self.statusLine = "\(item.name) verify ho gaya — auto-install ho raha hai."
                    self.pendingQueue.append(item)
                    self.advancePendingQueue()
                    if self.pendingConfirmation?.id == item.id {
                        self.confirmPendingInstall()
                    }
                } else {
                    self.statusLine = "\(item.name) ready hai. Fingerprint check karke Confirm install dabao — bina tumhari haan ke kuch install nahi hoga."
                    if !self.pendingQueue.contains(where: { $0.id == item.id }),
                       self.pendingConfirmation?.id != item.id {
                        self.pendingQueue.append(item)
                    }
                    self.advancePendingQueue()
                }
            } catch {
                // Corrupt archive from one mirror -> next mirror.
                if self.tryAdvanceMirror(item, reason: "unpack fail") {
                    return
                }
                self.fail(item, message: "Verify/unpack fail: \(error.localizedDescription) Retry karo. \(Self.blockingNote(for: item))")
            }
        }
    }

    /// A raw (non-archive) tool download may land under its release
    /// asset name; rename a lone staged file to the expected binary
    /// name (e.g. "blueutil").
    private func normalizeLooseToolBinary(item: DownloadItem, staged: URL) {
        guard item.kind == "tool", let dest = installedURL(for: item) else { return }
        let fm = FileManager.default
        let wanted = staged.appendingPathComponent(dest.lastPathComponent)
        if fm.fileExists(atPath: wanted.path) { return }
        let entries = (try? fm.contentsOfDirectory(
            at: staged, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        let files = entries.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        }
        if files.count == 1 {
            try? fm.moveItem(at: files[0], to: wanted)
        }
    }

    /// Verify-run gate for ffmpeg/blueutil: size sanity, chmod +x in
    /// staging, then run ONLY fixed harmless arguments with a timeout
    /// (ffmpeg -version; blueutil --help/--version). No shell.
    private static func verifyToolRuns(item: DownloadItem, staged: URL) async -> Bool {
        let binary = staged.appendingPathComponent(
            item.id == "llama-cpp-server" ? "llama-server" : item.id)
        let fm = FileManager.default
        guard let size = (try? fm.attributesOfItem(atPath: binary.path))?[.size] as? NSNumber
        else { return false }
        if item.id == "ffmpeg", size.int64Value < 5_000_000 { return false }
        if item.id == "blueutil",
           size.int64Value < 20_000 || size.int64Value > 20_000_000 { return false }
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        if item.id == "llama-cpp-server" {
            if size.int64Value < 100_000 { return false }
            for arguments in [["--version"], ["--help"]] {
                if let result = await runCapture(tool: binary.path,
                                                 arguments: arguments, timeout: 10),
                   result.output.lowercased().contains("llama")
                    || result.output.lowercased().contains("usage") {
                    return true
                }
            }
            return false
        }
        if item.id == "ffmpeg" {
            guard let result = await runCapture(tool: binary.path,
                                                arguments: ["-version"], timeout: 15)
            else { return false }
            return result.status == 0
                && result.output.lowercased().contains("ffmpeg version")
        }
        for arguments in [["--help"], ["--version"], ["-h"]] {
            guard let result = await runCapture(tool: binary.path,
                                                arguments: arguments, timeout: 10)
            else { continue }
            let text = result.output.lowercased()
            if text.contains("blueutil") || text.contains("usage")
                || text.contains("power") {
                return true
            }
        }
        return false
    }

    /// Runs a tool with fixed arguments, output to a temp file (no
    /// pipe deadlock), hard timeout. Nil = could not launch at all
    /// (e.g. x86_64 binary with no Rosetta) or timed out.
    private static func runCapture(tool: String, arguments: [String],
                                   timeout: TimeInterval) async
        -> (status: Int32, output: String)? {
        await withCheckedContinuation { (continuation: CheckedContinuation<(status: Int32, output: String)?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("jarvis-verify-\(UUID().uuidString).log")
                FileManager.default.createFile(atPath: tmp.path, contents: nil)
                guard let handle = try? FileHandle(forWritingTo: tmp) else {
                    continuation.resume(returning: nil)
                    return
                }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                process.standardOutput = handle
                process.standardError = handle
                process.standardInput = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    try? handle.close()
                    try? FileManager.default.removeItem(at: tmp)
                    continuation.resume(returning: nil)
                    return
                }
                let deadline = Date().addingTimeInterval(timeout)
                while process.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if process.isRunning {
                    process.terminate()
                    Thread.sleep(forTimeInterval: 0.5)
                    if process.isRunning {
                        kill(process.processIdentifier, SIGKILL)
                    }
                    process.waitUntilExit()
                    try? handle.close()
                    try? FileManager.default.removeItem(at: tmp)
                    continuation.resume(returning: nil)
                    return
                }
                process.waitUntilExit()
                try? handle.close()
                let output = (try? String(contentsOf: tmp, encoding: .utf8)) ?? ""
                try? FileManager.default.removeItem(at: tmp)
                continuation.resume(returning: (process.terminationStatus, output))
            }
        }
    }

    /// After unzipping a tool archive, keep only the expected binary
    /// (e.g. "ffmpeg") at the staged root, whatever folder the zip used.
    private func normalizeExtractedTool(item: DownloadItem, extractDir: URL, staged: URL) throws {
        guard let dest = installedURL(for: item) else { return }
        // llama.cpp archive: llama-server needs its sibling dylibs.
        // Keep the whole extracted tree (flatten one wrapper folder).
        if item.id == "llama-cpp-server" {
            let fm = FileManager.default
            var root = extractDir
            let entries = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            if entries.count == 1,
               (try? entries[0].resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                root = entries[0]
            }
            // Archive may nest binaries under build/bin.
            if !fm.fileExists(atPath: root.appendingPathComponent("llama-server").path),
               let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil) {
                for case let file as URL in enumerator
                where file.lastPathComponent == "llama-server" {
                    root = file.deletingLastPathComponent()
                    break
                }
            }
            guard fm.fileExists(atPath: root.appendingPathComponent("llama-server").path) else {
                throw NSError(domain: "JarvisSetup", code: 6,
                              userInfo: [NSLocalizedDescriptionKey: "Archive ke andar 'llama-server' nahi mila."])
            }
            for entry in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                let target = staged.appendingPathComponent(entry.lastPathComponent)
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.copyItem(at: entry, to: target)
            }
            return
        }
        let wanted = dest.lastPathComponent
        let fm = FileManager.default
        var found: URL?
        if let enumerator = fm.enumerator(at: extractDir, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let file as URL in enumerator
            where file.lastPathComponent == wanted
                && (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                found = file
                break
            }
        }
        guard let binary = found else {
            throw NSError(domain: "JarvisSetup", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Archive ke andar '\(wanted)' nahi mila."])
        }
        let target = staged.appendingPathComponent(wanted)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.copyItem(at: binary, to: target)
    }

    private static func extractArchive(at archive: URL, to destination: URL) async throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let name = archive.lastPathComponent.lowercased()
        let tool: String
        let arguments: [String]
        if name.hasSuffix(".zip") {
            tool = "/usr/bin/ditto"
            arguments = ["-x", "-k", archive.path, destination.path]
        } else {
            // bsdtar auto-detects gzip/bzip2/xz from the file itself.
            tool = "/usr/bin/tar"
            arguments = ["-xf", archive.path, "-C", destination.path]
        }
        try await runProcess(tool: tool, arguments: arguments)
    }

    /// Runs a fixed system unpacker (/usr/bin/ditto or /usr/bin/tar) with
    /// fixed arguments. This never runs downloaded code.
    private static func runProcess(tool: String, arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                do {
                    try process.run()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: NSError(
                            domain: "JarvisSetup", code: Int(process.terminationStatus),
                            userInfo: [NSLocalizedDescriptionKey: "Archive khul nahi paya (code \(process.terminationStatus)). File corrupt ho sakti hai — Retry karo."]))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// SHA-256 over every staged file (relative path + bytes, sorted),
    /// streamed in chunks so a 626 MB model never loads into memory.
    private static func sha256OfTree(at root: URL) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let fm = FileManager.default
                    var files: [URL] = []
                    if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) {
                        for case let file as URL in enumerator {
                            if (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                                files.append(file)
                            }
                        }
                    }
                    files.sort { $0.path < $1.path }
                    var hasher = SHA256()
                    for file in files {
                        // Single-file items hash as the plain file SHA-256
                        // (so an official checksum can be compared
                        // directly); multi-file items also mix in each
                        // relative path so file swaps are detected.
                        if files.count > 1 {
                            let relative = String(file.path.dropFirst(root.path.count))
                            hasher.update(data: Data(relative.utf8))
                        }
                        let handle = try FileHandle(forReadingFrom: file)
                        while true {
                            let chunk = handle.readData(ofLength: 1 << 20)
                            if chunk.isEmpty { break }
                            hasher.update(data: chunk)
                        }
                        try? handle.close()
                    }
                    let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                    continuation.resume(returning: hex)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: Trust-on-first-use fingerprint store

    private static let fingerprintKey = "JarvisDownloadFingerprints.v1"

    private static func storedFingerprint(for itemID: String) -> String? {
        let dict = UserDefaults.standard.dictionary(forKey: fingerprintKey) as? [String: String]
        return dict?[itemID]
    }

    private static func storeFingerprint(_ fingerprint: String, for itemID: String) {
        var dict = (UserDefaults.standard.dictionary(forKey: fingerprintKey) as? [String: String]) ?? [:]
        dict[itemID] = fingerprint
        UserDefaults.standard.set(dict, forKey: fingerprintKey)
    }

    // MARK: Job manifest persistence (survives app restart mid-download)

    private func saveJob(_ job: Job, for item: DownloadItem) {
        try? FileManager.default.createDirectory(at: workDir(for: item), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(job) {
            try? data.write(to: jobManifestURL(for: item))
        }
    }

    private func loadJob(for item: DownloadItem) -> Job? {
        guard let data = try? Data(contentsOf: jobManifestURL(for: item)),
              let job = try? JSONDecoder().decode(Job.self, from: data) else { return nil }
        jobs[item.id] = job
        return job
    }
}

// MARK: - URLSession delegate bridge
//
// DownloadManager is @MainActor; URLSession calls its delegate on a
// background queue. This bridge does the one thing that must happen
// synchronously on that queue — moving the finished temp file to its
// staged home before URLSession deletes it — and forwards everything
// else to the manager on the main actor.

final class DownloadBridge: NSObject, URLSessionDownloadDelegate {
    var onProgress: ((Int, Int64, Int64) -> Void)?
    var onComplete: ((Int, Int, Error?, Data?) -> Void)?

    private let lock = NSLock()
    private var stagingPaths: [Int: URL] = [:]

    func registerStagingPath(_ url: URL, forTaskID taskID: Int) {
        lock.lock(); stagingPaths[taskID] = url; lock.unlock()
    }
    func unregisterStagingPath(forTaskID taskID: Int) {
        lock.lock(); stagingPaths[taskID] = nil; lock.unlock()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress?(downloadTask.taskIdentifier, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        lock.lock()
        let staging = stagingPaths[downloadTask.taskIdentifier]
        lock.unlock()
        guard let staging else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: staging.deletingLastPathComponent(),
                                withIntermediateDirectories: true)
        try? fm.removeItem(at: staging)
        do {
            try fm.moveItem(at: location, to: staging)
        } catch {
            try? fm.copyItem(at: location, to: staging)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        var resumeData: Data?
        if let nsError = error as NSError? {
            resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        }
        onComplete?(task.taskIdentifier, status, error, resumeData)
    }
}

// MARK: - Setup Centre UI (HUD style: dark, holographic cyan)

struct SetupCentreView: View {
    @ObservedObject var manager: DownloadManager
    @State private var permissionTick: Int = 0

    init(manager: DownloadManager) {
        self.manager = manager
    }

    private let cyan = Color(red: 0.20, green: 0.85, blue: 1.00)
    private let deepBlue = Color(red: 0.05, green: 0.45, blue: 0.85)
    private let background = Color(red: 0.01, green: 0.05, blue: 0.10)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let note = manager.stallNote {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "pause.circle.fill")
                            .foregroundStyle(.orange)
                        Text(note)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.white.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Samajh gaya") { manager.acknowledgeStallNote() }
                            .buttonStyle(HUDButtonStyle(cyan: cyan))
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10)
                        .fill(Color.orange.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.orange.opacity(0.5), lineWidth: 1))
                }
                permissionsRow
                // Downloads clearly separated (v0.8.0 premium layout)
                downloadSection("⬇  DOWNLOADS — AUTO",
                                items: manager.catalog.filter {
                                    $0.kind != "guide" && !$0.manualOnly })
                downloadSection("⚠  HEAVY MODELS — MANUAL ONLY, KABHI AUTO NAHI",
                                items: manager.catalog.filter { $0.manualOnly })
                downloadSection("📖  GUIDES — EK BAAR KE STEPS",
                                items: manager.catalog.filter { $0.kind == "guide" })
                footer
            }
            .padding(20)
        }
        .background(background)
        .foregroundStyle(.white)
        .onAppear { manager.refreshStates(); permissionTick += 1 }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
            // Fresh permission re-read when Jay returns from Settings.
            permissionTick += 1
            manager.refreshStates()
        }
        .alert(item: $manager.pendingConfirmation) { item in
            Alert(
                title: Text("\(item.name) install karein?"),
                message: Text(confirmationMessage(for: item)),
                primaryButton: .default(Text("Confirm install")) {
                    manager.confirmPendingInstall()
                },
                secondaryButton: .destructive(Text("Discard")) {
                    manager.discardPendingInstall()
                }
            )
        }
    }

    private func confirmationMessage(for item: DownloadItem) -> String {
        let fingerprint = manager.fingerprints[item.id] ?? "—"
        if item.checksumSHA256 != nil {
            return "Checksum official value se match ho gaya.\nSHA-256: \(fingerprint)\n\nInstall karne par file Jarvis ke folder me jayegi. CLI tools sirf '-version'/'--help' se verify-run hote hain, aur kuch automatically run nahi hota."
        }
        return "Is item ka official checksum published nahi hai, isliye ye verify-on-first-download (trust-on-first-use) hai.\nSHA-256 fingerprint: \(fingerprint)\n\nCLI tools (ffmpeg/blueutil) install se pehle sirf '-version'/'--help' chala kar verify hote hain ki is Mac par chalte hain; uske alawa kuch automatically run nahi hota."
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SETUP CENTRE")
                .font(.system(size: 22, weight: .bold, design: .monospaced))
                .foregroundStyle(cyan)
            Text("Jarvis ke extra parts — voice, wake word, video engine. Jo chahiye, yahin se download karo. Sab free hai, sab tumhare Mac par rahega.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.85))
            Text(manager.statusLine)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(cyan.opacity(0.9))
            HStack(spacing: 12) {
                Button("Download required items") { downloadRequired() }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
                Button("Refresh") { manager.refreshStates() }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
                Spacer()
                Text(String(format: "Installed: %.0f MB", manager.totalInstalledMB()))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
    }

    @ViewBuilder
    private func downloadSection(_ title: String,
                                 items: [DownloadItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .tracking(1.5)
                        .foregroundStyle(cyan)
                    Rectangle().fill(cyan.opacity(0.35))
                        .frame(height: 1)
                }
                ForEach(items) { item in row(for: item) }
            }
        }
    }

    private func downloadRequired() {
        for item in manager.catalog where item.required {
            switch manager.states[item.id] ?? .notDownloaded {
            case .installed, .downloading, .verifying:
                continue
            case .paused:
                manager.resume(item)
            default:
                manager.download(item)
            }
        }
    }

    private var permissionsRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(cyan)
                Text("Permissions reminder")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Open Accessibility settings") {
                    PermissionsHelper.openSettings(PermissionsHelper.accessibilitySettingsURL)
                }
                .buttonStyle(HUDButtonStyle(cyan: cyan))
            }
            Text(PermissionsHelper.summary())
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.8))
            Text("Microphone + Speech Recognition bina awaaz nahi chalegi. Accessibility dictation aur app control ke liye hai. ✓ = mil gaya, ✗ = nahi mila, ? = abhi pata nahi.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.75))
            // v0.9.9: fresh CGPreflightScreenCaptureAccess re-read
            // (permissionTick forces redraw on appear/app-active).
            // Granted = green line, NO false reminder.
            if PermissionsHelper.screenRecordingGranted() {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(cyan)
                    Text("Screen Recording mil gayi hai ✓ — 'ye wala' context kaam karega.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.9))
                    Spacer()
                }
                .id(permissionTick)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.inset.filled.and.person.filled")
                        .foregroundStyle(.orange)
                    Text("Screen Recording abhi nahi mili hai — iske bina Jarvis screen par khuli video/photo ko 'ye wala' bolne par dekh nahi payega. Settings me on karne ke baad Jarvis ek baar restart karna pad sakta hai (macOS rule). Jarvis screen record karke kahin bhejta nahi.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Button("Screen Recording settings kholo") {
                        PermissionsHelper.openSettings(
                            PermissionsHelper.screenRecordingSettingsURL)
                    }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
                }
                .id(permissionTick)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(deepBlue.opacity(0.15)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(cyan.opacity(0.45), lineWidth: 1))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Download ke baad sab offline chalta hai — internet sirf download ke time chahiye. Sizes estimates hain, asal size thoda alag ho sakta hai.")
            Text("Suraksha: ffmpeg/blueutil sirf '-version'/'--help' se verify-run hote hain ki is Mac par chalte hain — uske alawa koi download automatically run nahi hota. Remove dabane se Jarvis ki copy aur storage saaf (Homebrew/PATH wali copy Jarvis delete nahi karta).")
        }
        .font(.system(size: 12))
        .foregroundStyle(.white.opacity(0.75))
    }

    // MARK: One catalog row

    @ViewBuilder
    private func row(for item: DownloadItem) -> some View {
        let state = manager.states[item.id] ?? .notDownloaded
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: iconName(for: state))
                    .font(.system(size: 18))
                    .foregroundStyle(iconColor(for: state))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(item.name)
                            .font(.system(size: 15, weight: .semibold))
                        Text(item.required ? "REQUIRED"
                             : (item.id == "ffmpeg" ? "OPTIONAL · AUTO" : "OPTIONAL"))
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill((item.required ? cyan : deepBlue).opacity(0.25)))
                            .foregroundStyle(cyan)
                        Text(item.kind.uppercased())
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    Text(item.purpose)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.88))
                    Text(sizeText(for: item) + "  ·  " + item.licence)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                    if let guide = item.guideText {
                        Text(guide)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    stateText(for: item, state: state)
                }
                Spacer()
            }
            if case .downloading(let progress) = state {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(cyan)
            }
            buttons(for: item, state: state)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(LinearGradient(
            colors: [Color.white.opacity(0.07), deepBlue.opacity(0.10)],
            startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .stroke(cyan.opacity(0.45), lineWidth: 1.2))
        .shadow(color: cyan.opacity(0.12), radius: 8)
    }

    private func sizeText(for item: DownloadItem) -> String {
        if item.sizeEstimateMB <= 0 { return "Size: System Settings me dikhega" }
        if item.sizeEstimateMB >= 100 {
            return String(format: "Size: ~%.0f MB (estimate)", item.sizeEstimateMB)
        }
        return String(format: "Size: ~%.0f MB (estimate)", item.sizeEstimateMB)
    }

    @ViewBuilder
    private func stateText(for item: DownloadItem, state: DownloadState) -> some View {
        switch state {
        case .installed:
            if let path = manager.installedToolPath(for: item) {
                Text("Installed ✓ — \(path) (offline ready hai, dobara download nahi hoga).")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(cyan)
            } else {
                Text("Installed ✓ — offline ready hai.")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(cyan)
            }
        case .downloading(let progress):
            if let activity = manager.downloadActivity[item.id] {
                Text("Downloading… \(activity.detailText)")
                    .font(.system(size: 12))
                    .foregroundStyle(activity.isStalled ? .orange : cyan)
            } else {
                Text("Downloading… \(Int(progress * 100))% — connection gaya toh Resume se aage badhega.")
                    .font(.system(size: 12)).foregroundStyle(cyan)
            }
        case .paused:
            if let activity = manager.downloadActivity[item.id],
               activity.isPausedAfterStall {
                Text(activity.detailText)
                    .font(.system(size: 12)).foregroundStyle(.orange)
            } else {
                Text("Paused — Resume dabao, wahin se aage badhega.")
                    .font(.system(size: 12)).foregroundStyle(.orange)
            }
        case .verifying:
            Text("Download ho gaya, verify ho raha hai — fingerprint confirm karna padega.")
                .font(.system(size: 12)).foregroundStyle(cyan)
        case .failed(let message):
            Text(message)
                .font(.system(size: 12)).foregroundStyle(.red.opacity(0.9))
        case .guideOnly:
            Text("Guide item — app download nahi kar sakta, steps upar diye hain.")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
        case .notDownloaded:
            Text(item.required
                 ? "Abhi download nahi hua — ye required hai, Jarvis auto-download karega."
                 : (item.id == "ffmpeg"
                    ? "Abhi download nahi hua — optional hai, Jarvis auto try karega; bina iske native analysis chalega, kuch block nahi hoga."
                    : "Abhi download nahi hua."))
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
        }
    }

    @ViewBuilder
    private func buttons(for item: DownloadItem, state: DownloadState) -> some View {
        HStack(spacing: 10) {
            if item.id == "daniel-voice" {
                Button("Open Spoken Content settings") { openSpokenContentSettings() }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
            }
            if item.id == "blueutil", state != .installed {
                if let brew = DownloadManager.brewPath() {
                    Button("Copy: brew install blueutil (Homebrew mil gaya)") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("\(brew) install blueutil", forType: .string)
                        manager.statusLine = "Copy ho gaya — Terminal me paste karke Enter dabao. Full path use kiya hai taaki 'command not found' na aaye. Phir Refresh dabao."
                    }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
                }
                Button("1. Copy Homebrew install command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        "/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\"",
                        forType: .string)
                    manager.statusLine = "Homebrew command copy ho gaya — Terminal me paste karke Enter dabao (sirf agar Homebrew pehle se nahi hai)."
                }
                .buttonStyle(HUDButtonStyle(cyan: cyan))
                Button("2. Copy: brew PATH setup + install blueutil") {
                    NSPasteboard.general.clearContents()
                    // 'command not found' fix: Apple Silicon brew lives
                    // in /opt/homebrew/bin, not on PATH until shellenv.
                    NSPasteboard.general.setString(
                        "eval \"$(/opt/homebrew/bin/brew shellenv)\" && brew install blueutil",
                        forType: .string)
                    manager.statusLine = "Copy ho gaya — Homebrew install ke BAAD Terminal me paste karke Enter dabao. Ye PATH bhi fix karega ('command not found' wala issue). Phir Refresh dabao."
                }
                .buttonStyle(HUDButtonStyle(cyan: cyan))
            }
            if item.manualOnly, state == .notDownloaded {
                Text("⚠ Heavy optional — auto-download kabhi nahi hoga. Sirf tumhare Download tap par aayega.")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
            }
            switch state {
            case .notDownloaded where item.kind != "guide":
                Button("Download") { manager.download(item) }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
            case .downloading:
                Button("Pause") { manager.pause(item) }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
            case .paused:
                Button("Resume") { manager.resume(item) }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
                Button("Remove") { manager.remove(item) }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
            case .failed:
                Button("Retry") { manager.download(item) }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
                Button("Remove") { manager.remove(item) }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
            case .installed where item.kind != "guide":
                Button("Remove") { manager.remove(item) }
                    .buttonStyle(HUDButtonStyle(cyan: cyan))
            case .verifying:
                Button("Confirm / Discard…") {
                    if manager.pendingConfirmation == nil {
                        manager.pendingConfirmation = item
                    }
                }
                .buttonStyle(HUDButtonStyle(cyan: cyan))
            default:
                EmptyView()
            }
            Spacer()
        }
    }

    private func openSpokenContentSettings() {
        // Spoken Content pane (Daniel voice download lives there).
        // Try the modern anchor first, fall back to Accessibility root.
        let candidates = [
            "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent",
            "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent",
            "x-apple.systempreferences:com.apple.Accessibility-Settings.extension"
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) {
                manager.statusLine = "System Settings khul gaya — Spoken Content → System Voice → Manage Voices → English (UK) → Daniel download karo."
                return
            }
        }
        manager.statusLine = "System Settings khud kholo: Accessibility → Spoken Content → System Voice → Manage Voices → Daniel."
    }

    private func iconName(for state: DownloadState) -> String {
        switch state {
        case .installed: return "checkmark.circle.fill"
        case .downloading: return "arrow.down.circle"
        case .paused: return "pause.circle"
        case .verifying: return "shield.lefthalf.filled"
        case .failed: return "exclamationmark.triangle.fill"
        case .guideOnly: return "book.circle"
        case .notDownloaded: return "circle.dashed"
        }
    }

    private func iconColor(for state: DownloadState) -> Color {
        switch state {
        case .installed, .downloading, .verifying: return cyan
        case .paused: return .orange
        case .failed: return .red
        case .guideOnly, .notDownloaded: return .white.opacity(0.55)
        }
    }
}

private struct HUDButtonStyle: ButtonStyle {
    let cyan: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(cyan.opacity(configuration.isPressed ? 0.35 : 0.16)))
            .overlay(Capsule().stroke(cyan.opacity(0.7), lineWidth: 1))
            .foregroundStyle(.white)
    }
}

// MARK: - First-run wrapper

struct FirstRunSetupView: View {
    private let onDone: () -> Void
    @ObservedObject private var manager: DownloadManager

    init(onDone: @escaping () -> Void) {
        self.onDone = onDone
        self.manager = DownloadManager.shared
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Welcome, sir. Main Jarvis hoon.")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                Text("Pehle kuch cheezein download kar lete hain taaki main awaaz sun sakoon, bol sakoon, aur tumhare edits ka plan bana kar editor app me khol sakoon. Sab free hai, sab isi Mac par rahega, aur download ke baad internet ki zaroorat nahi. Jo abhi nahi chahiye, woh baad me Setup Centre se kabhi bhi le sakte ho.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.88))
                if requiredMissing {
                    Text("Note: REQUIRED item abhi baki hai — bina uske kuch features nahi chalenge. Phir bhi Continue kar sakte ho, baad me download kar lena.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.orange)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(red: 0.01, green: 0.05, blue: 0.10))

            SetupCentreView(manager: manager)

            HStack {
                Text("Baad me bhi: Jarvis Settings → Setup Centre")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer()
                Button("Continue") { onDone() }
                    .buttonStyle(HUDButtonStyle(cyan: Color(red: 0.20, green: 0.85, blue: 1.00)))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
            .background(Color(red: 0.01, green: 0.05, blue: 0.10))
        }
        .frame(minWidth: 640, minHeight: 560)
    }

    private var requiredMissing: Bool {
        manager.catalog.contains {
            $0.required && manager.states[$0.id] != .installed
        }
    }
}
