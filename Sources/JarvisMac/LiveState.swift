// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import SwiftUI
import AppKit
import Combine
import EventKit
import IOKit.ps
import UserNotifications

// MARK: - LiveState (v0.5.0)
//
// Central, always-fresh state for the HUD. No manual refresh: call
// `LiveState.shared.start()` once at launch (idempotent) and bind views
// with `@ObservedObject var live = LiveState.shared`. `stop()` tears down
// every timer, observer and folder watcher.
//
// INTEGRATOR API (all @MainActor, all @Published unless noted):
//   Clock      now, clockText ("3:16:03 PM"), dateText ("Wed, 23 Dec"),
//              tickCount — all @Published, republished every second.
//              NOTE FOR HUDView: the HUD must @ObservedObject
//              LiveState.shared (or use TimelineView(.periodic)) to see
//              this. A Timer.publish stored as a `let` inside the View
//              struct is recreated on every body evaluation, so frequent
//              republishes from other stores keep resetting its countdown
//              and the displayed clock freezes (v0.5.4 recording: HUD
//              stuck at 3:16:03 for 83s while the menu bar advanced).
//              LiveState's timer lives on this class, not in a view, so
//              it cannot be reset by view recreation.
//   Battery    battery: BatteryInfo (IOKit power sources, 60s)
//   Storage    storage: StorageInfo (HealthModule.storage(), 60s)
//   System     cpuPercent, memoryPercent, memoryUsedGB, memoryTotalGB (5s,
//              Mach host statistics; cpu is a delta, first sample reads 0)
//   Downloads  downloadProgress: [String: Double] itemID -> 0...1, plus
//              activeDownloadCount / overallDownloadProgress. Mirrors
//              DownloadManager.shared.states automatically; other code may
//              also call reportDownload(id:progress:) / clearDownload(id:).
//   News       lastNewsRefresh, newsRefreshIntervalMinutes (persisted,
//              default 60), nextNewsRefresh, newsRefreshDue. LiveState does
//              NOT fetch news (Brain owns that): set onNewsRefreshDue and
//              call markNewsRefreshed() after a successful fetch.
//   Calendar   nextEvent: LiveCalendarEvent? (EventKit, 5 min + store-change
//              notifications). Read-only and permission-passive: it never
//              prompts; Workflow owns the permission request. Nil until
//              access is granted or when nothing is upcoming in 7 days.
//   Front app  frontAppName, frontAppBundleID (NSWorkspace activation).
//   Jobs       jobs: [LiveJob] sorted newest-first. Registry API:
//              beginJob(id:title:detail:), updateJob(id:progress:detail:),
//              finishJob(id:success:detail:), clearFinishedJobs().
//   Folders    folderActivity: [String: Date] label -> last change,
//              lastFolderEvent: String. Watches ~/Downloads and
//              Application Support/JarvisMac/{assets,scripts,sfx} via
//              DispatchSource; add more with watchFolder(_:label:).
//              Optional onFolderChange(label, url) hook, debounced 0.5s.
//   Alerts     pendingAlerts: [LiveAlert]; enqueueAlert(title:body:spoken:
//              push:), acknowledgeAlert(id:), clearAlerts(). Toggles
//              spokenAlertsEnabled / pushAlertsEnabled are persisted.
//              Spoken delivery is via the onSpokenAlert hook (VoiceEngine
//              owns TTS); push uses UNUserNotificationCenter and only
//              requests authorisation when Jay turns the toggle on via
//              setPushAlertsEnabled(true). Built-in alerts: battery <=20%
//              while discharging, free storage < 20 GB (once per crossing).
//   Freshness  lastUpdated: [String: Date] keyed by section ("battery",
//              "storage", "system", "calendar", "downloads", "news",
//              "frontApp", "folders"); ageText(for:) -> "12s ago" style.
//
// Everything is local; no network calls are made here.

struct LiveCalendarEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let location: String?
    let isAllDay: Bool
    var startsInText: String {
        let seconds = start.timeIntervalSinceNow
        if seconds <= 0 { return "now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "in \(max(1, minutes)) min" }
        let hours = minutes / 60
        if hours < 24 { return "in \(hours)h \(minutes % 60)m" }
        return "in \(hours / 24)d"
    }
}

struct LiveJob: Identifiable, Equatable {
    enum Status: String, Equatable {
        case running, succeeded, failed
    }
    let id: String
    var title: String
    var detail: String
    var progress: Double?          // nil = indeterminate
    var status: Status = .running
    var startedAt: Date = Date()
    var updatedAt: Date = Date()
}

struct LiveAlert: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let body: String
    let date: Date = Date()
    var spoken: Bool = false

    /// Text Jarvis speaks for this alert: the body sentence when present
    /// (callers write it as a spoken Hinglish line), else the title.
    var spokenText: String {
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedBody.isEmpty ? title : trimmedBody
    }
}

@MainActor
final class LiveState: ObservableObject {
    static let shared = LiveState()

    // MARK: Published state

    @Published private(set) var now: Date = Date()
    /// Stored (not computed) so every 1s tick is a real @Published change
    /// a bound view cannot miss.
    @Published private(set) var clockText: String = ""
    @Published private(set) var dateText: String = ""
    @Published private(set) var tickCount: Int = 0
    @Published private(set) var battery = BatteryInfo()
    @Published private(set) var storage = StorageInfo()
    @Published private(set) var cpuPercent: Double = 0
    @Published private(set) var memoryPercent: Double = 0
    @Published private(set) var memoryUsedGB: Double = 0
    @Published private(set) var memoryTotalGB: Double = 0
    @Published private(set) var downloadProgress: [String: Double] = [:]
    /// Speed / ETA / stall detail mirrored from DownloadManager, keyed by
    /// item id. HUD can show downloadSummaryText directly.
    @Published private(set) var downloadDetails: [String: DownloadActivity] = [:]
    @Published private(set) var lastNewsRefresh: Date?
    @Published private(set) var newsRefreshDue: Bool = false
    @Published private(set) var nextEvent: LiveCalendarEvent?
    @Published private(set) var frontAppName: String = ""
    @Published private(set) var frontAppBundleID: String = ""
    @Published private(set) var jobs: [LiveJob] = []
    @Published private(set) var folderActivity: [String: Date] = [:]
    @Published private(set) var lastFolderEvent: String = ""
    @Published private(set) var pendingAlerts: [LiveAlert] = []
    @Published private(set) var lastUpdated: [String: Date] = [:]
    @Published private(set) var isRunning: Bool = false

    @Published var newsRefreshIntervalMinutes: Int {
        didSet {
            let clamped = min(720, max(5, newsRefreshIntervalMinutes))
            if clamped != newsRefreshIntervalMinutes {
                // Assigning inside didSet does not re-fire observers, so
                // persist + evaluate the clamped value explicitly.
                newsRefreshIntervalMinutes = clamped
                UserDefaults.standard.set(clamped, forKey: Self.newsIntervalKey)
                evaluateNewsDue()
                return
            }
            UserDefaults.standard.set(clamped, forKey: Self.newsIntervalKey)
            evaluateNewsDue()
        }
    }
    @Published var spokenAlertsEnabled: Bool {
        didSet { UserDefaults.standard.set(spokenAlertsEnabled, forKey: Self.spokenKey) }
    }
    @Published private(set) var pushAlertsEnabled: Bool {
        didSet { UserDefaults.standard.set(pushAlertsEnabled, forKey: Self.pushKey) }
    }

    // MARK: Integrator hooks (set once at launch)

    var onNewsRefreshDue: (() -> Void)?
    var onFolderChange: ((_ label: String, _ url: URL) -> Void)?
    var onSpokenAlert: ((_ alert: LiveAlert) -> Void)?

    // MARK: Derived

    var activeDownloadCount: Int { downloadProgress.count }
    var stalledDownloadCount: Int {
        downloadDetails.values.filter { $0.isStalled }.count
    }
    var pausedDownloadCount: Int {
        downloadDetails.values.filter { $0.isPausedAfterStall }.count
    }
    /// One honest line for the HUD, e.g.
    /// "1 downloading · 8% · 120 KB/s · ETA 3m", or a paused-after-stall
    /// line that says the item is optional and resumable.
    var downloadSummaryText: String {
        if let paused = downloadDetails.values.sorted { $0.id < $1.id }.first(where: { $0.isPausedAfterStall }) {
            return "\(paused.name) paused at \(Int((paused.progress * 100).rounded()))% — optional, Resume in Setup Centre"
        }
        guard activeDownloadCount > 0 else { return "Sab ready hai" }
        let pct = Int(((overallDownloadProgress ?? 0) * 100).rounded())
        var text = "\(activeDownloadCount) downloading · \(pct)%"
        if let active = downloadDetails.values.sorted { $0.id < $1.id }.first(where: { !$0.isPausedAfterStall }) {
            if active.isStalled {
                text += " · stalled — auto-retry \(active.retryAttempt)/\(DownloadManager.maxStallRetries)"
            } else if active.speedBytesPerSecond > 0 {
                text += " · \(active.speedText)"
                if let eta = active.etaText { text += " · ETA \(eta)" }
            }
        }
        return text
    }
    var overallDownloadProgress: Double? {
        guard !downloadProgress.isEmpty else { return nil }
        return downloadProgress.values.reduce(0, +) / Double(downloadProgress.count)
    }
    var nextNewsRefresh: Date? {
        lastNewsRefresh?.addingTimeInterval(Double(newsRefreshIntervalMinutes) * 60)
    }
    var runningJobs: [LiveJob] { jobs.filter { $0.status == .running } }

    func ageText(for section: String) -> String {
        guard let date = lastUpdated[section] else { return "never" }
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 5 { return "just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        return "\(seconds / 3600)h ago"
    }

    // MARK: Private machinery

    private static let newsIntervalKey = "LiveState.newsIntervalMinutes.v1"
    private static let lastNewsKey = "LiveState.lastNewsRefresh.v1"
    private static let spokenKey = "LiveState.spokenAlertsEnabled.v1"
    private static let pushKey = "LiveState.pushAlertsEnabled.v1"

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm:ss a"
        f.timeZone = .autoupdatingCurrent
        f.calendar = .autoupdatingCurrent
        return f
    }()
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE, d MMM"
        f.timeZone = .autoupdatingCurrent
        f.calendar = .autoupdatingCurrent
        return f
    }()

    private var tickTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    private var folderSources: [String: DispatchSourceFileSystemObject] = [:]
    private var folderDebounce: [String: DispatchWorkItem] = [:]
    private let eventStore = EKEventStore()
    private var previousCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var lowBatteryAlerted = false
    private var lowStorageAlerted = false

    private init() {
        let defaults = UserDefaults.standard
        newsRefreshIntervalMinutes = defaults.object(forKey: Self.newsIntervalKey) as? Int ?? 60
        spokenAlertsEnabled = defaults.object(forKey: Self.spokenKey) as? Bool ?? true
        pushAlertsEnabled = defaults.object(forKey: Self.pushKey) as? Bool ?? false
        if let stamp = defaults.object(forKey: Self.lastNewsKey) as? Date {
            lastNewsRefresh = stamp
        }
        refreshClock()
    }

    // MARK: Lifecycle

    func start() {
        if isRunning {
            // Idempotent, but self-healing: if the tick timer somehow
            // died (invalidated, runloop torn down), restart it instead
            // of leaving a frozen clock behind a "running" flag.
            refreshClock()
            if tickTimer == nil || tickTimer?.isValid == false {
                scheduleTickTimer()
            }
            return
        }
        isRunning = true

        refreshClock()
        refreshSystem()
        refreshBattery()
        refreshStorage()
        refreshCalendar()
        refreshFrontApp()
        evaluateNewsDue()
        mirrorDownloads(DownloadManager.shared.states)
        downloadDetails = DownloadManager.shared.downloadActivity

        scheduleTickTimer()

        // Downloads: mirror the Setup Centre automatically. The 1s tick
        // also polls, so a missed Combine emission can never leave the
        // HUD showing a stale percentage.
        DownloadManager.shared.$states
            .sink { [weak self] states in Task { @MainActor in self?.mirrorDownloads(states) } }
            .store(in: &cancellables)
        DownloadManager.shared.$downloadActivity
            .sink { [weak self] activity in Task { @MainActor in self?.downloadDetails = activity } }
            .store(in: &cancellables)

        // Front app.
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        observers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication
                Task { @MainActor in self?.setFrontApp(app) }
            })
        // Wake / clock / timezone changes: refresh everything at once and
        // re-align the tick to the next wall-clock second.
        observers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshAllAndReschedule() }
            })
        for name in [NSNotification.Name.NSSystemClockDidChange,
                     NSNotification.Name.NSSystemTimeZoneDidChange] {
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.refreshAllAndReschedule() }
                })
        }

        // Calendar edits made in Calendar.app show up without waiting 5 min.
        observers.append(NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshCalendar() }
            })

        startDefaultFolderWatchers()
        AuditLog.append("LiveState started")
    }

    /// One retained Foundation Timer on the main runloop in .common
    /// modes, driving every cadence. Deliberately NOT Timer.publish:
    /// a Combine autoconnect publisher only runs while subscribed, and
    /// one stored in a SwiftUI view is recreated (and its countdown
    /// reset) on every body evaluation. This timer is owned by the
    /// singleton, added explicitly to .common so it keeps firing during
    /// menu tracking / scrolling / modal panels, aligned to the next
    /// wall-clock second, and publishes synchronously on the main actor.
    private func scheduleTickTimer() {
        tickTimer?.invalidate()
        let nowDate = Date()
        let nextSecond = Date(timeIntervalSince1970:
            floor(nowDate.timeIntervalSince1970) + 1)
        let timer = Timer(fire: nextSecond, interval: 1, repeats: true) { [weak self] _ in
            // Fires on the main runloop, i.e. the main actor's executor.
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func refreshAllAndReschedule() {
        guard isRunning else { return }
        refreshClock()
        refreshSystem()
        refreshBattery()
        refreshStorage()
        refreshCalendar()
        refreshFrontApp()
        evaluateNewsDue()
        scheduleTickTimer()
    }

    /// 1s heartbeat. Every other live field refreshes on its own
    /// cadence off this single tick, so there is exactly one timer
    /// that has to survive for the whole HUD to stay live.
    private func tick() {
        guard isRunning else { return }
        tickCount += 1
        refreshClock()
        // Downloads poll every second: speed/ETA/stall text stays honest
        // even between DownloadManager's own publications.
        mirrorDownloads(DownloadManager.shared.states)
        let activity = DownloadManager.shared.downloadActivity
        if activity != downloadDetails { downloadDetails = activity }
        if tickCount % 5 == 0 {
            refreshSystem()          // CPU / memory, 5s
            refreshFrontApp()        // poll as well as activation notice
        }
        if tickCount % 60 == 0 {
            refreshBattery()         // 60s
            refreshStorage()         // 60s
            evaluateNewsDue()
        }
        if tickCount % 300 == 0 {
            refreshCalendar()        // 5 min (+ EKEventStoreChanged)
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        tickTimer?.invalidate()
        tickTimer = nil
        cancellables.removeAll()
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        for source in folderSources.values { source.cancel() }
        folderSources.removeAll()
        for item in folderDebounce.values { item.cancel() }
        folderDebounce.removeAll()
        AuditLog.append("LiveState stopped")
    }

    private func markUpdated(_ section: String) {
        lastUpdated[section] = Date()
    }

    // MARK: Clock

    private func refreshClock() {
        let current = Date()
        now = current
        clockText = Self.timeFormatter.string(from: current)
        let day = Self.dateFormatter.string(from: current)
        if day != dateText { dateText = day }
    }

    // MARK: Battery (IOKit power sources; no subprocess)

    private func refreshBattery() {
        var info = BatteryInfo()
        if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue()
                as? [CFTypeRef] {
            for source in sources {
                guard let description = IOPSGetPowerSourceDescription(snapshot, source)?
                        .takeUnretainedValue() as? [String: Any] else { continue }
                let current = (description["Current Capacity"] as? NSNumber)?.doubleValue
                let maximum = (description["Max Capacity"] as? NSNumber)?.doubleValue
                if let current, let maximum, maximum > 0 {
                    info.percent = min(100, max(0, Int((current / maximum * 100).rounded())))
                }
                if let charging = description["Is Charging"] as? Bool {
                    info.isCharging = charging
                } else if (description["Power Source State"] as? String) == "AC Power" {
                    info.isCharging = true
                }
                break   // internal battery is the first (only) source on a MacBook
            }
        }
        // Condition/cycle detail stays HealthModule's job (system_profiler);
        // LiveState only needs the live charge level.
        info.condition = battery.condition
        info.cycleCount = battery.cycleCount
        info.maxCapacityPercent = battery.maxCapacityPercent
        battery = info
        markUpdated("battery")

        if let percent = info.percent, percent < 10, !info.isCharging {
            if !lowBatteryAlerted {
                lowBatteryAlerted = true
                enqueueAlert(title: "Battery low",
                             body: "Sir, battery \(percent)% par hai. Charger laga dijiye.",
                             spoken: true, push: true)
            }
        } else if (info.percent ?? 100) >= 15 || info.isCharging {
            lowBatteryAlerted = false
        }
    }

    // MARK: Storage

    private func refreshStorage() {
        storage = HealthModule.storage()
        markUpdated("storage")
        // v0.8.0: storage is NEVER announced unprompted (Jay: no
        // battery/storage after every command). HUD card still shows
        // it silently; spoken only when Jay explicitly asks.
        if storage.totalGB > 0, storage.freeGB < 5 {
            if !lowStorageAlerted {
                lowStorageAlerted = true
                enqueueAlert(title: "Storage critical",
                             body: String(format: "Sir, sirf %.1f GB free hai — ye critical hai.",
                                          storage.freeGB),
                             spoken: true, push: true)
            }
        } else if storage.freeGB >= 10 {
            lowStorageAlerted = false
        }
    }

    // MARK: CPU / memory (Mach host statistics)

    private func refreshSystem() {
        if let ticks = Self.cpuTicks() {
            if let previous = previousCPUTicks {
                let user = Double(ticks.user &- previous.user)
                let system = Double(ticks.system &- previous.system)
                let idle = Double(ticks.idle &- previous.idle)
                let nice = Double(ticks.nice &- previous.nice)
                let total = user + system + idle + nice
                if total > 0 {
                    cpuPercent = min(100, max(0, (user + system + nice) / total * 100))
                }
            }
            previousCPUTicks = ticks
        }
        if let memory = Self.memoryUsage() {
            memoryUsedGB = memory.usedGB
            memoryTotalGB = memory.totalGB
            memoryPercent = memory.totalGB > 0
                ? min(100, memory.usedGB / memory.totalGB * 100) : 0
        }
        markUpdated("system")
    }

    private static func cpuTicks()
        -> (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.size
                / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        // cpu_ticks order: USER, SYSTEM, IDLE, NICE.
        return (UInt64(info.cpu_ticks.0), UInt64(info.cpu_ticks.1),
                UInt64(info.cpu_ticks.2), UInt64(info.cpu_ticks.3))
    }

    private static func memoryUsage() -> (usedGB: Double, totalGB: Double)? {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size
                / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS,
              pageSize > 0 else { return nil }
        let pages = UInt64(info.active_count) + UInt64(info.inactive_count)
            + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        let usedGB = Double(pages * UInt64(pageSize)) / 1_000_000_000
        let totalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_000_000_000
        return (usedGB, totalGB)
    }

    // MARK: Downloads

    private func mirrorDownloads(_ states: [String: DownloadState]) {
        var progress: [String: Double] = [:]
        for (id, state) in states {
            if case .downloading(let fraction) = state {
                progress[id] = min(1, max(0, fraction))
            } else if case .verifying = state {
                progress[id] = 1
            }
        }
        // Keep externally reported entries the Setup Centre does not own.
        for (id, fraction) in downloadProgress where states[id] == nil {
            progress[id] = fraction
        }
        if progress != downloadProgress {
            downloadProgress = progress
            markUpdated("downloads")
        }
    }

    /// For downloads outside the Setup Centre (asset scout, renders, ...).
    func reportDownload(id: String, progress: Double) {
        downloadProgress[id] = min(1, max(0, progress))
        markUpdated("downloads")
    }

    func clearDownload(id: String) {
        downloadProgress.removeValue(forKey: id)
        markUpdated("downloads")
    }

    // MARK: News freshness (fetching stays with Brain)

    func markNewsRefreshed(at date: Date = Date()) {
        lastNewsRefresh = date
        UserDefaults.standard.set(date, forKey: Self.lastNewsKey)
        newsRefreshDue = false
        markUpdated("news")
    }

    private func evaluateNewsDue() {
        let due: Bool
        if let next = nextNewsRefresh {
            due = Date() >= next
        } else {
            due = true   // never fetched this install
        }
        if due, !newsRefreshDue {
            newsRefreshDue = true
            onNewsRefreshDue?()
        } else if !due {
            newsRefreshDue = false
        }
    }

    // MARK: Calendar (read-only, never prompts)

    private func refreshCalendar() {
        let status = EKEventStore.authorizationStatus(for: .event)
        guard status == .fullAccess else {
            nextEvent = nil
            markUpdated("calendar")
            return
        }
        let start = Date()
        let end = start.addingTimeInterval(7 * 24 * 3600)
        let predicate = eventStore.predicateForEvents(withStart: start, end: end,
                                                      calendars: nil)
        let upcoming = eventStore.events(matching: predicate)
            .filter { $0.endDate > start }
            .sorted { $0.startDate < $1.startDate }
        if let event = upcoming.first {
            nextEvent = LiveCalendarEvent(
                id: event.eventIdentifier ?? UUID().uuidString,
                title: event.title ?? "Untitled",
                start: event.startDate,
                end: event.endDate,
                location: event.location,
                isAllDay: event.isAllDay)
        } else {
            nextEvent = nil
        }
        markUpdated("calendar")
    }

    // MARK: Front app

    private func refreshFrontApp() {
        setFrontApp(NSWorkspace.shared.frontmostApplication)
    }

    private func setFrontApp(_ app: NSRunningApplication?) {
        guard let app else { return }
        frontAppName = app.localizedName ?? ""
        frontAppBundleID = app.bundleIdentifier ?? ""
        markUpdated("frontApp")
    }

    // MARK: Job registry

    func beginJob(id: String, title: String, detail: String = "",
                  progress: Double? = nil) {
        jobs.removeAll { $0.id == id }
        jobs.insert(LiveJob(id: id, title: title, detail: detail,
                            progress: progress.map { min(1, max(0, $0)) }),
                    at: 0)
    }

    func updateJob(id: String, progress: Double? = nil, detail: String? = nil) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        if let progress { jobs[index].progress = min(1, max(0, progress)) }
        if let detail { jobs[index].detail = detail }
        jobs[index].updatedAt = Date()
    }

    func finishJob(id: String, success: Bool, detail: String? = nil) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].status = success ? .succeeded : .failed
        if success { jobs[index].progress = 1 }
        if let detail { jobs[index].detail = detail }
        jobs[index].updatedAt = Date()
        if jobs.count > 30 {
            jobs = Array(jobs.prefix(30))
        }
    }

    func clearFinishedJobs() {
        jobs.removeAll { $0.status != .running }
    }

    // MARK: Folder watchers

    private func startDefaultFolderWatchers() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        watchFolder(home.appendingPathComponent("Downloads", isDirectory: true),
                    label: "Downloads")
        let support = EditEngine.supportDirectory
        for name in ["assets", "scripts", "sfx"] {
            let dir = support.appendingPathComponent(name, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir,
                                                     withIntermediateDirectories: true)
            watchFolder(dir, label: name.capitalized)
        }
    }

    /// Watch a folder for any change (create/delete/rename/write). Safe to
    /// call before start(); missing folders are skipped quietly.
    func watchFolder(_ url: URL, label: String) {
        guard folderSources[label] == nil else { return }
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend, .attrib],
            queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in self?.folderChanged(label: label, url: url) }
        }
        source.setCancelHandler { close(fd) }
        folderSources[label] = source
        source.resume()
    }

    func unwatchFolder(label: String) {
        folderSources[label]?.cancel()
        folderSources.removeValue(forKey: label)
        folderDebounce[label]?.cancel()
        folderDebounce.removeValue(forKey: label)
    }

    private func folderChanged(label: String, url: URL) {
        // Debounce: a download or render touches a folder many times.
        folderDebounce[label]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.folderActivity[label] = Date()
                self.lastFolderEvent = "\(label) changed"
                self.markUpdated("folders")
                self.onFolderChange?(label, url)
            }
        }
        folderDebounce[label] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    // MARK: Alerts

    func setPushAlertsEnabled(_ enabled: Bool) {
        pushAlertsEnabled = enabled
        if enabled {
            UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    func enqueueAlert(title: String, body: String,
                      spoken: Bool = false, push: Bool = false) {
        let alert = LiveAlert(title: title, body: body, spoken: spoken)
        pendingAlerts.insert(alert, at: 0)
        if pendingAlerts.count > 20 {
            pendingAlerts = Array(pendingAlerts.prefix(20))
        }
        if spoken, spokenAlertsEnabled {
            onSpokenAlert?(alert)
        }
        if push, pushAlertsEnabled {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: alert.id.uuidString,
                                                content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
        AuditLog.append("LiveState alert: \(title) — \(body)")
    }

    func acknowledgeAlert(id: UUID) {
        pendingAlerts.removeAll { $0.id == id }
    }

    func clearAlerts() {
        pendingAlerts.removeAll()
    }
}
