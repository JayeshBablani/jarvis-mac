// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import SwiftUI
import AppKit
import EventKit
import UserNotifications

// MARK: - Workflow (Phase 4)
//
// Jay's day, run like a production: EventKit tasks/reminders + calendar
// for the briefing, shoot-day checklists, posting schedule (6–9pm IST
// window, options compared with a recommendation), daily plan briefing
// composer, file-organisation proposals, approved automations (app sets
// + Shortcuts), email/message drafting, and a morning-briefing
// scheduler with notification.
//
// Safety, everywhere:
//   - File moves, automations, Shortcut runs and calendar/reminder
//     creation from voice all wait for Jay's explicit approval in the
//     approval sheet. Nothing destructive exists in this file: moves
//     never overwrite (unique names), never delete, and the last batch
//     can be undone.
//   - Email/messages are DRAFTS ONLY. There is no send path in this
//     file at all — Jay copies the draft and sends it himself.
//   - Weather/news/trends come only from injected providers (Brain live
//     layer). Without them the briefing says "not wired" — it never
//     invents weather, headlines or trends.
//   - Shortcuts run only by exact name from the system's own list
//     (`/usr/bin/shortcuts list`), after approval. No arbitrary shell.
//
// Expert framing: the day is planned like a shoot — call sheet first,
// posting window protected, options compared (pros/cons, recommendation,
// labelled heuristic confidence) instead of one take-it-or-leave-it plan.
// Honest limit: "absolute best in the world" is not a claim any free
// local tool can make; this is the best free local stack plus an
// escalation path (Muse route in Creative Studio) when Jay wants more.
//
// Integration (coordinator):
//   1. HUDMode: add `case workflow` (+ label/icon), HUD switch:
//        WorkflowView(engine: WorkflowEngine.shared, theme: theme)
//   2. Info.plist (REQUIRED for EventKit prompts on macOS 14+):
//        NSCalendarsFullAccessUsageDescription
//        NSRemindersFullAccessUsageDescription
//      (plus legacy NSCalendarsUsageDescription / NSRemindersUsageDescription
//      if supporting older macOS). Without these keys macOS denies
//      access silently / crashes on request — do not skip.
//   3. Wire providers: WorkflowEngine.shared.weatherProvider /
//      .newsProvider / .trendsProvider (Brain live layer), each returning
//      labelled lines. Nil = briefing honestly reports "not wired".
//   4. CommandRouter: offer transcripts to
//      WorkflowEngine.shared.handleVoiceCommand(_:) before generic
//      fallbacks; nil = not a workflow intent. Voice-created items land
//      in the approval sheet, never straight into Calendar/Reminders.
//   5. On launch: WorkflowEngine.shared.restoreMorningBriefingSchedule()
//      (re-arms the daily notification if Jay enabled it).

// MARK: - Injected live providers (Brain layer; never faked locally)

/// One labelled briefing line, e.g. weather for Ulhasnagar. The label
/// carries provenance ("Brain live layer, 7:02 AM") so Jay can trust it.
struct WorkflowBriefingLine: Identifiable {
    var id = UUID()
    var text: String
    var sourceLabel: String
}

typealias WorkflowLineProvider = @Sendable () async throws -> [WorkflowBriefingLine]

// MARK: - Types

struct WorkflowTaskItem: Identifiable {
    var id: String              // EKReminder calendarItemIdentifier
    var title: String
    var dueDate: Date?
    var notes: String
    var isCompleted: Bool
    var listName: String
}

struct WorkflowCalendarItem: Identifiable {
    var id: String              // EKEvent eventIdentifier (may repeat; +start)
    var title: String
    var start: Date
    var end: Date
    var location: String
    var calendarName: String
}

struct WorkflowChecklistItem: Identifiable {
    var id = UUID()
    var section: String
    var text: String
    var isDone: Bool = false
}

struct WorkflowPostingOption: Identifiable {
    var id = UUID()
    var timeLabel: String
    var date: Date
    var pros: [String]
    var cons: [String]
    var score: Int              // heuristic, labelled
    var confidence: Double
}

struct WorkflowFileProposal: Identifiable {
    var id = UUID()
    var sourceURL: URL
    var destinationFolder: URL
    var category: String
    var reason: String
    var sizeBytes: Int64
    var isSelected: Bool = true
    var name: String { sourceURL.lastPathComponent }
    var displaySize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

struct WorkflowAppSet: Identifiable {
    var id: String { name }
    var name: String
    var appNames: [String]
    var purpose: String
}

enum WorkflowDraftKind: String, CaseIterable, Identifiable {
    case brandCollab
    case followUp
    case reschedule
    case thankYou
    case custom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .brandCollab: return "Brand collab pitch"
        case .followUp: return "Follow-up"
        case .reschedule: return "Reschedule / apology"
        case .thankYou: return "Thank you"
        case .custom: return "Custom"
        }
    }
}

/// Anything consequential waits here for Jay's tap. The action closure
/// runs only from approvePending() — there is no other path.
struct WorkflowPendingApproval: Identifiable {
    var id = UUID()
    var title: String
    var detail: String
    var confirmLabel: String
    var action: () -> Void
}

enum WorkflowAccessState: String {
    case notDetermined = "Not asked yet"
    case granted = "Granted"
    case denied = "Denied (System Settings → Privacy)"
    case restricted = "Restricted"
    case writeOnly = "Write-only"
}

// MARK: - Engine

@MainActor
final class WorkflowEngine: ObservableObject {
    static let shared = WorkflowEngine()

    // Injection points (coordinator wires; all optional).
    var weatherProvider: WorkflowLineProvider?
    var newsProvider: WorkflowLineProvider?
    var trendsProvider: WorkflowLineProvider?
    var aiProvider: WorkflowLineProvider?

    /// v0.9.5: var, recreated on refresh — a long-lived store can
    /// keep reporting the grant state from launch even after Jay
    /// enables full access in System Settings.
    private var eventStore = EKEventStore()
    private var accessObservers: [NSObjectProtocol] = []
    private let defaults: UserDefaults
    private let learning: LearningStore

    @Published var calendarAccess: WorkflowAccessState = .notDetermined
    @Published var remindersAccess: WorkflowAccessState = .notDetermined
    @Published var notificationAccess: String = "Not asked yet"

    @Published var tasks: [WorkflowTaskItem] = []
    @Published var calendarItems: [WorkflowCalendarItem] = []
    @Published var checklist: [WorkflowChecklistItem] = []
    @Published var postingOptions: [WorkflowPostingOption] = []
    @Published var postingRecommendation: String = ""
    @Published var briefingText: String = ""
    @Published var fileProposals: [WorkflowFileProposal] = []
    @Published var shortcutNames: [String] = []
    @Published var draftText: String = ""
    @Published var pendingApproval: WorkflowPendingApproval?
    @Published var isWorking = false
    @Published var statusLine = "Workflow ready, sir. Din ka call sheet banayein?"

    // Inputs
    @Published var newTaskTitle: String = ""
    @Published var newTaskDue: Date = Date().addingTimeInterval(3600)
    @Published var shootLocation: String = "Ulhasnagar"
    @Published var shootCast: String = "Jay, Ankit, Sia"
    @Published var shootFormat: String = "Dost-family skit"
    @Published var shootOutdoor: Bool = false
    @Published var draftKind: WorkflowDraftKind = .brandCollab
    @Published var draftRecipient: String = ""
    @Published var draftContext: String = ""
    @Published var customAppSetText: String = "Final Cut Pro, Notes, Finder"

    // Morning briefing scheduler (persisted)
    @Published var morningBriefingEnabled: Bool {
        didSet { defaults.set(morningBriefingEnabled, forKey: Self.morningEnabledKey) }
    }
    @Published var morningBriefingHour: Int {
        didSet { defaults.set(morningBriefingHour, forKey: Self.morningHourKey) }
    }
    @Published var morningBriefingMinute: Int {
        didSet { defaults.set(morningBriefingMinute, forKey: Self.morningMinuteKey) }
    }

    private static let morningEnabledKey = "Workflow.morningBriefing.enabled.v1"
    private static let morningHourKey = "Workflow.morningBriefing.hour.v1"
    private static let morningMinuteKey = "Workflow.morningBriefing.minute.v1"
    private static let morningNotificationID = "jarvis.morning-briefing"

    /// Last executed file-move batch, for one-tap undo.
    private var lastMoveBatch: [(from: URL, to: URL)] = []
    @Published var canUndoMoves = false

    static let appSetPresets: [WorkflowAppSet] = [
        WorkflowAppSet(name: "Shoot Day", appNames: ["Notes", "Finder", "Music"],
                       purpose: "Script/checklist + files ready, halka music mood ke liye."),
        WorkflowAppSet(name: "Edit Bay", appNames: ["Final Cut Pro", "Finder", "Notes"],
                       purpose: "Final Cut timeline, assets folder, edit notes."),
        WorkflowAppSet(name: "Posting Window", appNames: ["Google Chrome", "Notes"],
                       purpose: "Simulator/Chrome + caption notes, 6–9pm window ke liye."),
        WorkflowAppSet(name: "Admin", appNames: ["Mail", "Calendar", "Reminders"],
                       purpose: "Brand mails, calendar, tasks — draft-only, send Jay karega."),
    ]

    init(learning: LearningStore? = nil, defaults: UserDefaults = .standard) {
        self.learning = learning ?? LearningStore.shared
        self.defaults = defaults
        self.morningBriefingEnabled = defaults.bool(forKey: Self.morningEnabledKey)
        let hour = defaults.object(forKey: Self.morningHourKey) as? Int
        let minute = defaults.object(forKey: Self.morningMinuteKey) as? Int
        self.morningBriefingHour = hour ?? 8
        self.morningBriefingMinute = minute ?? 0
        refreshAccessStates()
        // v0.9.5 LIVE STATUS: re-read grants when the app becomes
        // active (Jay returns from System Settings) and whenever
        // EventKit reports a change, so the UI never says
        // "not permitted" while Settings shows full access.
        let center = NotificationCenter.default
        accessObservers.append(center.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshAccessStates() }
        })
        accessObservers.append(center.addObserver(
            forName: .EKEventStoreChanged,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshAccessStates() }
        })
    }

    // MARK: Permissions (EventKit + notifications)

    private static func accessState(for entity: EKEntityType) -> WorkflowAccessState {
        switch EKEventStore.authorizationStatus(for: entity) {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .fullAccess: return .granted
        case .writeOnly: return .writeOnly
        @unknown default: return .notDetermined
        }
    }

    func refreshAccessStates() {
        // Fresh store each refresh: picks up grants made in
        // System Settings while Jarvis was already running.
        eventStore = EKEventStore()
        calendarAccess = Self.accessState(for: .event)
        remindersAccess = Self.accessState(for: .reminder)
    }

    /// Full-access requests (macOS 14+). Requires the Info.plist usage
    /// keys noted at the top of this file.
    func requestCalendarAccess() async {
        refreshAccessStates()
        if calendarAccess == .granted {
            statusLine = "Calendar access already granted hai, sir."
            await refreshCalendar()
            return
        }
        do {
            let granted = try await eventStore.requestFullAccessToEvents()
            refreshAccessStates()
            statusLine = granted
                ? "Calendar access mil gaya, sir. Briefing me aaj ka schedule aayega."
                : "Calendar access nahi mila, sir. System Settings → Privacy & Security → Calendars me Jarvis ko on kijiye."
            if granted { await refreshCalendar() }
        } catch {
            statusLine = "Calendar permission me dikkat: \(error.localizedDescription). Info.plist keys check kijiye (docs/ALL_ROUNDER.md)."
        }
    }

    func requestRemindersAccess() async {
        refreshAccessStates()
        if remindersAccess == .granted {
            statusLine = "Reminders access already granted hai, sir."
            await refreshTasks()
            return
        }
        do {
            let granted = try await eventStore.requestFullAccessToReminders()
            refreshAccessStates()
            statusLine = granted
                ? "Reminders access mil gaya, sir. Tasks yahin se chalenge."
                : "Reminders access nahi mila, sir. System Settings → Privacy & Security → Reminders me Jarvis ko on kijiye."
            if granted { await refreshTasks() }
        } catch {
            statusLine = "Reminders permission me dikkat: \(error.localizedDescription). Info.plist keys check kijiye (docs/ALL_ROUNDER.md)."
        }
    }

    func requestNotificationAccess() async {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
            notificationAccess = granted ? "Granted" : "Denied (System Settings → Notifications)"
            statusLine = granted
                ? "Notifications on, sir. Morning briefing time par aayegi."
                : "Notifications denied hain, sir — morning briefing notification nahi bhej payega."
        } catch {
            notificationAccess = "Error: \(error.localizedDescription)"
        }
    }

    // MARK: Tasks / reminders

    func refreshTasks() async {
        refreshAccessStates()
        guard remindersAccess == .granted else {
            statusLine = "Reminders access chahiye, sir — upar wala button dabaiye."
            return
        }
        let predicate = eventStore.predicateForReminders(in: nil)
        let reminders: [EKReminder] = await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { fetched in
                continuation.resume(returning: fetched ?? [])
            }
        }
        tasks = reminders
            .filter { !$0.isCompleted }
            .map { reminder in
                WorkflowTaskItem(
                    id: reminder.calendarItemIdentifier,
                    title: reminder.title ?? "(untitled)",
                    dueDate: reminder.dueDateComponents.flatMap {
                        Calendar.current.date(from: $0)
                    },
                    notes: reminder.notes ?? "",
                    isCompleted: reminder.isCompleted,
                    listName: reminder.calendar?.title ?? "Reminders")
            }
            .sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
        statusLine = "\(tasks.count) open tasks hain, sir."
    }

    /// UI-initiated creation is Jay's approval. Voice creation goes
    /// through the approval sheet instead (see handleVoiceCommand).
    func addTask(title: String, due: Date?, notes: String = "") {
        let clean = title.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else {
            statusLine = "Task ka naam khaali hai, sir."
            return
        }
        guard remindersAccess == .granted || remindersAccess == .writeOnly else {
            statusLine = "Reminders access nahi hai, sir — pehle permission dijiye."
            return
        }
        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = clean
        reminder.notes = notes.isEmpty ? "Jarvis Workflow se banaya gaya." : notes
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }
        reminder.calendar = eventStore.defaultCalendarForNewReminders()
        do {
            try eventStore.save(reminder, commit: true)
            statusLine = "Task add ho gaya, sir: \(clean)"
            AuditLog.append("WORKFLOW reminder created: \(clean)")
            Task { await refreshTasks() }
        } catch {
            statusLine = "Task save nahi hua, sir: \(error.localizedDescription)"
        }
    }

    func completeTask(_ item: WorkflowTaskItem) {
        guard let reminder = eventStore.calendarItem(withIdentifier: item.id) as? EKReminder else {
            statusLine = "Wo task mila nahi, sir — list refresh kar raha hoon."
            Task { await refreshTasks() }
            return
        }
        reminder.isCompleted = true
        do {
            try eventStore.save(reminder, commit: true)
            statusLine = "Done mark kar diya, sir: \(item.title)"
            Task { await refreshTasks() }
        } catch {
            statusLine = "Complete mark nahi hua, sir: \(error.localizedDescription)"
        }
    }

    // MARK: Calendar

    func refreshCalendar(days: Int = 7) async {
        refreshAccessStates()
        guard calendarAccess == .granted else {
            statusLine = "Calendar access chahiye, sir — upar wala button dabaiye."
            return
        }
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: days, to: start)
            ?? Date().addingTimeInterval(Double(days) * 86_400)
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        calendarItems = eventStore.events(matching: predicate)
            .map { event in
                WorkflowCalendarItem(
                    id: "\(event.eventIdentifier ?? UUID().uuidString)-\(event.startDate.timeIntervalSince1970)",
                    title: event.title ?? "(untitled)",
                    start: event.startDate, end: event.endDate,
                    location: event.location ?? "",
                    calendarName: event.calendar?.title ?? "")
            }
            .sorted { $0.start < $1.start }
        statusLine = "Agle \(days) din me \(calendarItems.count) calendar items hain, sir."
    }

    func addCalendarEvent(title: String, start: Date, minutes: Int = 60, notes: String = "") {
        guard calendarAccess == .granted || calendarAccess == .writeOnly else {
            statusLine = "Calendar access nahi hai, sir — pehle permission dijiye."
            return
        }
        let event = EKEvent(eventStore: eventStore)
        event.title = title
        event.startDate = start
        event.endDate = start.addingTimeInterval(Double(minutes) * 60)
        event.notes = notes.isEmpty ? "Jarvis Workflow se banaya gaya." : notes
        event.calendar = eventStore.defaultCalendarForNewEvents
        do {
            try eventStore.save(event, span: .thisEvent, commit: true)
            statusLine = "Calendar event ban gaya, sir: \(title)"
            AuditLog.append("WORKFLOW calendar event created: \(title)")
            Task { await refreshCalendar() }
        } catch {
            statusLine = "Event save nahi hua, sir: \(error.localizedDescription)"
        }
    }

    func todaysCalendarItems() -> [WorkflowCalendarItem] {
        calendarItems.filter { Calendar.current.isDateInToday($0.start) }
    }

    func todaysTasks() -> [WorkflowTaskItem] {
        tasks.filter { item in
            guard let due = item.dueDate else { return true }
            return due <= Calendar.current.date(byAdding: .day, value: 1,
                                                to: Calendar.current.startOfDay(for: Date())) ?? Date()
        }
    }

    // MARK: Shoot-day checklist

    func generateChecklist() {
        let cast = shootCast.trimmingCharacters(in: .whitespaces).isEmpty
            ? "Jay" : shootCast
        var items: [(String, String)] = [
            ("Pre-shoot", "Script final read — hook line munh-zabaani yaad"),
            ("Pre-shoot", "Cast confirm: \(cast) — time + location (\(shootLocation)) message kar diya"),
            ("Pre-shoot", "Continuity props ready (hoodie / prop jo kahani ghumata hai)"),
            ("Pre-shoot", "Costume continuity photo le li (Part 2/3 ke liye)"),
            ("Gear", "iPhone charged + storage check (4K ke liye jagah)"),
            ("Gear", "Tripod + mic + ring light / window light plan"),
            ("Gear", "Doosra phone silent par, notifications off"),
            ("Shoot order", "Hook shot sabse pehle (0–3s wala frame, energy fresh)"),
            ("Shoot order", "Master wide, phir close-up reactions har character ke"),
            ("Shoot order", "Silent visual gag wala beat alag se (global share ke liye)"),
            ("Shoot order", "Ending mirror frame — hook jaisa hi composition"),
            ("Shoot order", "Ek safety take har beat ka, bina overacting ke"),
            ("Wrap", "Footage Mac par copy + backup (do jagah)"),
            ("Wrap", "Best takes mark karke Final Cut project bana liya"),
            ("Wrap", "Caption + thumbnail text draft ready (Creative Studio)"),
            ("Wrap", "Posting slot lock: aaj 6–9pm IST window me se ek"),
        ]
        if shootOutdoor {
            items.insert(("Gear", "Outdoor: power bank + paani + dhoop ka time check"), at: 6)
            items.insert(("Pre-shoot", "Location permission / bheed ka time avoid kiya"), at: 3)
        }
        if shootLocation.lowercased().contains("mumbai") {
            items.insert(("Pre-shoot", "Ulhasnagar → Mumbai travel buffer rakha (local train late ho sakti hai)"), at: 1)
        }
        checklist = items.map { WorkflowChecklistItem(section: $0.0, text: $0.1) }
        statusLine = "Shoot-day checklist ready, sir — \(shootFormat), \(shootLocation), cast: \(cast)."
        learning.recordCommand("shoot checklist \(shootLocation)",
                               intent: "workflow-checklist", outcome: "generated")
    }

    func toggleChecklistItem(_ item: WorkflowChecklistItem) {
        guard let index = checklist.firstIndex(where: { $0.id == item.id }) else { return }
        checklist[index].isDone.toggle()
    }

    var checklistProgress: String {
        guard !checklist.isEmpty else { return "" }
        let done = checklist.filter { $0.isDone }.count
        return "\(done)/\(checklist.count) done"
    }

    // MARK: Posting schedule (6–9pm IST, options compared)

    /// Three slots inside Jay's proven 6–9pm IST window, compared with
    /// pros/cons and a recommendation. Heuristic, labelled; the
    /// simulator's call overrides this when they disagree.
    func buildPostingSchedule(for date: Date = Date()) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .current
        func slot(_ hour: Int, _ minute: Int) -> Date {
            var components = calendar.dateComponents([.year, .month, .day], from: date)
            components.hour = hour
            components.minute = minute
            return calendar.date(from: components) ?? date
        }
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en-IN")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "h:mm a"

        func option(_ hour: Int, _ minute: Int, _ pros: [String],
                    _ cons: [String], _ score: Int) -> WorkflowPostingOption {
            let when = slot(hour, minute)
            let passed = when < now && calendar.isDateInToday(date)
            return WorkflowPostingOption(
                timeLabel: formatter.string(from: when) + " IST" + (passed ? " (aaj nikal gaya)" : ""),
                date: when, pros: pros, cons: cons,
                score: passed ? max(10, score - 40) : score,
                confidence: 0.55)
        }

        postingOptions = [
            option(18, 0,
                   ["Window ki shuruaat, competition kam", "Part 2/3 ke liye poori shaam travel time"],
                   ["Audience abhi commute/dinner me ho sakti hai"], 72),
            option(19, 30,
                   ["6–9pm window ka beech — followers sabse active yahin ke aas-paas", "Dinner se pehle scroll peak"],
                   ["Bade creators bhi yahin post karte hain, feed bheed wali"], 85),
            option(20, 45,
                   ["Late scroll, comments ke liye time zyada", "Trial/collab version ke liye achha"],
                   ["Window band hone ke paas, pehla ghanta chhota pad sakta hai"], 68),
        ]
        if let best = postingOptions.max(by: { $0.score < $1.score }) {
            postingRecommendation = "Recommendation, sir: **\(best.timeLabel)** (\(best.score)/100 heuristic, confidence ~55%). Ye 6–9pm window ke andar ka hisaab hai — simulator kuch aur bole to simulator jeetega."
        }
        statusLine = "Posting options ready, sir — recommendation upar hai."
    }

    /// Reminder for the chosen slot, only after approval.
    func requestPostingReminder(_ option: WorkflowPostingOption) {
        requestApproval(
            title: "Posting reminder banayein?",
            detail: "\(option.timeLabel) par reel post karne ka reminder Reminders me banega. Kuch post nahi hoga — sirf yaad dilayega.",
            confirmLabel: "Reminder banao") { [weak self] in
            self?.addTask(title: "Reel post karo (\(option.timeLabel) window)",
                          due: option.date,
                          notes: "Jarvis Workflow posting schedule. Caption Creative Studio se, final call Jay ka.")
        }
    }

    // MARK: Daily briefing composer

    /// Composes the call-sheet briefing from real local data plus
    /// injected live lines. Missing providers are reported, never faked.
    func composeBriefing() async {
        refreshAccessStates()
        isWorking = true
        defer { isWorking = false }
        if calendarAccess == .granted { await refreshCalendar(days: 2) }
        if remindersAccess == .granted { await refreshTasks() }
        if postingOptions.isEmpty { buildPostingSchedule() }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en-IN")
        dateFormatter.dateFormat = "EEEE, d MMMM"
        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en-IN")
        timeFormatter.dateFormat = "h:mm a"

        var lines: [String] = []
        lines.append("Good morning, sir. \(dateFormatter.string(from: Date())) ka call sheet:")
        lines.append("")

        lines.append("CALENDAR (aaj)")
        refreshAccessStates()
        if calendarAccess != .granted {
            lines.append("- Calendar access nahi hai — permission doge to schedule yahan aayega.")
        } else if todaysCalendarItems().isEmpty {
            lines.append("- Aaj calendar khaali hai. Shoot ya edit ka din bana sakte hain.")
        } else {
            for item in todaysCalendarItems() {
                let place = item.location.isEmpty ? "" : " @ \(item.location)"
                lines.append("- \(timeFormatter.string(from: item.start)) \(item.title)\(place)")
            }
        }

        lines.append("")
        lines.append("TASKS (aaj / overdue)")
        if remindersAccess != .granted {
            lines.append("- Reminders access nahi hai — permission doge to tasks yahan aayenge.")
        } else if todaysTasks().isEmpty {
            lines.append("- Koi open task nahi. Saaf din hai, sir.")
        } else {
            for task in todaysTasks().prefix(8) {
                let due = task.dueDate.map { " (due \(timeFormatter.string(from: $0)))" } ?? ""
                lines.append("- \(task.title)\(due)")
            }
        }

        lines.append("")
        lines.append("CREATOR WINDOW")
        lines.append("- Posting window: 6–9pm IST. \(postingRecommendation)")
        if !checklist.isEmpty {
            lines.append("- Shoot checklist: \(checklistProgress) — \(shootFormat), \(shootLocation).")
        }

        lines.append("")
        lines.append(contentsOf: await providerSection(
            title: "WEATHER (Ulhasnagar/Mumbai)", provider: weatherProvider))
        lines.append("")
        lines.append(contentsOf: await providerSection(
            title: "NEWS", provider: newsProvider))
        lines.append("")
        lines.append(contentsOf: await providerSection(
            title: "GLOBAL TRENDS", provider: trendsProvider))

        if let aiProvider, let aiLines = try? await aiProvider(), !aiLines.isEmpty {
            lines.append("")
            lines.append("AI/TECH USEFUL (sirf relevant ho tab)")
            for line in aiLines { lines.append("- \(line.text) [\(line.sourceLabel)]") }
        }
        lines.append("")
        lines.append("Bas itna hi, sir. Pehla kaam hook wala — baaki din uske peeche chalega.")
        briefingText = lines.joined(separator: "\n")
        statusLine = "Briefing ready, sir."
        learning.recordCommand("daily briefing", intent: "workflow-briefing",
                               outcome: "composed")
    }

    private func providerSection(title: String,
                                 provider: WorkflowLineProvider?) async -> [String] {
        guard let provider else {
            return [title, "- Live layer wired nahi hai — main \(title.lowercased()) invent nahi karunga."]
        }
        do {
            let fetched = try await provider()
            if fetched.isEmpty { return [title, "- Live layer ne abhi kuch nahi bheja."] }
            return [title] + fetched.map { "- \($0.text) [\($0.sourceLabel)]" }
        } catch {
            return [title, "- Live layer se nahi mila: \(error.localizedDescription)"]
        }
    }

    // MARK: File organisation proposals (propose → approve → move → undo)

    static var organisedFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Jarvis Organised", isDirectory: true)
    }

    private static func category(for url: URL) -> (String, String)? {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "mp4", "mov", "m4v", "mkv", "avi":
            return ("Videos", "Video file — edit assets ke saath")
        case "jpg", "jpeg", "png", "heic", "webp", "gif":
            return ("Images", "Image — covers/photos ke saath")
        case "mp3", "wav", "m4a", "aac", "flac":
            return ("Audio", "Audio/SFX — sound library ke saath")
        case "pdf", "doc", "docx", "txt", "md", "rtf", "pages":
            return ("Documents", "Document — scripts/notes ke saath")
        case "zip", "dmg", "pkg", "tar", "gz":
            return ("Installers & Archives", "Installer/archive — kaam ho gaya ho to yahan")
        case "fcpxml", "xml", "json", "srt", "vtt":
            return ("Project Files", "Project/subtitle file")
        default:
            return nil
        }
    }

    /// Scans Downloads + Desktop (top level only, capped) and PROPOSES
    /// moves. Nothing moves until Jay approves the selected batch.
    func scanForOrganisation() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = [home.appendingPathComponent("Downloads", isDirectory: true),
                       home.appendingPathComponent("Desktop", isDirectory: true)]
        var proposals: [WorkflowFileProposal] = []
        for folder in folders {
            let contents = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
                options: [.skipsHiddenFiles])) ?? []
            for url in contents.prefix(200) {
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
                if values?.isDirectory == true { continue }
                guard let (category, reason) = Self.category(for: url) else { continue }
                proposals.append(WorkflowFileProposal(
                    sourceURL: url,
                    destinationFolder: Self.organisedFolder
                        .appendingPathComponent(category, isDirectory: true),
                    category: category,
                    reason: "\(folder.lastPathComponent) me pada hai. \(reason).",
                    sizeBytes: Int64(values?.fileSize ?? 0)))
            }
        }
        fileProposals = proposals.sorted { $0.sizeBytes > $1.sizeBytes }
        statusLine = proposals.isEmpty
            ? "Downloads/Desktop saaf hain, sir — organise karne ko kuch nahi mila."
            : "\(proposals.count) file moves propose kiye hain, sir. Kuch move nahi hua — pehle aap approve karenge."
    }

    func toggleProposal(_ proposal: WorkflowFileProposal) {
        guard let index = fileProposals.firstIndex(where: { $0.id == proposal.id }) else { return }
        fileProposals[index].isSelected.toggle()
    }

    func requestExecuteOrganisation() {
        let selected = fileProposals.filter { $0.isSelected }
        guard !selected.isEmpty else {
            statusLine = "Koi file select nahi hai, sir."
            return
        }
        let total = selected.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let preview = selected.prefix(6).map { "\($0.name) → \($0.category)" }
            .joined(separator: "\n")
        requestApproval(
            title: "\(selected.count) files organise karun?",
            detail: "Total \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)). Moves ~/Documents/Jarvis Organised me jayenge, kabhi overwrite nahi, delete kabhi nahi, undo available.\n\n\(preview)\(selected.count > 6 ? "\n…aur \(selected.count - 6) files" : "")",
            confirmLabel: "Move karo") { [weak self] in
            self?.executeOrganisation(selected)
        }
    }

    private func executeOrganisation(_ selected: [WorkflowFileProposal]) {
        var moved: [(from: URL, to: URL)] = []
        var failures: [String] = []
        for proposal in selected {
            do {
                try FileManager.default.createDirectory(
                    at: proposal.destinationFolder, withIntermediateDirectories: true)
                let destination = Self.uniqueDestination(
                    folder: proposal.destinationFolder, name: proposal.name)
                try FileManager.default.moveItem(at: proposal.sourceURL, to: destination)
                moved.append((proposal.sourceURL, destination))
            } catch {
                failures.append("\(proposal.name): \(error.localizedDescription)")
            }
        }
        lastMoveBatch = moved
        canUndoMoves = !moved.isEmpty
        fileProposals.removeAll { proposal in
            moved.contains { $0.from == proposal.sourceURL }
        }
        AuditLog.append("WORKFLOW organised \(moved.count) files, \(failures.count) failures")
        statusLine = failures.isEmpty
            ? "\(moved.count) files organise ho gayi, sir. Undo button ready hai agar mann badle."
            : "\(moved.count) files move hui, \(failures.count) nahi: \(failures.first ?? "")"
    }

    func undoOrganisation() {
        guard !lastMoveBatch.isEmpty else { return }
        var restored = 0
        for move in lastMoveBatch.reversed() {
            // Only undo when the moved file is still there and the
            // original spot is free — never overwrite anything.
            guard FileManager.default.fileExists(atPath: move.to.path),
                  !FileManager.default.fileExists(atPath: move.from.path) else { continue }
            if (try? FileManager.default.moveItem(at: move.to, to: move.from)) != nil {
                restored += 1
            }
        }
        statusLine = "\(restored)/\(lastMoveBatch.count) files wapas aa gayi, sir."
        AuditLog.append("WORKFLOW organisation undo: \(restored) restored")
        lastMoveBatch = []
        canUndoMoves = false
    }

    private static func uniqueDestination(folder: URL, name: String) -> URL {
        var candidate = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return candidate }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let renamed = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            candidate = folder.appendingPathComponent(renamed)
            counter += 1
        }
        return candidate
    }

    // MARK: Automations (approved only)

    func requestRunAppSet(_ set: WorkflowAppSet) {
        requestApproval(
            title: "\"\(set.name)\" app set kholun?",
            detail: "\(set.appNames.joined(separator: ", ")) khulenge. \(set.purpose) Kuch band nahi hoga, kuch send nahi hoga.",
            confirmLabel: "Khol do") { [weak self] in
            Task { await self?.openApps(set.appNames) }
        }
    }

    func requestRunCustomAppSet() {
        let names = customAppSetText
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !names.isEmpty else {
            statusLine = "App names khaali hain, sir — comma se alag karke likhiye."
            return
        }
        requestRunAppSet(WorkflowAppSet(name: "Custom set", appNames: names,
                                        purpose: "Jay ka apna set."))
    }

    private func openApps(_ names: [String]) async {
        var opened: [String] = []
        var missing: [String] = []
        for name in names {
            if let url = Self.findApplication(named: name) {
                do {
                    _ = try await NSWorkspace.shared.openApplication(
                        at: url, configuration: NSWorkspace.OpenConfiguration())
                    opened.append(name)
                } catch {
                    missing.append(name)
                }
            } else {
                missing.append(name)
            }
        }
        statusLine = missing.isEmpty
            ? "Khul gaya, sir: \(opened.joined(separator: ", "))."
            : "Khule: \(opened.joined(separator: ", ")). Nahi mile: \(missing.joined(separator: ", ")) — naam check kijiye."
        AuditLog.append("WORKFLOW app set opened: \(opened.joined(separator: ",")) missing: \(missing.joined(separator: ","))")
    }

    private static func findApplication(named name: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots = [URL(fileURLWithPath: "/Applications"),
                     home.appendingPathComponent("Applications"),
                     URL(fileURLWithPath: "/System/Applications")]
        let wanted = name.lowercased().hasSuffix(".app") ? name : name + ".app"
        for root in roots {
            let direct = root.appendingPathComponent(wanted)
            if FileManager.default.fileExists(atPath: direct.path) { return direct }
            // One level deep (e.g. /Applications/Utilities/…).
            let children = (try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])) ?? []
            for child in children where child.pathExtension != "app" {
                let nested = child.appendingPathComponent(wanted)
                if FileManager.default.fileExists(atPath: nested.path) { return nested }
            }
        }
        return nil
    }

    /// Lists the system's own Shortcuts. Read-only; running needs approval
    /// and an exact name from this list.
    func refreshShortcuts() async {
        let output = await Self.runShortcuts(arguments: ["list"])
        shortcutNames = output
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        statusLine = shortcutNames.isEmpty
            ? "Koi Shortcut nahi mila, sir (ya Shortcuts app khaali hai)."
            : "\(shortcutNames.count) Shortcuts mile, sir. Chalana hai to approve karke chalega."
    }

    func requestRunShortcut(_ name: String) {
        guard shortcutNames.contains(name) else {
            statusLine = "Ye Shortcut list me nahi hai, sir — main sirf system ki list wale naam chalata hoon."
            return
        }
        requestApproval(
            title: "Shortcut \"\(name)\" chalau?",
            detail: "macOS Shortcuts se \"\(name)\" chalega. Uske andar jo actions hain wo aapke banaye hue hain — Jarvis usey badal nahi sakta.",
            confirmLabel: "Chala do") { [weak self] in
            Task { @MainActor in
                let output = await Self.runShortcuts(arguments: ["run", name])
                self?.statusLine = output.isEmpty
                    ? "Shortcut chal gaya, sir: \(name)"
                    : "Shortcut chal gaya, sir: \(name) — \(output.prefix(120))"
                AuditLog.append("WORKFLOW shortcut run (approved): \(name)")
            }
        }
    }

    /// Fixed binary, fixed argument shape — no shell, no interpolation.
    private static func runShortcuts(arguments: [String]) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                process.arguments = arguments
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                do {
                    try process.run()
                    process.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    continuation.resume(
                        returning: String(data: data, encoding: .utf8) ?? "")
                } catch {
                    continuation.resume(returning: "")
                }
            }
        }
    }

    // MARK: Drafting (draft only — no send path exists)

    func composeDraft() {
        let recipient = draftRecipient.trimmingCharacters(in: .whitespaces)
        let context = draftContext.trimmingCharacters(in: .whitespaces)
        let greeting = recipient.isEmpty ? "Hi," : "Hi \(recipient),"
        switch draftKind {
        case .brandCollab:
            draftText = """
            \(greeting)

            Main Jayesh Bablani — actor, writer, director. Instagram par Hindi/Hinglish dost-family comedy banata hoon (@bablani_jayesh), jahan ek reel 1M+ views cross kar chuki hai aur series parts consistently travel karte hain.

            \(context.isEmpty ? "Aapke brand ke liye ek comedy-first reel concept hai mere paas — ad jaisa nahi lagega, skit jaisa lagega, brand usi ke andar naturally fit hoga." : context)

            Chaahein to main concept ek line me bhej dun, ya 10-minute call par samjha dun. Deliverable: 1 reel (60–80s) + story support, posting 6–9pm window me.

            Dhanyavaad,
            Jayesh Bablani
            """
        case .followUp:
            draftText = """
            \(greeting)

            Bas ek chhota sa follow-up — \(context.isEmpty ? "pichhle message par aapke thoughts chahiye the." : context)

            Koi jaldi nahi, bas ye confirm kar dijiye ki baat aage badhayein ya yahin rok dein. Dono jawab theek hain.

            — Jayesh
            """
        case .reschedule:
            draftText = """
            \(greeting)

            Maafi chahta hoon — \(context.isEmpty ? "aaj ka plan thoda shift karna padega." : context)

            Meri taraf se do naye options: kal subah, ya parso shaam 6 baje ke baad. Jo aapko sahi lage, wahi lock karte hain. Takleef ke liye sorry, aur samajhne ke liye shukriya.

            — Jayesh
            """
        case .thankYou:
            draftText = """
            \(greeting)

            Dil se shukriya — \(context.isEmpty ? "aapke support ke liye." : context)

            Aise logon ki wajah se hi ye safar mazedaar hai. Kabhi kuch chahiye ho to bas bol dijiye.

            — Jayesh Bablani
            """
        case .custom:
            draftText = """
            \(greeting)

            \(context.isEmpty ? "[yahan apni baat likho, sir]" : context)

            — Jayesh
            """
        }
        statusLine = "Draft ready, sir. Ye sirf draft hai — copy karke aap khud bhejenge, Jarvis kabhi auto-send nahi karta."
    }

    func copyDraft() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(draftText, forType: .string)
        statusLine = "Draft clipboard par hai, sir. Jahan bhejna hai wahan paste karke aap hi send dabayenge."
    }

    // MARK: Morning briefing scheduler

    var morningBriefingTimeLabel: String {
        var components = DateComponents()
        components.hour = morningBriefingHour
        components.minute = morningBriefingMinute
        let date = Calendar.current.date(from: components) ?? Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en-IN")
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
    }

    /// Coordinator calls this on launch so an enabled schedule survives
    /// restarts. Scheduling is idempotent (same identifier).
    func restoreMorningBriefingSchedule() {
        if morningBriefingEnabled {
            scheduleMorningBriefing()
        }
    }

    func applyMorningBriefingSetting() async {
        if morningBriefingEnabled {
            await requestNotificationAccess()
            scheduleMorningBriefing()
            statusLine = "Morning briefing set, sir — roz \(morningBriefingTimeLabel) par notification aayegi. Mac so raha ho to jaagne par milegi."
        } else {
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(withIdentifiers: [Self.morningNotificationID])
            statusLine = "Morning briefing band, sir."
        }
    }

    private func scheduleMorningBriefing() {
        let content = UNMutableNotificationContent()
        content.title = "Jarvis — Morning Briefing"
        content.body = "Good morning, sir. Aaj ka call sheet ready hai — Jarvis kholiye, briefing compose kar dunga."
        content.sound = .default
        var components = DateComponents()
        components.hour = morningBriefingHour
        components.minute = morningBriefingMinute
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: components, repeats: true)
        let request = UNNotificationRequest(
            identifier: Self.morningNotificationID, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            guard let error else { return }
            Task { @MainActor in
                self?.statusLine = "Morning briefing schedule nahi hui, sir: \(error.localizedDescription)"
            }
        }
        // Honest limit, stated in UI/docs: the notification is a wake-up
        // tap; the fresh briefing composes when Jay opens Jarvis (a
        // background app cannot guarantee live composition at fire time).
    }

    // MARK: Approval plumbing

    func requestApproval(title: String, detail: String,
                         confirmLabel: String, action: @escaping () -> Void) {
        pendingApproval = WorkflowPendingApproval(
            title: title, detail: detail, confirmLabel: confirmLabel, action: action)
    }

    func approvePending() {
        guard let pending = pendingApproval else { return }
        pendingApproval = nil
        AuditLog.append("WORKFLOW approved: \(pending.title)")
        pending.action()
    }

    func cancelPending() {
        if let pending = pendingApproval {
            AuditLog.append("WORKFLOW cancelled: \(pending.title)")
            statusLine = "Cancel kar diya, sir. Kuch nahi hua."
        }
        pendingApproval = nil
    }

    // MARK: Voice commands (CommandRouter offers transcripts here)

    /// Returns a spoken reply, or nil when this is not a workflow intent.
    /// Voice never executes consequential actions directly — it fills the
    /// approval sheet and asks Jay to confirm on screen.
    func handleVoiceCommand(_ transcript: String) -> String? {
        let cmd = transcript.lowercased()
        func remainder(after markers: [String]) -> String? {
            for marker in markers {
                if let range = cmd.range(of: marker) {
                    let tail = String(transcript[range.upperBound...])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !tail.isEmpty { return tail }
                }
            }
            return nil
        }

        if cmd.contains("briefing") || cmd.contains("aaj ka plan")
            || cmd.contains("din ka plan") || cmd.contains("call sheet") {
            Task { await composeBriefing() }
            return "Briefing compose kar raha hoon, sir — calendar, tasks, posting window, sab ke saath."
        }
        if cmd.contains("tasks batao") || cmd.contains("task batao")
            || cmd.contains("kya kaam hai") || cmd.contains("reminders batao") {
            Task { await refreshTasks() }
            let open = todaysTasks()
            return open.isEmpty
                ? "Aaj ke liye koi open task nahi dikh raha, sir. List refresh kar di hai."
                : "Sir, aaj \(open.count) tasks hain. Pehla: \(open[0].title)."
        }
        if let title = remainder(after: ["task add karo ", "reminder lagao ",
                                         "yaad dilao ", "task banao "]) {
            requestApproval(
                title: "Task add karun?",
                detail: "\"\(title)\" Reminders me add hoga (kal subah due). Screen par confirm kijiye.",
                confirmLabel: "Task add karo") { [weak self] in
                let tomorrow = Calendar.current.date(
                    byAdding: .day, value: 1,
                    to: Calendar.current.startOfDay(for: Date()))?
                    .addingTimeInterval(9 * 3600)
                self?.addTask(title: title, due: tomorrow)
            }
            return "Task ready hai, sir — screen par confirm kar dijiye, tabhi add hoga."
        }
        if cmd.contains("checklist") || cmd.contains("shoot ki taiyaari")
            || cmd.contains("shoot ki taiyari") {
            generateChecklist()
            return "Shoot-day checklist ready hai, sir — \(checklist.count) items, \(shootLocation) ke hisaab se."
        }
        if cmd.contains("post kab") || cmd.contains("posting time")
            || cmd.contains("kab post karun") || cmd.contains("kab post karu") {
            buildPostingSchedule()
            return postingRecommendation
        }
        if cmd.contains("downloads organise") || cmd.contains("downloads organize")
            || cmd.contains("files organise") || cmd.contains("files organize")
            || cmd.contains("desktop saaf") {
            scanForOrganisation()
            return statusLine + " Move tabhi hoga jab aap approve karenge."
        }
        if cmd.contains("morning briefing") && (cmd.contains("chalu") || cmd.contains("on karo")) {
            morningBriefingEnabled = true
            Task { await applyMorningBriefingSetting() }
            return "Morning briefing chalu kar raha hoon, sir — roz \(morningBriefingTimeLabel) par."
        }
        if cmd.contains("morning briefing") && (cmd.contains("band") || cmd.contains("off")) {
            morningBriefingEnabled = false
            Task { await applyMorningBriefingSetting() }
            return "Morning briefing band kar di, sir."
        }
        if let topic = remainder(after: ["draft banao ", "email draft ", "message draft "]) {
            draftContext = topic
            composeDraft()
            return "Draft ready hai, sir. Ye sirf draft hai — bhejna aapka kaam, main auto-send kabhi nahi karta."
        }
        return nil
    }
}

// MARK: - View (self-contained, cyan/red HUD theme)

struct WorkflowView: View {
    @ObservedObject var engine: WorkflowEngine
    let theme: ThemeMode

    init(engine: WorkflowEngine, theme: ThemeMode = .jarvis) {
        _engine = ObservedObject(wrappedValue: engine)
        self.theme = theme
    }

    private var primary: Color { theme.primary }
    private var background: Color { theme.background }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                statusBar
                permissionsSection
                briefingSection
                tasksSection
                calendarSection
                checklistSection
                postingSection
                organiseSection
                automationsSection
                draftSection
                morningSection
                honestLimitsSection
            }
            .padding(18)
        }
        .background(background)
        .foregroundStyle(.white)
        .frame(minWidth: 580, minHeight: 640)
        .sheet(item: $engine.pendingApproval) { pending in
            approvalSheet(pending)
        }
        .task {
            engine.refreshAccessStates()
            if engine.calendarAccess == .granted { await engine.refreshCalendar() }
            if engine.remindersAccess == .granted { await engine.refreshTasks() }
            if engine.postingOptions.isEmpty { engine.buildPostingSchedule() }
        }
    }

    // MARK: Header / status / approval

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("WORKFLOW")
                .font(.system(size: 22, weight: .bold, design: .monospaced))
                .foregroundStyle(primary)
            Text("Din ka call sheet — tasks, calendar, shoot checklist, posting window, briefing. Har consequential kaam pehle approval, phir action.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if engine.isWorking { ProgressView().controlSize(.small) }
            Text(engine.statusLine)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(10)
        .background(primary.opacity(0.08))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(primary.opacity(0.45), lineWidth: 1))
        .cornerRadius(8)
    }

    private func approvalSheet(_ pending: WorkflowPendingApproval) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("APPROVAL CHAHIYE, SIR")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(primary)
            Text(pending.title)
                .font(.system(size: 17, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(pending.detail)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button(pending.confirmLabel) { engine.approvePending() }
                    .buttonStyle(.borderedProminent).tint(primary)
                Button("Cancel") { engine.cancelPending() }
                    .buttonStyle(.bordered).tint(.white.opacity(0.8))
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(background)
        .foregroundStyle(.white)
    }

    // MARK: Sections

    private var permissionsSection: some View {
        section("PERMISSIONS (EventKit + notifications)") {
            accessRow("Calendar", engine.calendarAccess.rawValue) {
                Task { await engine.requestCalendarAccess() }
            }
            accessRow("Reminders", engine.remindersAccess.rawValue) {
                Task { await engine.requestRemindersAccess() }
            }
            accessRow("Notifications", engine.notificationAccess) {
                Task { await engine.requestNotificationAccess() }
            }
            Text("Deny ho jaye to: System Settings → Privacy & Security → Calendars / Reminders → Jarvis on. Data Mac par hi rehta hai.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func accessRow(_ name: String, _ state: String,
                           action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Text(name).font(.system(size: 13, weight: .semibold))
                .frame(width: 110, alignment: .leading)
            Text(state).font(.system(size: 12, design: .monospaced))
                .foregroundStyle(state == "Granted" ? .green.opacity(0.9) : .orange.opacity(0.9))
            Spacer()
            Button("Access do / refresh") { action() }
                .buttonStyle(.bordered).tint(primary)
        }
    }

    private var briefingSection: some View {
        section("DAILY BRIEFING (call sheet)") {
            Button("Briefing compose karo") { Task { await engine.composeBriefing() } }
                .buttonStyle(.borderedProminent).tint(primary)
                .disabled(engine.isWorking)
            if !engine.briefingText.isEmpty {
                Text(engine.briefingText)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Copy briefing") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(engine.briefingText, forType: .string)
                }
                .buttonStyle(.bordered).tint(primary)
            }
            Text("Weather/news/trends sirf Brain live layer se aayenge (source label ke saath). Wired na ho to briefing saaf bolti hai — invent kabhi nahi.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tasksSection: some View {
        section("TASKS / REMINDERS") {
            HStack(spacing: 10) {
                TextField("Naya task", text: $engine.newTaskTitle)
                    .textFieldStyle(.roundedBorder)
                DatePicker("", selection: $engine.newTaskDue,
                           displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                Button("Add task") {
                    engine.addTask(title: engine.newTaskTitle, due: engine.newTaskDue)
                    engine.newTaskTitle = ""
                }
                .buttonStyle(.borderedProminent).tint(primary)
                Button("Refresh") { Task { await engine.refreshTasks() } }
                    .buttonStyle(.bordered).tint(primary)
            }
            if engine.tasks.isEmpty {
                Text("Koi open task nahi — ya Reminders access baaki hai.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            } else {
                ForEach(engine.tasks.prefix(12)) { task in
                    HStack(spacing: 10) {
                        Button {
                            engine.completeTask(task)
                        } label: {
                            Image(systemName: "circle").foregroundStyle(primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Complete \(task.title)")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.title).font(.system(size: 13))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(task.dueDate.map {
                                "Due \($0.formatted(date: .abbreviated, time: .shortened)) · \(task.listName)"
                            } ?? task.listName)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    private var calendarSection: some View {
        section("CALENDAR (agle 7 din)") {
            Button("Calendar refresh") { Task { await engine.refreshCalendar() } }
                .buttonStyle(.bordered).tint(primary)
            if engine.calendarItems.isEmpty {
                Text("Kuch nahi dikh raha — calendar khaali hai ya access baaki hai.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            } else {
                ForEach(engine.calendarItems.prefix(12)) { item in
                    HStack(spacing: 10) {
                        Text(item.start.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(primary)
                            .frame(width: 150, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.system(size: 13))
                                .fixedSize(horizontal: false, vertical: true)
                            if !item.location.isEmpty {
                                Text(item.location).font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    private var checklistSection: some View {
        section("SHOOT-DAY CHECKLIST") {
            HStack(spacing: 10) {
                TextField("Location", text: $engine.shootLocation)
                    .textFieldStyle(.roundedBorder)
                TextField("Cast", text: $engine.shootCast)
                    .textFieldStyle(.roundedBorder)
                TextField("Format", text: $engine.shootFormat)
                    .textFieldStyle(.roundedBorder)
                Toggle("Outdoor", isOn: $engine.shootOutdoor)
                    .toggleStyle(.checkbox)
            }
            HStack(spacing: 10) {
                Button("Checklist banao") { engine.generateChecklist() }
                    .buttonStyle(.borderedProminent).tint(primary)
                if !engine.checklistProgress.isEmpty {
                    Text(engine.checklistProgress)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(primary)
                }
            }
            ForEach(engine.checklist) { item in
                HStack(alignment: .top, spacing: 10) {
                    Button {
                        engine.toggleChecklistItem(item)
                    } label: {
                        Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Toggle \(item.text)")
                    Text(item.section.uppercased())
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(primary)
                        .frame(width: 82, alignment: .leading)
                    Text(item.text)
                        .font(.system(size: 12))
                        .strikethrough(item.isDone)
                        .foregroundStyle(item.isDone ? .white.opacity(0.45) : .white)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
            }
        }
    }

    private var postingSection: some View {
        section("POSTING SCHEDULE — 6–9pm IST window") {
            Button("Aaj ke options banao") { engine.buildPostingSchedule() }
                .buttonStyle(.bordered).tint(primary)
            ForEach(engine.postingOptions) { option in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(option.timeLabel).font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Text("\(option.score)/100 · confidence \(Int(option.confidence * 100))%")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.7))
                        Button("Reminder lagao") { engine.requestPostingReminder(option) }
                            .buttonStyle(.bordered).tint(primary)
                    }
                    ForEach(option.pros, id: \.self) { pro in
                        Text("+ \(pro)").font(.system(size: 11)).foregroundStyle(.green.opacity(0.9))
                    }
                    ForEach(option.cons, id: \.self) { con in
                        Text("− \(con)").font(.system(size: 11)).foregroundStyle(.orange.opacity(0.9))
                    }
                }
                .padding(.vertical, 3)
                Divider().background(primary.opacity(0.2))
            }
            if !engine.postingRecommendation.isEmpty {
                Text(engine.postingRecommendation)
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var organiseSection: some View {
        section("FILE ORGANISATION — propose, approve, move, undo") {
            HStack(spacing: 10) {
                Button("Downloads + Desktop scan karo") { engine.scanForOrganisation() }
                    .buttonStyle(.borderedProminent).tint(primary)
                if !engine.fileProposals.isEmpty {
                    Button("Selected move karo (approval ke baad)") {
                        engine.requestExecuteOrganisation()
                    }
                    .buttonStyle(.bordered).tint(primary)
                }
                if engine.canUndoMoves {
                    Button("Undo last moves") { engine.undoOrganisation() }
                        .buttonStyle(.bordered).tint(.orange)
                }
            }
            Text("Sirf top-level files, categories ke hisaab se ~/Documents/Jarvis Organised me. Overwrite kabhi nahi, delete kabhi nahi.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
            ForEach(engine.fileProposals.prefix(30)) { proposal in
                HStack(spacing: 10) {
                    Toggle("", isOn: Binding(
                        get: { proposal.isSelected },
                        set: { _ in engine.toggleProposal(proposal) }))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(proposal.name).font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("\(proposal.displaySize) → \(proposal.category) · \(proposal.reason)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
            }
            if engine.fileProposals.count > 30 {
                Text("…aur \(engine.fileProposals.count - 30) proposals (selected sab move honge approval par).")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private var automationsSection: some View {
        section("AUTOMATIONS — approval ke baad hi") {
            ForEach(WorkflowEngine.appSetPresets) { set in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(set.name).font(.system(size: 13, weight: .semibold))
                        Text("\(set.appNames.joined(separator: ", ")) — \(set.purpose)")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Kholun?") { engine.requestRunAppSet(set) }
                        .buttonStyle(.bordered).tint(primary)
                }
            }
            HStack(spacing: 10) {
                TextField("Custom apps (comma se)", text: $engine.customAppSetText)
                    .textFieldStyle(.roundedBorder)
                Button("Custom set kholun?") { engine.requestRunCustomAppSet() }
                    .buttonStyle(.bordered).tint(primary)
            }
            Divider().background(primary.opacity(0.25))
            HStack(spacing: 10) {
                Text("SHORTCUTS").font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(primary)
                Button("List lao") { Task { await engine.refreshShortcuts() } }
                    .buttonStyle(.bordered).tint(primary)
            }
            if engine.shortcutNames.isEmpty {
                Text("List khaali hai — 'List lao' dabaiye. Sirf system ki list wale Shortcuts, approval ke baad, chal sakte hain.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(engine.shortcutNames, id: \.self) { name in
                    HStack {
                        Text(name).font(.system(size: 12))
                        Spacer()
                        Button("Chalau?") { engine.requestRunShortcut(name) }
                            .buttonStyle(.bordered).tint(primary)
                    }
                }
            }
        }
    }

    private var draftSection: some View {
        section("EMAIL / MESSAGE DRAFT — draft only, auto-send kabhi nahi") {
            Picker("Draft type", selection: $engine.draftKind) {
                ForEach(WorkflowDraftKind.allCases) { Text($0.label).tag($0) }
            }
            TextField("Recipient ka naam", text: $engine.draftRecipient)
                .textFieldStyle(.roundedBorder)
            TextField("Context (brand, baat, wajah…)", text: $engine.draftContext, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...3)
            Button("Draft banao") { engine.composeDraft() }
                .buttonStyle(.borderedProminent).tint(primary)
            if !engine.draftText.isEmpty {
                Text(engine.draftText)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Copy draft (send aap karenge)") { engine.copyDraft() }
                    .buttonStyle(.bordered).tint(primary)
            }
        }
    }

    private var morningSection: some View {
        section("MORNING BRIEFING SCHEDULER") {
            Toggle("Roz morning briefing notification", isOn: $engine.morningBriefingEnabled)
                .toggleStyle(.switch).tint(primary)
            HStack(spacing: 12) {
                Stepper("Hour: \(engine.morningBriefingHour)",
                        value: $engine.morningBriefingHour, in: 0...23)
                Stepper("Minute: \(engine.morningBriefingMinute)",
                        value: $engine.morningBriefingMinute, in: 0...55, step: 5)
                Text(engine.morningBriefingTimeLabel)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(primary)
                Spacer()
                Button("Apply karo") { Task { await engine.applyMorningBriefingSetting() } }
                    .buttonStyle(.borderedProminent).tint(primary)
            }
            Text("Notification time par aayegi; fresh briefing Jarvis kholte hi compose hogi (background me live compose ki guarantee macOS nahi deta — ye limit saaf hai). Mac so raha ho to notification jaagne par milegi.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var honestLimitsSection: some View {
        section("HONEST LIMITS") {
            Text("Sir, 'duniya ka absolute best' koi free local tool guarantee nahi kar sakta. Ye best free local stack hai: asli Calendar/Reminders, approval-gated automation, options ke saath recommendation, aur jahan live data nahi wahan saaf 'not wired'. Scores heuristic hain, vaade nahi.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Building blocks

    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(primary)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(primary.opacity(0.35), lineWidth: 1))
        .cornerRadius(10)
    }
}
