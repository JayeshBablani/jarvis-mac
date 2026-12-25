// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis
//
// v0.5.0 — decluttered, live, voice-first HUD (Jay's feedback: the old HUD
// was cluttered, with too many top swipe mode tabs, and needed manual
// refresh). Now: ONE screen. Arc reactor centre, minimal live status rail,
// conversation stream, contextual cards only when something needs Jay, one
// bottom command bar (typed + mic), and ONE "Studios" button that opens a
// drawer holding every existing studio view. No top tab swipe, no refresh
// button — everything below auto-updates on timers.
//
// Live data: LiveState.shared is observed (@ObservedObject) and is the
// single clock source (live.clockText / live.dateText, republished every
// second). There is deliberately NO view-local Timer/@State clock: a
// Timer.publish stored in the View struct gets reset by republishes,
// which froze the old clock. The local battery/storage probe and the
// calendar re-read are driven off live.tickCount instead. Downloads,
// next event and learning proposals come from the existing shared stores.
//
// v0.6.3 (Jay: font too big): balanced type at the Medium setting —
// body ~13pt, conversation 14pt, headings 15–17pt, clock 24pt — with a
// Small/Medium/Large setting (Settings → Font size) scaling every HUD
// font via hudFont(_:weight:design:) below. Also: Setup / Downloads is
// no longer a sheet inside this window; it opens its own normal window
// (see JarvisApp), and this HUD window itself is back at the normal
// window level (see WindowConfigurator) so other apps open freely.
//
// v0.5.4 recording fixes: readable type everywhere, fewer/larger rail
// cards with secondary panels
// collapsed by default, and the conversation collapses consecutive
// identical entries — including a repeated two-entry exchange (the
// unrecognized/apology loop) — into one group with a xN badge, capped
// at the latest 30 groups and auto-scrolled to the newest entry.
//
// Voice reachability is preserved exactly: CommandRouter and the menu bar
// set `state.hudMode` (e.g. "Jarvis, edit studio kholo"), and this view
// observes that and opens the Studios drawer on the matching studio.
// Closing the drawer returns hudMode to .command.

import AppKit
import Combine
import SwiftUI

// MARK: - HUD root

struct HUDView: View {
    @ObservedObject var state: AppState
    @ObservedObject var voice: VoiceEngine
    let router: CommandRouter

    // Existing shared stores, observed read-only for live panels/cards.
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var workflow = WorkflowEngine.shared
    @ObservedObject private var learning = LearningStore.shared
    @ObservedObject private var delegation = AppDelegationRouter.shared
    // Observed so clock-adjacent live values (battery/storage/front app)
    // repaint the HUD the moment LiveState publishes them.
    @ObservedObject private var live = LiveState.shared

    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @State private var commandText: String = ""
    @FocusState private var commandFieldFocused: Bool

    // Studios drawer
    @State private var showStudios: Bool = false
    @State private var selectedStudio: HUDMode = .editStudio

    // Live panel state (auto-updated; no manual refresh anywhere).
    // Clock/front-app come from LiveState, never view-local state.
    @State private var batteryPercent: Int? = nil
    @State private var batteryCharging: Bool = false
    @State private var storageFreeGB: Double = 0
    @State private var storageTotalGB: Double = 0
    @State private var lastUpdated: Date? = nil
    @State private var tickCount: Int = 0

    // Declutter: secondary panels start collapsed; the download status
    // card can be dismissed for the current set of active downloads.
    @State private var showDelegationDetails: Bool = false
    @State private var showTryBolo: Bool = false
    @State private var showAllContextCards: Bool = false
    @State private var dismissedDownloadKey: String? = nil

    private var theme: ThemeMode { state.theme }

    /// Font-size setting (Small/Medium/Large, default Medium). Every
    /// explicit HUD font goes through hudFont so the setting scales the
    /// whole HUD; the same scale is published into the environment
    /// (jarvisFontScale + dynamicTypeSize) for subviews and the Studios
    /// sheet. Base sizes below are the Medium values.
    private var fontScale: CGFloat { state.settings.fontSize.scale }

    private func hudFont(_ size: CGFloat,
                         weight: Font.Weight = .regular,
                         design: Font.Design = .default) -> Font {
        .system(size: size * fontScale, weight: weight, design: design)
    }

    var body: some View {
        // GeometryReader drives every width/height below, so the layout
        // adapts instead of clipping: rails take a clamped share of the
        // window, the centre column is flexible with layout priority,
        // the reactor scales with the window, and the left rail scrolls.
        // Header (top) and command bar + footer (bottom) are outside the
        // flexible middle row, so they are always visible.
        GeometryReader { geo in
            // Rail widths: proportional, clamped. 900pt window -> 200/260,
            // 1280 -> 240/346, 1512+ -> 240/348 (caps).
            let leftWidth = min(240, max(200, geo.size.width * 0.20))
            let rightWidth = min(348, max(260, geo.size.width * 0.27))
            // Reactor: reserve ~380pt of height for header, command bar,
            // footer and the transcript/reply text, so it scales down at
            // small heights instead of pushing anything off-screen.
            // 900x600 -> 220, 1280x800 -> 333, 1512x982 -> 340 (cap).
            let reservedHeight: CGFloat = 380
                + (state.pendingConfirmation == nil ? 0 : 90)
                + (voice.isMuted ? 74 : 0)
            let reactorSize = min(340, max(180, min(geo.size.width * 0.26,
                                                    geo.size.height - reservedHeight)))
            let compactCentre = geo.size.height < 720
                || state.pendingConfirmation != nil
                || voice.isMuted
            ZStack {
                backdrop
                    // First-run sheet hangs off the backdrop so it never
                    // fights the Studios sheet attached to the root below.
                    .sheet(isPresented: firstRunBinding) {
                        FirstRunSetupView {
                            state.settings.setupCompleted = true
                            state.saveSettings()
                        }
                        .frame(minWidth: 720, minHeight: 560)
                    }

                VStack(spacing: 10) {
                    header

                    if voice.isMuted {
                        mutedBanner
                    }

                    if let pending = state.pendingConfirmation {
                        confirmationBanner(pending)
                    }

                    HStack(alignment: .top, spacing: 14) {
                        // Left rail scrolls vertically: its cards can
                        // never push the header/command bar off-screen.
                        ScrollView(.vertical, showsIndicators: false) {
                            statusRail
                        }
                        .frame(width: leftWidth)

                        centreColumn(reactorSize: reactorSize, compact: compactCentre)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .layoutPriority(1)

                        rightColumn
                            .frame(width: rightWidth)
                    }
                    .frame(maxHeight: .infinity)

                    commandBar
                    footerNote
                }
                .padding(.horizontal, 16)
                // Respect the (transparent) titlebar / safe area, with a
                // floor so the header never sits under the traffic lights.
                .padding(.top, max(14, geo.safeAreaInsets.top + 6))
                .padding(.bottom, max(12, geo.safeAreaInsets.bottom + 6))
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .preferredColorScheme(.dark)
        .background(WindowConfigurator())
        // Font scale for subviews (HUDPanel) and, placed before .sheet,
        // inherited by the Studios sheet's semantic fonts too.
        .environment(\.jarvisFontScale, fontScale)
        .environment(\.dynamicTypeSize, state.settings.fontSize.dynamicTypeSize)
        .sheet(isPresented: $showStudios, onDismiss: {
            // Drawer closed: back to the single voice-first screen.
            if state.hudMode != .command { state.hudMode = .command }
        }) {
            studiosDrawer
                .frame(minWidth: 900, minHeight: 600)
        }
        .onAppear {
            tick(forceProbe: true)
            // Voice may have set a studio before the HUD opened. Setup
            // is the exception: it opens its own normal window, never
            // the Studios sheet.
            if state.hudMode == .setup {
                openSetupWindow()
            } else if state.hudMode != .command {
                selectedStudio = state.hudMode
                showStudios = true
            }
        }
        .onChange(of: state.hudMode) { _, mode in
            // Voice ("edit studio kholo") lands here: open the drawer on
            // that studio. "Setup kholo" (CommandRouter sets .setup)
            // opens the separate Setup window instead.
            if mode == .setup {
                openSetupWindow()
                return
            }
            // v0.9.4: returning to HUD closes Studios hands-free;
            // Jay never has to touch the MacBook to get back.
            guard mode != .command else { showStudios = false; return }
            selectedStudio = mode
            showStudios = true
        }
        // Probe cadence driven by LiveState's 1s tick — no view-local timer.
        .onChange(of: live.tickCount) { _, _ in tick() }
    }

    private var firstRunBinding: Binding<Bool> {
        Binding(
            get: { !state.settings.setupCompleted },
            set: { presented in
                if !presented {
                    state.settings.setupCompleted = true
                    state.saveSettings()
                }
            }
        )
    }

    // MARK: Live updates (driven by live.tickCount — Jay never refreshes)

    private func tick(forceProbe: Bool = false) {
        tickCount += 1

        // Battery + storage probe every 30s (30 LiveState ticks), off the
        // main thread.
        // Deliberately NOT HealthModule.refresh: that logs and replies, so
        // calling it on a timer would spam the conversation stream.
        if forceProbe || tickCount % 30 == 0 {
            Task { @MainActor in
                let probe = await Task.detached(priority: .utility) {
                    (battery: Self.probeBattery(), storage: HealthModule.storage())
                }.value
                if let percent = probe.battery.percent {
                    batteryPercent = percent
                    batteryCharging = probe.battery.charging
                }
                if probe.storage.totalGB > 0 {
                    storageFreeGB = probe.storage.freeGB
                    storageTotalGB = probe.storage.totalGB
                }
                lastUpdated = Date()
            }
        }

        // Next-event panel: re-read the calendar every 2 min (120 ticks),
        // but only if Jay already granted access in Workflow — never
        // prompt from here.
        // v0.9.5: re-read grant status live (Settings may have
        // changed while running), then calendar if granted.
        if forceProbe || tickCount % 30 == 0 {
            workflow.refreshAccessStates()
        }
        if (forceProbe || tickCount % 120 == 0) && workflow.calendarAccess == .granted {
            Task { @MainActor in await workflow.refreshCalendar() }
        }
    }

    /// Lightweight battery read (pmset only; HealthModule.battery() also
    /// runs system_profiler, which is too slow for a 30s timer).
    private nonisolated static func probeBattery() -> (percent: Int?, charging: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "batt"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return (nil, false)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        var percent: Int? = nil
        if let range = text.range(of: #"(\d+)%"#, options: .regularExpression) {
            percent = Int(text[range].dropLast())
        }
        let lower = text.lowercased()
        // Careful: "discharging" contains "charging".
        let charging = lower.contains("; charging") || lower.contains("finishing charge")
        return (percent, charging)
    }

    // MARK: Header — slim, no mode tabs

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(theme.displayName.uppercased())  //  HUD")
                    .font(hudFont(17, weight: .bold, design: .monospaced))
                    .tracking(3)
                    .foregroundStyle(theme.primary)
                    .lineLimit(1)
                Text("VOICE-FIRST — MACBOOK AIR M5")
                    .font(hudFont(12.5, weight: .medium, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)
            statePill

            // The ONE door to every studio.
            Button {
                if state.hudMode != .command && state.hudMode != .setup {
                    selectedStudio = state.hudMode
                }
                showStudios = true
            } label: {
                Label("Studios", systemImage: "square.grid.2x2")
                    .font(hudFont(13, weight: .semibold, design: .monospaced))
            }
            .buttonStyle(.borderedProminent)
            .tint(theme.secondary)
            .help("Edit, Photo, Assets, Brain, Creative, Learning, Workflow, YT Learn, Setup — ya bolo: “\(state.settings.wakePhrase), edit studio kholo”")

            // Subtle voice state when unmuted (voice + text both on);
            // red mic-slash when muted, alongside the banner below.
            Button {
                voice.toggleMute()
            } label: {
                Label(voice.isMuted ? "MUTED" : "Mute",
                      systemImage: voice.isMuted
                        ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(hudFont(13, weight: .bold, design: .monospaced))
                    .foregroundStyle(voice.isMuted
                                     ? Color(red: 1.0, green: 0.3, blue: 0.22)
                                     : .white.opacity(0.85))
            }
            .help(voice.isMuted
                  ? "Muted hai — unmute: Cmd+Option+M"
                  : "Voice on hai (voice + text) — mute: Cmd+Option+M")

            Button {
                state.settings.theme = theme == .jarvis ? .ultron : .jarvis
                state.saveSettings()
            } label: {
                Image(systemName: theme == .jarvis ? "flame" : "atom")
            }
            .help(theme == .jarvis ? "Switch to Ultron theme" : "Switch to Jarvis theme")

            Button {
                openSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .help("Settings")
        }
        .buttonStyle(.bordered)
        .tint(theme.primary)
    }

    private var statePill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(stateColor)
                .frame(width: 8, height: 8)
                .shadow(color: stateColor, radius: 4)
            Text(voice.isSpeechPaused ? "PAUSED — BOLO CONTINUE"
                 : voice.isMuted ? "MUTED — TEXT ONLY"
                 : voice.inConversation ? "IN CONVERSATION"
                 : "WAITING FOR JARVIS")
                .font(hudFont(12.5, weight: .semibold, design: .monospaced))
                .tracking(1.5)
                .foregroundStyle(stateColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(stateColor.opacity(0.12)))
        .overlay(Capsule().stroke(stateColor.opacity(0.5), lineWidth: 1))
    }

    /// Prominent mute state: shown whenever VoiceEngine is muted, so Jay
    /// never talks to a deaf Jarvis wondering why nothing happens.
    private var mutedBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "mic.slash.fill")
                .font(hudFont(17, weight: .semibold))
                .foregroundStyle(Color(red: 1.0, green: 0.3, blue: 0.22))
            VStack(alignment: .leading, spacing: 2) {
                Text("MUTED — sirf text replies")
                    .font(hudFont(15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Unmute: bolna shuru karo / Cmd+Option+M")
                    .font(hudFont(13, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
            }
            Spacer(minLength: 8)
            Button("Unmute") { voice.setMuted(false) }
                .font(hudFont(13, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.85, green: 0.2, blue: 0.15))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12)
            .fill(Color(red: 1.0, green: 0.25, blue: 0.18).opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .stroke(Color(red: 1.0, green: 0.3, blue: 0.22).opacity(0.7), lineWidth: 1.5))
        .accessibilityLabel("Muted. Sirf text replies. Unmute: Cmd+Option+M")
    }

    private var stateColor: Color {
        if voice.isMuted { return Color(red: 1.0, green: 0.3, blue: 0.22) }
        if voice.inConversation { return Color(red: 0.2, green: 1.0, blue: 0.55) }
        switch state.assistantState {
        case .confirming: return Color(red: 1.0, green: 0.62, blue: 0.05)
        default: return theme.primary
        }
    }

    private var backdrop: some View {
        ZStack {
            LinearGradient(
                colors: [theme.background, theme.background.opacity(0.85), .black],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [theme.primary.opacity(0.16), .clear],
                center: UnitPoint(x: 0.5, y: 0.42),
                startRadius: 40,
                endRadius: 560
            )
            GridBackdrop(color: theme.primary.opacity(0.05))
        }
        .ignoresSafeArea()
    }

    // MARK: Left rail — minimal live status (auto-updating)

    private var statusRail: some View {
        VStack(spacing: 12) {
            // Clock — LiveState's published clockText/dateText (1s tick).
            // Fallbacks only cover the instant before LiveState starts.
            HUDPanel(title: "Time", theme: theme) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(live.clockText.isEmpty
                         ? live.now.formatted(.dateTime.hour().minute().second())
                         : live.clockText)
                        .font(hudFont(24, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(live.dateText.isEmpty
                         ? live.now.formatted(.dateTime.weekday(.wide).day().month(.wide))
                         : live.dateText)
                        .font(hudFont(13, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }

            // One combined Mac card instead of three dense panels.
            HUDPanel(title: "Mac", theme: theme) {
                VStack(alignment: .leading, spacing: 10) {
                    statusRow(icon: batteryIcon, title: "Battery",
                              value: batteryValueText, fraction: batteryFraction,
                              color: batteryColor)
                    Divider().overlay(.white.opacity(0.12))
                    statusRow(icon: "internaldrive", title: "Storage",
                              value: storageValueText, fraction: storageFraction,
                              color: storageColor)
                    Divider().overlay(.white.opacity(0.12))
                    statusRow(icon: "macwindow", title: "Front app",
                              value: effectiveFrontAppName, fraction: nil,
                              color: theme.primary)
                }
            }

            // Next event — tap opens Workflow in the drawer.
            Button { openStudio(.workflow) } label: {
                HUDPanel(title: "Next event", theme: theme) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(nextEventTitle)
                            .font(hudFont(14, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.92))
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        Text(nextEventDetail)
                            .font(hudFont(13, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.6))
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)

            // Downloads — one small status line (plus meter while active),
            // never a dominating banner. Tap opens Setup Centre.
            Button { openStudio(.setup) } label: {
                HUDPanel(title: "Downloads", theme: theme) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle")
                                .font(hudFont(15))
                                .foregroundStyle(theme.primary)
                            Text(downloads.pendingConfirmation != nil
                                 ? "1 install confirm karna hai"
                                 : live.downloadSummaryText)
                                .font(hudFont(13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.92))
                                .multilineTextAlignment(.leading)
                                .lineLimit(3)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(hudFont(12.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.4))
                        }
                        if let progress = activeDownloadProgress {
                            meterBar(fraction: progress, color: theme.primary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)

            // App delegation is secondary detail: collapsed by default.
            collapsiblePanel(title: "Kaam kahan hoga",
                             isExpanded: $showDelegationDetails) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Edit → \(delegation.preferredLabel(category: .videoEdit, settings: state.settings))")
                        .font(hudFont(13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.92))
                    Text("Photo → \(delegation.preferredLabel(category: .photoEdit, settings: state.settings))")
                        .font(hudFont(13, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.78))
                    Text(delegation.isWatchingExports
                         ? "Export watch: ON\(delegation.lastExportDetected.isEmpty ? "" : " · \(delegation.lastExportDetected)")"
                         : delegation.statusLine)
                        .font(hudFont(12.5, design: .monospaced))
                        .foregroundStyle(theme.primary.opacity(0.9))
                        .lineLimit(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)
        }
    }

    /// Secondary panel that starts collapsed, styled like HUDPanel.
    private func collapsiblePanel<Content: View>(
        title: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        // DisclosureGroup's content closure is escaping; evaluate the
        // non-escaping @ViewBuilder parameter first (v0.6.3 M5 fix).
        let builtContent = content()
        return DisclosureGroup(isExpanded: isExpanded) {
            builtContent
                .padding(.top, 8)
        } label: {
            Text(title.uppercased())
                .font(hudFont(12.5, weight: .bold, design: .monospaced))
                .tracking(1.5)
                .foregroundStyle(theme.primary)
        }
        .tint(theme.primary)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(theme.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(theme.primary.opacity(0.32), lineWidth: 1)
        )
    }

    private func statusRow(icon: String, title: String, value: String,
                           fraction: Double?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(hudFont(15))
                    .foregroundStyle(color)
                    .frame(width: 22)
                Text(title)
                    .font(hudFont(13, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 4)
                Text(value)
                    .font(hudFont(14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if let fraction {
                meterBar(fraction: fraction, color: color)
            }
        }
    }

    private func meterBar(fraction: Double, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.10))
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * min(max(fraction, 0), 1))
                    .shadow(color: color.opacity(0.8), radius: 3)
            }
        }
        .frame(height: 7)
    }

    // Battery: live probe, falling back to the last health scan.
    private var effectiveBatteryPercent: Int? {
        batteryPercent ?? live.battery.percent ?? state.health.battery.percent
    }
    private var effectiveBatteryCharging: Bool {
        if batteryPercent != nil { return batteryCharging }
        if live.battery.percent != nil { return live.battery.isCharging }
        return state.health.battery.isCharging
    }
    private var effectiveFrontAppName: String {
        live.frontAppName.isEmpty ? "—" : live.frontAppName
    }
    private var batteryValueText: String {
        guard let percent = effectiveBatteryPercent else { return "—" }
        return effectiveBatteryCharging ? "\(percent)% · charging" : "\(percent)%"
    }
    private var batteryFraction: Double? {
        effectiveBatteryPercent.map { Double($0) / 100 }
    }
    private var batteryIcon: String {
        guard let percent = effectiveBatteryPercent else { return "battery.0percent" }
        if effectiveBatteryCharging { return "battery.100percent.bolt" }
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
    private var batteryColor: Color {
        guard let percent = effectiveBatteryPercent else { return theme.primary }
        if percent <= 15 && !effectiveBatteryCharging {
            return Color(red: 1.0, green: 0.25, blue: 0.2)
        }
        if percent <= 30 && !effectiveBatteryCharging {
            return Color(red: 1.0, green: 0.65, blue: 0.1)
        }
        return theme.primary
    }

    // Storage: live probe, falling back to the last health scan.
    private var effectiveStorage: (freeGB: Double, totalGB: Double) {
        if storageTotalGB > 0 { return (storageFreeGB, storageTotalGB) }
        if live.storage.totalGB > 0 { return (live.storage.freeGB, live.storage.totalGB) }
        return (state.health.storage.freeGB, state.health.storage.totalGB)
    }
    private var storageValueText: String {
        let storage = effectiveStorage
        guard storage.totalGB > 0 else { return "—" }
        return String(format: "%.0f GB free", storage.freeGB)
    }
    private var storageFraction: Double? {
        let storage = effectiveStorage
        guard storage.totalGB > 0 else { return nil }
        return max(0, min(1, (storage.totalGB - storage.freeGB) / storage.totalGB))
    }
    private var storageColor: Color {
        (storageFraction ?? 0) > 0.85
            ? Color(red: 1.0, green: 0.45, blue: 0.1)
            : theme.primary
    }

    // Downloads summary from the existing DownloadManager.
    private var activeDownloadProgress: Double? {
        let progresses: [Double] = downloads.states.values.compactMap { downloadState in
            if case .downloading(let progress) = downloadState { return progress }
            return nil
        }
        guard !progresses.isEmpty else { return nil }
        return progresses.reduce(0, +) / Double(progresses.count)
    }
    /// Identity of the current active-download set. Dismissing the
    /// download status card hides it until this set changes (a download
    /// finishes or a different one starts) — progress % alone never
    /// brings a dismissed card back.
    private var activeDownloadKey: String? {
        let ids = downloads.states.compactMap { id, downloadState -> String? in
            if case .downloading = downloadState { return id }
            return nil
        }.sorted()
        return ids.isEmpty ? nil : ids.joined(separator: ",")
    }

    // Next event from Workflow's calendar items (already-granted access).
    private var nextEvent: WorkflowCalendarItem? {
        workflow.calendarItems
            .filter { $0.start >= live.now }
            .sorted { $0.start < $1.start }
            .first
    }
    private var nextEventTitle: String {
        if let event = nextEvent { return event.title }
        return workflow.calendarAccess == .granted ? "Kuch scheduled nahi" : "Calendar off hai"
    }
    private var nextEventDetail: String {
        if let event = nextEvent {
            let when = event.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            return event.location.isEmpty ? when : "\(when) · \(event.location)"
        }
        return workflow.calendarAccess == .granted
            ? "Agle 7 din clear, sir."
            : "Workflow studio se connect karo →"
    }

    // MARK: Centre — reactor, heard, reply

    private func centreColumn(reactorSize: CGFloat, compact: Bool) -> some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)

            ReactorView(assistantState: state.assistantState, theme: theme)
                .frame(width: reactorSize, height: reactorSize)

            Text(voice.status.label)
                .font(hudFont(14, weight: .bold, design: .monospaced))
                .tracking(3)
                .foregroundStyle(stateColor)

            VStack(spacing: 6) {
                Text(!voice.partialTranscript.isEmpty
                     ? "“\(voice.partialTranscript)”"
                     : state.transcript.isEmpty
                     ? "Bolo “\(state.settings.wakePhrase)” aur command do, sir."
                     : "“\(state.transcript)”")
                    .font(hudFont(14, design: .rounded))
                    .foregroundStyle(state.transcript.isEmpty
                                     ? .white.opacity(0.45) : .white.opacity(0.92))
                    .multilineTextAlignment(.center)
                    .lineLimit(compact ? 1 : 2)
                    .minimumScaleFactor(0.85)
                    .textSelection(.enabled)

                Text(state.lastReply)
                    .font(hudFont(15, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                    .multilineTextAlignment(.center)
                    .lineLimit(compact ? 2 : 4)
                    .minimumScaleFactor(0.85)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: 460)

            Spacer(minLength: 0)
        }
    }

    // MARK: Right column — conversation stream + contextual cards

    private var rightColumn: some View {
        VStack(spacing: 10) {
            conversationPanel
                .frame(maxHeight: .infinity)
                .layoutPriority(1)
            contextualCards
        }
        .frame(maxHeight: .infinity)
    }

    /// One rendered conversation group: a single entry, or a repeated
    /// exchange (1-2 entries) shown once with a repeat count.
    private struct CollapsedLogGroup: Identifiable {
        let entries: [LogEntry]
        let repeatCount: Int
        // Entries is never empty (collapse only builds groups from a
        // non-empty slice), so the first entry's id is a stable identity
        // that survives the repeat count growing.
        var id: UUID { entries[0].id }
    }

    /// Collapse consecutive identical entries, including a repeated
    /// two-entry exchange (Jay "unrecognized" / Jarvis apology, looped),
    /// into one group. Identity is speaker + normalised text; timestamps
    /// are ignored. Rendering-only: state.log itself is untouched.
    private static func collapseLog(_ log: [LogEntry]) -> [CollapsedLogGroup] {
        func normalised(_ entry: LogEntry) -> String {
            entry.speaker + "\u{1}" + entry.text
                .lowercased()
                .split(whereSeparator: { $0.isWhitespace })
                .joined(separator: " ")
        }
        var groups: [CollapsedLogGroup] = []
        var index = 0
        while index < log.count {
            var blockSize = 1
            var repeats = 1
            // Try a 2-entry exchange first, then a single repeated entry.
            for candidate in [2, 1] where index + candidate <= log.count {
                var count = 1
                while index + (count + 1) * candidate <= log.count,
                      (0..<candidate).allSatisfy({
                          normalised(log[index + $0])
                              == normalised(log[index + count * candidate + $0])
                      }) {
                    count += 1
                }
                if count > 1 {
                    blockSize = candidate
                    repeats = count
                    break
                }
            }
            groups.append(CollapsedLogGroup(
                entries: Array(log[index..<(index + blockSize)]),
                repeatCount: repeats))
            index += blockSize * repeats
        }
        return groups
    }

    private static let maxVisibleLogGroups = 30
    private static let conversationBottomID = "conversation-bottom"

    private var conversationPanel: some View {
        let allGroups = Self.collapseLog(state.log)
        let visibleGroups = Array(allGroups.suffix(Self.maxVisibleLogGroups))
        let hiddenCount = allGroups.count - visibleGroups.count
        return HUDPanel(title: "Conversation", theme: theme) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if visibleGroups.isEmpty {
                            Text("No commands yet. Your wish is my command, sir.")
                                .font(hudFont(13, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        if hiddenCount > 0 {
                            Text("Earlier conversation hidden — latest \(Self.maxVisibleLogGroups) shown")
                                .font(hudFont(12.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        ForEach(visibleGroups) { group in
                            conversationGroup(group)
                        }
                        // Bottom sentinel: scrolling here works even when
                        // the newest entry collapsed into an existing
                        // group (same group id, only the badge changed).
                        Color.clear
                            .frame(height: 1)
                            .id(Self.conversationBottomID)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear {
                    DispatchQueue.main.async {
                        proxy.scrollTo(Self.conversationBottomID, anchor: .bottom)
                    }
                }
                // Keyed on the newest entry's id, not the count: the log
                // is capped, so count can stay flat while entries arrive.
                .onChange(of: state.log.last?.id) { _, _ in
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(Self.conversationBottomID, anchor: .bottom)
                    }
                }
            }
            .frame(minHeight: 120, maxHeight: .infinity)
        }
    }

    private func conversationGroup(_ group: CollapsedLogGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if group.repeatCount > 1 {
                HStack(spacing: 8) {
                    Text("×\(group.repeatCount)")
                        .font(hudFont(12.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(theme.primary.opacity(0.16)))
                        .overlay(Capsule().stroke(theme.primary.opacity(0.55), lineWidth: 1))
                    Text("same exchange repeated")
                        .font(hudFont(12.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer(minLength: 0)
                }
            }
            ForEach(group.entries) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(entry.speaker)
                            .font(hudFont(12.5, weight: .bold, design: .monospaced))
                            .tracking(1)
                            .foregroundStyle(speakerColor(entry.speaker))
                        Text(entry.date.formatted(date: .omitted, time: .shortened))
                            .font(hudFont(12.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    Text(entry.text)
                        .font(hudFont(14, design: .rounded))
                        .lineSpacing(2)
                        .foregroundStyle(.white.opacity(0.92))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.09), lineWidth: 1))
    }

    private func speakerColor(_ speaker: String) -> Color {
        switch speaker {
        case "JAY": return Color(red: 0.55, green: 0.95, blue: 0.6)
        case "SYSTEM": return Color(red: 1.0, green: 0.8, blue: 0.25)
        default: return theme.primary // JARVIS / ULTRON
        }
    }

    /// One contextual card. `dismissKey` is set only for the download
    /// status card, which Jay can hide until the active set changes.
    private struct ContextCardItem: Identifiable {
        let id: String
        let icon: String
        let title: String
        let detail: String
        let action: (() -> Void)?
        let dismissKey: String?
    }

    private var contextCardItems: [ContextCardItem] {
        var items: [ContextCardItem] = []
        if let pendingDownload = downloads.pendingConfirmation {
            items.append(ContextCardItem(
                id: "download-confirm-\(pendingDownload.id)",
                icon: "arrow.down.circle.fill",
                title: "Install confirm karo",
                detail: "\(pendingDownload.name) ready hai — Setup mein confirm karo.",
                action: { openStudio(.setup) },
                dismissKey: nil))
        } else if activeDownloadProgress != nil,
                  let key = activeDownloadKey,
                  dismissedDownloadKey != key {
            // Small dismissible status, not a permanent banner.
            items.append(ContextCardItem(
                id: "download-active",
                icon: "arrow.down.circle",
                title: "Download chal raha hai",
                detail: live.downloadSummaryText,
                action: { openStudio(.setup) },
                dismissKey: key))
        }
        let waitingProposals = learning.proposals.filter { !$0.approved }.count
        if waitingProposals > 0 {
            items.append(ContextCardItem(
                id: "learning-proposals",
                icon: "brain.head.profile",
                title: "Learning proposals",
                detail: "\(waitingProposals) automation proposal(s) approval ke liye ruke hain.",
                action: { openStudio(.learning) },
                dismissKey: nil))
        }
        if (effectiveBatteryPercent ?? 100) <= 20 && !effectiveBatteryCharging {
            items.append(ContextCardItem(
                id: "low-battery",
                icon: "battery.25percent",
                title: "Battery low hai, sir",
                detail: batteryValueText + " — charger laga lo.",
                action: nil,
                dismissKey: nil))
        }
        if (storageFraction ?? 0) > 0.88 {
            items.append(ContextCardItem(
                id: "storage-tight",
                icon: "internaldrive.fill",
                title: "Storage tight hai",
                detail: storageValueText + " — render/export se pehle jagah bana lo.",
                action: nil,
                dismissKey: nil))
        }
        return items
    }

    /// Cards appear ONLY when something needs Jay, and only the most
    /// important one by default; the rest sit behind one expand row.
    /// Otherwise a single collapsed "Try bolo" hint. No permanent clutter.
    @ViewBuilder
    private var contextualCards: some View {
        let items = contextCardItems
        if items.isEmpty {
            collapsiblePanel(title: "Try bolo", isExpanded: $showTryBolo) {
                Text("“\(state.settings.wakePhrase), edit studio kholo” · “battery kitna hai?” · “screenshot lo” · “aaj ka plan batao”")
                    .font(hudFont(13, design: .rounded))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VStack(spacing: 8) {
                ForEach(showAllContextCards ? items : Array(items.prefix(1))) { item in
                    contextCard(item)
                }
                if items.count > 1 {
                    Button {
                        showAllContextCards.toggle()
                    } label: {
                        Text(showAllContextCards
                             ? "Kam dikhao"
                             : "+\(items.count - 1) aur alert\(items.count > 2 ? "s" : "") dikhao")
                            .font(hudFont(13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func contextCard(_ item: ContextCardItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if let action = item.action {
                    Button(action: action) { contextCardBody(item, showsChevron: true) }
                        .buttonStyle(.plain)
                } else {
                    contextCardBody(item, showsChevron: false)
                }
            }
            if let dismissKey = item.dismissKey {
                Button {
                    dismissedDownloadKey = dismissKey
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(hudFont(15))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .buttonStyle(.plain)
                .help("Download status chhupao")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.primary.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.primary.opacity(0.45), lineWidth: 1))
    }

    private func contextCardBody(_ item: ContextCardItem, showsChevron: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.icon)
                .font(hudFont(15))
                .foregroundStyle(theme.primary)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(hudFont(14, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                    .multilineTextAlignment(.leading)
                Text(item.detail)
                    .font(hudFont(13, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(hudFont(12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: Confirmation banner (voice or buttons)

    private func confirmationBanner(_ pending: PendingConfirmation) -> some View {
        let riskColor: Color = pending.risk == .dangerous
            ? Color(red: 1.0, green: 0.25, blue: 0.18)
            : Color(red: 1.0, green: 0.62, blue: 0.05)
        let riskLabel: String = {
            switch pending.risk {
            case .safe: return "LOW RISK"
            case .moderate: return "MODERATE RISK"
            case .dangerous: return "DANGEROUS"
            }
        }()

        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(hudFont(20))
                .foregroundStyle(riskColor)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(pending.title)
                        .font(hudFont(15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(riskLabel)
                        .font(hudFont(12.5, weight: .bold, design: .monospaced))
                        .tracking(1.2)
                        .foregroundStyle(riskColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(riskColor.opacity(0.15)))
                        .overlay(Capsule().stroke(riskColor.opacity(0.6), lineWidth: 1))
                }
                Text(pending.detail)
                    .font(hudFont(13, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                    .textSelection(.enabled)
                Text("Say “confirm” or “cancel”, or use the buttons.")
                    .font(hudFont(12.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.45))
            }

            Spacer()

            VStack(spacing: 8) {
                Button("Confirm") { router.confirmPending() }
                    .buttonStyle(.borderedProminent)
                    .tint(riskColor)
                Button("Cancel") { router.cancelPending() }
                    .buttonStyle(.bordered)
                    .tint(.white.opacity(0.8))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(riskColor.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(riskColor.opacity(0.75), lineWidth: 1.5))
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: Bottom command bar — typed + mic, the only input row

    private var commandBar: some View {
        HStack(spacing: 10) {
            Button {
                if voice.isMuted {
                    voice.setMuted(false)
                } else {
                    voice.toggleListening()
                }
            } label: {
                Image(systemName: voice.isMuted || voice.isListening
                      ? "mic.slash.fill" : "mic.fill")
                    .font(hudFont(14, weight: .semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderedProminent)
            .tint(voice.isMuted || voice.isListening
                  ? Color(red: 0.85, green: 0.2, blue: 0.15)
                  : theme.secondary)
            .help(voice.isMuted
                  ? "Muted hai — unmute: Cmd+Option+M"
                  : voice.isListening
                  ? "Stop listening"
                  : "Listen — ya bolo “\(state.settings.wakePhrase)”")

            TextField(
                "Type a command… e.g. “open Safari”, “battery kitna hai?”, “screenshot lo”",
                text: $commandText
            )
            .textFieldStyle(.plain)
            .font(hudFont(14, design: .monospaced))
            .foregroundStyle(.white)
            .focused($commandFieldFocused)
            .onSubmit(submitCommand)

            Button("Send", action: submitCommand)
                .font(hudFont(13, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .tint(theme.secondary)
                .disabled(commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.primary.opacity(0.07)))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(theme.primary.opacity(commandFieldFocused ? 0.8 : 0.35), lineWidth: 1)
        )
    }

    private func submitCommand() {
        let text = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        commandText = ""
        router.handle(transcript: text)
    }

    private var footerNote: some View {
        HStack(spacing: 8) {
            Text("Sab kuch voice se bhi hota hai, sir — studios, settings, health, sab. Screen sirf dekhne ke liye hai.")
                .font(hudFont(12.5, design: .monospaced))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            if state.healthLoading {
                Text("Health scan chal raha hai…")
                    .font(hudFont(12.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.4))
            } else if let lastUpdated {
                Text("Live · updated \(lastUpdated.formatted(date: .omitted, time: .standard))")
                    .font(hudFont(12.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
    }

    // MARK: Studios drawer — every existing studio, one door

    private func openStudio(_ mode: HUDMode) {
        // Setup / Downloads never goes in the Studios sheet: it opens
        // its own normal, non-modal window (JarvisApp scene), so other
        // Mac apps stay free to open in front of it.
        if mode == .setup {
            openSetupWindow()
            return
        }
        selectedStudio = mode
        showStudios = true
    }

    private func openSetupWindow() {
        if state.hudMode == .setup { state.hudMode = .command }
        if showStudios {
            // Let the sheet finish dismissing before opening the window,
            // so the two presentations never fight.
            showStudios = false
            DispatchQueue.main.async { openWindow(id: setupWindowID) }
        } else {
            openWindow(id: setupWindowID)
        }
    }

    private var studiosDrawer: some View {
        HStack(spacing: 0) {
            // Sidebar: the old top tabs, now tucked inside the drawer.
            // Scrollable so the larger rows never clip at small heights.
            ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(theme.primary.opacity(0.7), lineWidth: 2)
                            .frame(width: 34, height: 34)
                        Circle().stroke(theme.secondary.opacity(0.8), lineWidth: 1.5)
                            .frame(width: 22, height: 22)
                        Circle().fill(theme.primary)
                            .frame(width: 8, height: 8)
                            .shadow(color: theme.primary, radius: 6)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("STUDIOS")
                            .font(hudFont(16, weight: .bold, design: .monospaced))
                            .tracking(3)
                            .foregroundStyle(.white)
                        Text("JARVIS // COMMAND DECK")
                            .font(hudFont(10.5, weight: .medium, design: .monospaced))
                            .tracking(1.5)
                            .foregroundStyle(theme.primary.opacity(0.8))
                    }
                }
                .padding(.bottom, 6)

                ForEach(HUDMode.allCases.filter { $0 != .command }, id: \.self) { mode in
                    Button {
                        // Setup leaves the drawer: own normal window.
                        if mode == .setup {
                            openSetupWindow()
                        } else {
                            selectedStudio = mode
                        }
                    } label: {
                        HStack(spacing: 11) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 9)
                                    .fill(selectedStudio == mode
                                          ? theme.primary.opacity(0.28)
                                          : theme.primary.opacity(0.10))
                                    .frame(width: 36, height: 36)
                                Image(systemName: mode.icon)
                                    .font(hudFont(15, weight: .semibold))
                                    .foregroundStyle(theme.primary)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(studioLabel(mode))
                                    .font(hudFont(14.5, weight: .semibold, design: .rounded))
                                Text(studioSubtitle(mode))
                                    .font(hudFont(11, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.45))
                                    .lineLimit(1)
                            }
                            Spacer()
                            if mode == .learning {
                                let waiting = learning.proposals.filter { !$0.approved }.count
                                if waiting > 0 {
                                    Text("\(waiting)")
                                        .font(hudFont(12.5, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(theme.primary.opacity(0.25)))
                                }
                            }
                        }
                        .foregroundStyle(selectedStudio == mode ? .white : .white.opacity(0.75))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(LinearGradient(
                                    colors: selectedStudio == mode
                                        ? [theme.primary.opacity(0.30),
                                           theme.secondary.opacity(0.14)]
                                        : [Color.white.opacity(0.05),
                                           Color.white.opacity(0.02)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(selectedStudio == mode
                                        ? theme.primary.opacity(0.75)
                                        : Color.white.opacity(0.10),
                                        lineWidth: selectedStudio == mode ? 1.4 : 1)
                        )
                        .shadow(color: selectedStudio == mode
                                ? theme.primary.opacity(0.35) : .clear,
                                radius: 8)
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 16)

                // SettingsView needs VoiceprintManager, which HUDView does
                // not own — so this opens the real Settings scene instead
                // of embedding a second copy.
                Button {
                    showStudios = false
                    openSettings()
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "gearshape")
                            .frame(width: 18)
                        Text("Settings")
                            .font(hudFont(14, weight: .semibold, design: .rounded))
                        Spacer()
                    }
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 11)
                }
                .buttonStyle(.plain)

                Button {
                    showStudios = false
                } label: {
                    Label("Back to HUD", systemImage: "xmark.circle")
                        .font(hudFont(13, weight: .semibold, design: .monospaced))
                }
                .buttonStyle(.bordered)
                .tint(theme.primary)
                .keyboardShortcut(.cancelAction)
                .padding(.top, 8)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 292)
            .background(LinearGradient(
                colors: [theme.background, theme.background.opacity(0.82), .black],
                startPoint: .top, endPoint: .bottom))

            Divider().overlay(theme.primary.opacity(0.3))

            // Detail: existing studio views, exact same initialisers the
            // old right column used. Nothing re-implemented here.
            studioDetail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .preferredColorScheme(.dark)
        .background(theme.background)
    }

    private func studioSubtitle(_ mode: HUDMode) -> String {
        switch mode {
        case .command: return "voice home"
        case .learning: return "memory + patterns"
        case .editStudio: return "reference → editor app"
        case .photoStudio: return "grade + covers"
        case .assetScout: return "licensed SFX/music"
        case .brain: return "local + live knowledge"
        case .creativeStudio: return "discuss · script · decide"
        case .workflow: return "calendar + shoot day"
        case .youtubeLearning: return "link se seekho"
        case .setup: return "DOWNLOADS — alag window"
        }
    }

    private func studioLabel(_ mode: HUDMode) -> String {
        switch mode {
        case .command: return "Command"
        case .learning: return "Learning"
        case .editStudio: return "Edit Studio"
        case .photoStudio: return "Photo Studio"
        case .assetScout: return "Asset Scout"
        case .brain: return "Brain"
        case .creativeStudio: return "Creative Studio"
        case .workflow: return "Workflow"
        case .youtubeLearning: return "YT Learn"
        case .setup: return "Setup / Downloads"
        }
    }

    @ViewBuilder
    private var studioDetail: some View {
        switch selectedStudio {
        case .learning:
            LearningDashboardView(store: LearningStore.shared)
        case .editStudio:
            EditStudioView(engine: EditEngine.shared)
        case .photoStudio:
            PhotoStudioView(engine: PhotoStudioEngine.shared, theme: theme)
        case .assetScout:
            AssetScoutView(theme: theme)
        case .brain:
            BrainChatView(engine: .shared, accent: theme.primary)
        case .creativeStudio:
            CreativeStudioView(engine: .shared, theme: theme)
        case .workflow:
            WorkflowView(engine: .shared, theme: theme)
        case .youtubeLearning:
            YouTubeLearningView(store: .shared)
        case .setup:
            // Unreachable in normal flow (openStudio/sidebar route Setup
            // to its own window); kept as a safe fallback so Setup can
            // never render inside this sheet again.
            VStack(spacing: 12) {
                Text("Setup / Downloads apni alag window mein khulta hai, sir.")
                    .font(hudFont(13, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                Button("Setup window kholo") { openSetupWindow() }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .command:
            Text("Bolo “\(state.settings.wakePhrase)”, sir — main sun raha hoon.")
                .font(hudFont(13, design: .rounded))
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
// MARK: - Panel chrome

private struct HUDPanel<Content: View>: View {
    let title: String
    let theme: ThemeMode
    @ViewBuilder var content: Content
    @Environment(\.jarvisFontScale) private var fontScale

    private func hudFont(_ size: CGFloat,
                         weight: Font.Weight = .regular,
                         design: Font.Design = .default) -> Font {
        .system(size: size * fontScale, weight: weight, design: design)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title.uppercased())
                    .font(hudFont(12.5, weight: .bold, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(theme.primary)
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [theme.primary.opacity(0.55), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 1)
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(theme.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(theme.primary.opacity(0.32), lineWidth: 1)
        )
    }
}

private struct GridBackdrop: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 44
            var path = Path()
            var x: CGFloat = 0
            while x <= size.width {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                x += step
            }
            var y: CGFloat = 0
            while y <= size.height {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
                y += step
            }
            context.stroke(path, with: .color(color), lineWidth: 1)
        }
    }
}

// MARK: - Window behaviour (normal level — never traps other apps)

/// The HUD is a normal window. It used to be .floating with
/// [.canJoinAllSpaces, .fullScreenAuxiliary], re-asserted on every
/// SwiftUI update (the 1s LiveState tick): the HUD — and the Setup
/// sheet inside it — stayed above every other app on every Space, so
/// other apps looked like they would not open until Setup/HUD closed.
/// Now: normal level, managed Space behaviour, so other apps open in
/// front freely and Jarvis yields activation like any normal app.
private struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { configure(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { configure(nsView.window) }
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        if window.level != .normal { window.level = .normal }
        let behavior: NSWindow.CollectionBehavior = [.managed, .participatesInCycle]
        if window.collectionBehavior != behavior {
            window.collectionBehavior = behavior
        }
        window.isMovableByWindowBackground = true
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
    }
}

// MARK: - Arc-reactor core (original SwiftUI artwork, no Marvel assets)

private struct ReactorView: View {
    let assistantState: AssistantState
    let theme: ThemeMode

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                draw(
                    context: context,
                    size: size,
                    time: timeline.date.timeIntervalSinceReferenceDate
                )
            }
        }
        .accessibilityLabel("Assistant core — \(assistantState.label)")
    }

    private func draw(context: GraphicsContext, size: CGSize, time: Double) {
        var context = context
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2 - 6

        // Per-state motion character.
        let rotationSpeed: Double
        let pulseSpeed: Double
        let pulseAmount: Double
        let waveAmount: Double
        switch assistantState {
        case .idle:
            rotationSpeed = 0.18; pulseSpeed = 1.3; pulseAmount = 0.025; waveAmount = 0.015
        case .listening:
            rotationSpeed = 1.15; pulseSpeed = 6.0; pulseAmount = 0.07; waveAmount = 0.05
        case .thinking:
            rotationSpeed = 2.1; pulseSpeed = 3.2; pulseAmount = 0.04; waveAmount = 0.03
        case .speaking:
            rotationSpeed = 0.65; pulseSpeed = 4.5; pulseAmount = 0.055; waveAmount = 0.11
        case .confirming:
            rotationSpeed = 0.35; pulseSpeed = 7.5; pulseAmount = 0.06; waveAmount = 0.02
        }

        // Confirming flashes amber/red regardless of theme.
        let primary: Color
        let secondary: Color
        if assistantState == .confirming {
            let flash = sin(time * 7.5) > 0
            primary = flash
                ? Color(red: 1.0, green: 0.62, blue: 0.05)
                : Color(red: 1.0, green: 0.2, blue: 0.14)
            secondary = Color(red: 0.85, green: 0.3, blue: 0.05)
        } else {
            primary = theme.primary
            secondary = theme.secondary
        }

        let rotation = time * rotationSpeed
        let pulse = 1 + pulseAmount * sin(time * pulseSpeed)

        func point(radius r: CGFloat, angle: Double) -> CGPoint {
            CGPoint(x: center.x + r * CGFloat(cos(angle)),
                    y: center.y + r * CGFloat(sin(angle)))
        }
        func ring(radius r: CGFloat, color: Color, lineWidth: CGFloat,
                  dash: [CGFloat] = [], dashPhase: CGFloat = 0) {
            let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            context.stroke(
                Path(ellipseIn: rect),
                with: .color(color),
                style: StrokeStyle(lineWidth: lineWidth, dash: dash, dashPhase: dashPhase)
            )
        }
        func arc(radius r: CGFloat, start: Double, length: Double,
                 color: Color, lineWidth: CGFloat) {
            var path = Path()
            path.addArc(center: center, radius: r,
                        startAngle: .radians(start),
                        endAngle: .radians(start + length),
                        clockwise: false)
            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            )
        }

        // Ambient glow.
        for (scale, opacity) in [(1.0, 0.05), (0.82, 0.07), (0.62, 0.09)] {
            let r = radius * CGFloat(scale) * CGFloat(pulse)
            let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            context.fill(Path(ellipseIn: rect), with: .color(primary.opacity(opacity)))
        }

        // Outer tick ring (slow counter-rotation).
        for i in 0..<72 {
            let angle = Double(i) / 72 * 2 * .pi - rotation * 0.35
            let major = i % 6 == 0
            var tick = Path()
            tick.move(to: point(radius: radius * (major ? 0.90 : 0.94), angle: angle))
            tick.addLine(to: point(radius: radius * 0.985, angle: angle))
            context.stroke(
                tick,
                with: .color(primary.opacity(major ? 0.95 : 0.4)),
                lineWidth: major ? 2.2 : 1.1
            )
        }
        ring(radius: radius * 0.985, color: primary.opacity(0.55), lineWidth: 1.2)
        ring(radius: radius * 0.895, color: secondary.opacity(0.7), lineWidth: 1)

        // Waveform bars — biggest while speaking, lively while listening.
        let barCount = 56
        for i in 0..<barCount {
            let angle = Double(i) / Double(barCount) * 2 * .pi + rotation * 0.5
            let wave = 0.5 + 0.5 * sin(time * 9 + Double(i) * 0.72)
                * sin(time * 3.7 + Double(i) * 0.23)
            let inner = radius * 0.76
            let outer = inner + radius * CGFloat(0.03 + waveAmount * wave)
            var bar = Path()
            bar.move(to: point(radius: inner, angle: angle))
            bar.addLine(to: point(radius: outer, angle: angle))
            context.stroke(
                bar,
                with: .color(primary.opacity(0.35 + 0.6 * wave)),
                style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
            )
        }

        // Main rotating arcs.
        for i in 0..<3 {
            let start = rotation + Double(i) * 2 * .pi / 3
            arc(radius: radius * 0.71, start: start, length: 1.15,
                color: primary.opacity(0.95), lineWidth: 7)
            arc(radius: radius * 0.71, start: start + 1.3, length: 0.22,
                color: secondary.opacity(0.9), lineWidth: 7)
        }

        // Dashed mid ring, phase-animated.
        ring(
            radius: radius * 0.60,
            color: primary.opacity(0.65),
            lineWidth: 3,
            dash: [3, 7],
            dashPhase: CGFloat(-time * rotationSpeed * 26)
        )

        // Inner counter-rotating segments.
        for i in 0..<4 {
            let start = -rotation * 1.6 + Double(i) * .pi / 2
            arc(radius: radius * 0.50, start: start, length: 0.85,
                color: secondary.opacity(0.95), lineWidth: 5)
        }
        ring(radius: radius * 0.43, color: primary.opacity(0.8), lineWidth: 1.4)

        // Orbiting satellite dots.
        for i in 0..<3 {
            let angle = rotation * 1.9 + Double(i) * 2 * .pi / 3
            let dotCenter = point(radius: radius * 0.60, angle: angle)
            let dotRect = CGRect(x: dotCenter.x - 3.5, y: dotCenter.y - 3.5, width: 7, height: 7)
            context.fill(Path(ellipseIn: dotRect), with: .color(.white.opacity(0.95)))
            context.fill(
                Path(ellipseIn: dotRect.insetBy(dx: -4, dy: -4)),
                with: .color(primary.opacity(0.3))
            )
        }

        // Pulsing core with white-hot centre.
        let coreRadius = radius * 0.30 * CGFloat(pulse)
        let coreRect = CGRect(
            x: center.x - coreRadius, y: center.y - coreRadius,
            width: coreRadius * 2, height: coreRadius * 2
        )
        context.fill(
            Path(ellipseIn: coreRect),
            with: .radialGradient(
                Gradient(colors: [.white, primary, secondary]),
                center: center,
                startRadius: 0,
                endRadius: coreRadius
            )
        )
        ring(radius: coreRadius, color: .white.opacity(0.85), lineWidth: 1.6)

        let hotRadius = coreRadius * 0.42
        let hotRect = CGRect(
            x: center.x - hotRadius, y: center.y - hotRadius,
            width: hotRadius * 2, height: hotRadius * 2
        )
        context.fill(Path(ellipseIn: hotRect), with: .color(.white.opacity(0.95)))
    }
}
