// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import CoreServices

// MARK: - HealthModule
//
// Mac health for Jay's MacBook Air: battery, storage, largest / stale /
// duplicate files, caches, top processes, login items, suggestions and a
// weekly markdown report.
//
// Safety rules baked in:
//  * Only three allowlisted system tools are ever executed, always via
//    Process with fixed argument arrays — never a shell, never a
//    user-supplied command string:
//      /usr/sbin/system_profiler, /usr/bin/pmset, /bin/ps
//  * Deletion is Trash-only (FileManager.trashItem) and refuses system
//    paths. Cache clearing only ever touches ~/Library/Caches.
//  * Editor render/backup locations outside ~/Library/Caches are listed
//    for visibility but are never cleared by clearCaches.
//  * All scans are bounded (entry caps + deadlines) and skip hidden files
//    and symlinks. Permission errors are counted and reported, not fatal.
//
// Note on coverage: without Full Disk Access, macOS TCC will silently deny
// parts of ~/Documents, ~/Desktop, ~/Downloads etc. depending on the app's
// granted permissions, so scans are best-effort and say so in their logs.

enum HealthModule {

    // MARK: - Constants

    private static let mb: Int64 = 1_000_000
    private static let gb: Double = 1_000_000_000

    /// Bundle/package extensions treated as a single item whose size is the
    /// sum of its contents (Final Cut / Logic / iMovie libraries, apps
    /// sitting in Downloads). Photos libraries are deliberately excluded:
    /// they are not something to surface as a deletable "large file".
    private static let bundleExtensions: Set<String> = [
        "fcpbundle", "logicx", "imovielibrary", "band", "app", "aplibrary"
    ]

    /// Cache folder names (lowercased substring match) that are never
    /// offered for clearing — iCloud / Spotlight / Siri state where
    /// trashing can cause resync churn or lost metadata.
    private static let protectedCacheMarkers: [String] = [
        "cloudkit", "com.apple.bird", "com.apple.clouddocs", "icloud",
        "com.apple.spotlight", "com.apple.assistant", "com.apple.siri",
        "com.apple.familycircle", "com.apple.corespotlight"
    ]

    private static let editorProcessMarkers: [String] = [
        "final cut", "davinci", "resolve", "capcut", "compressor",
        "premiere", "after effects", "motion", "logic pro"
    ]

    // MARK: - Allowlisted tool execution

    /// Runs one allowlisted tool with fixed arguments. No shell is involved.
    /// Returns stdout as text, or nil if the tool could not be launched.
    private static func runTool(_ path: String, _ arguments: [String],
                                timeout: TimeInterval = 20) -> String? {
        let allowed: Set<String> = ["/usr/sbin/system_profiler", "/usr/bin/pmset", "/bin/ps"]
        guard allowed.contains(path) else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = Pipe() // discard; parsing failures stay "Unknown"

        do {
            try process.run()
        } catch {
            return nil
        }

        // Watchdog: terminate a hung tool so the pipe closes and we return.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)

        // Drain stdout before waiting so a chatty tool cannot deadlock on a
        // full pipe buffer (ps output easily exceeds 64 KB).
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Battery

    static func battery() -> BatteryInfo {
        var info = BatteryInfo()

        // Charge level + charging state from pmset.
        // Typical line:
        //  -InternalBattery-0 (id=1234567)	85%; charging; 0:42 remaining present: true
        if let out = runTool("/usr/bin/pmset", ["-g", "batt"]) {
            for line in out.split(separator: "\n") {
                let text = String(line)
                guard text.contains("InternalBattery") || text.contains("%") else { continue }
                if let pct = firstPercent(in: text) {
                    info.percent = min(100, max(0, pct))
                }
                let lower = text.lowercased()
                // Careful: "discharging" contains "charging".
                if lower.contains("; charging") || lower.contains("charging;")
                    || lower.contains("finishing charge") {
                    info.isCharging = true
                } else if lower.contains("discharging") || lower.contains("charged")
                            || lower.contains("not charging") {
                    info.isCharging = false
                }
                break
            }
        }

        // Health detail from system_profiler SPPowerDataType:
        //   Cycle Count: 123
        //   Condition: Normal
        //   Maximum Capacity: 91%
        if let out = runTool("/usr/sbin/system_profiler", ["SPPowerDataType"], timeout: 30) {
            for line in out.split(separator: "\n") {
                let text = String(line).trimmingCharacters(in: .whitespaces)
                let lower = text.lowercased()
                if lower.hasPrefix("cycle count:") {
                    info.cycleCount = firstInteger(in: text)
                } else if lower.hasPrefix("maximum capacity:") {
                    if let pct = firstPercent(in: text) {
                        info.maxCapacityPercent = min(100, max(0, pct))
                    }
                } else if lower.hasPrefix("condition:") {
                    let value = text.dropFirst("condition:".count)
                        .trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { info.condition = value }
                }
            }
        }

        return info
    }

    private static func firstPercent(in text: String) -> Int? {
        // Find "<digits>%" and return the digits.
        var digits = ""
        for ch in text {
            if ch.isNumber {
                digits.append(ch)
            } else if ch == "%", !digits.isEmpty {
                return Int(digits)
            } else {
                digits = ""
            }
        }
        return nil
    }

    private static func firstInteger(in text: String) -> Int? {
        var digits = ""
        var started = false
        for ch in text {
            if ch.isNumber {
                digits.append(ch)
                started = true
            } else if started {
                break
            }
        }
        return digits.isEmpty ? nil : Int(digits)
    }

    // MARK: - Storage

    static func storage() -> StorageInfo {
        var info = StorageInfo()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]
        if let values = try? home.resourceValues(forKeys: keys) {
            if let total = values.volumeTotalCapacity {
                info.totalGB = Double(total) / gb
            }
            // "Important usage" is the honest number for editing: it counts
            // purgeable space macOS will actually hand back when needed.
            if let free = values.volumeAvailableCapacityForImportantUsage {
                info.freeGB = Double(free) / gb
            } else if let free = values.volumeAvailableCapacity {
                info.freeGB = Double(free) / gb
            }
        }
        if info.totalGB <= 0 {
            // Fallback: filesystem attributes of the home volume.
            if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: home.path) {
                if let total = attrs[.systemSize] as? NSNumber {
                    info.totalGB = total.doubleValue / gb
                }
                if let free = attrs[.systemFreeSize] as? NSNumber {
                    info.freeGB = free.doubleValue / gb
                }
            }
        }
        return info
    }

    // MARK: - Top processes

    static func topProcesses(limit: Int = 8) -> [ProcessItem] {
        guard limit > 0,
              let out = runTool("/bin/ps", ["-arcwwwxo", "pid,pcpu,rss,comm"]) else {
            return []
        }
        var items: [ProcessItem] = []
        for line in out.split(separator: "\n") {
            let text = String(line).trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("PID") { continue }
            // pid, %cpu, rss(KB), then comm which may contain spaces/paths.
            let parts = text.split(separator: " ", maxSplits: 3,
                                   omittingEmptySubsequences: true)
            guard parts.count == 4,
                  let pid = Int(parts[0]), pid > 0,
                  let cpu = Double(parts[1]),
                  let rssKB = Double(parts[2]) else { continue }
            let rawName = String(parts[3]).trimmingCharacters(in: .whitespaces)
            let name = (rawName as NSString).lastPathComponent
            if name == "ps" { continue } // our own probe
            items.append(ProcessItem(pid: pid,
                                     name: name.isEmpty ? rawName : name,
                                     cpuPercent: cpu,
                                     memoryMB: rssKB / 1024.0))
        }
        items.sort { $0.cpuPercent > $1.cpuPercent }
        return Array(items.prefix(limit))
    }

    // MARK: - Login items

    /// User LaunchAgents (~/Library/LaunchAgents/*.plist). This is a simple
    /// listing only — modern login items registered via SMAppService /
    /// System Settings > Login Items are not enumerable from here without
    /// extra entitlements, so the count is a floor, not the full picture.
    static func loginItems() -> [String] {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]) else { return [] }
        return entries
            .filter { $0.pathExtension.lowercased() == "plist" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    // MARK: - Refresh + suggestions

    @MainActor
    static func refresh(state: AppState) {
        guard !state.healthLoading else {
            state.addLog(speaker: "SYSTEM", text: "Health check already chal raha hai, sir.")
            return
        }
        state.healthLoading = true
        Task { @MainActor in
            let result = await Task.detached(priority: .utility) { () -> RefreshResult in
                let battery = HealthModule.battery()
                let storage = HealthModule.storage()
                let processes = HealthModule.topProcesses(limit: 8)
                let loginCount = HealthModule.loginItems().count
                let cache = HealthModule.scanCaches()
                let suggestions = HealthModule.makeSuggestions(
                    battery: battery, storage: storage, processes: processes,
                    loginItemCount: loginCount,
                    clearableCacheBytes: cache.clearableBytes)
                return RefreshResult(battery: battery, storage: storage,
                                     processes: processes, suggestions: suggestions,
                                     cacheItems: cache.items)
            }.value

            var snapshot = HealthSnapshot()
            snapshot.battery = result.battery
            snapshot.storage = result.storage
            snapshot.topProcesses = result.processes
            snapshot.suggestions = result.suggestions
            snapshot.generatedAt = Date()
            state.health = snapshot
            if !result.cacheItems.isEmpty { state.cacheItems = result.cacheItems }
            state.healthLoading = false

            let topSuggestion = result.suggestions.first ?? "Sab theek lag raha hai."
            state.reply("Health check done, sir. Battery \(result.battery.summary). "
                + "Storage \(formatGB(result.storage.freeGB)) free of "
                + "\(formatGB(result.storage.totalGB)) "
                + "(\(Int(result.storage.usedPercent.rounded()))% used). \(topSuggestion)")
        }
    }

    private struct RefreshResult {
        let battery: BatteryInfo
        let storage: StorageInfo
        let processes: [ProcessItem]
        let suggestions: [String]
        let cacheItems: [FileItem]
    }

    private static func makeSuggestions(battery: BatteryInfo, storage: StorageInfo,
                                        processes: [ProcessItem], loginItemCount: Int,
                                        clearableCacheBytes: Int64) -> [String] {
        var out: [String] = []

        // Storage — the big one for 4K editing.
        if storage.totalGB > 0 {
            if storage.usedPercent >= 92 {
                out.append("Storage almost full hai (\(Int(storage.usedPercent.rounded()))% used, sirf \(formatGB(storage.freeGB)) free). Final Cut/DaVinci render aur export atak sakta hai — pehle largest files aur caches saaf karo.")
            } else if storage.usedPercent >= 85 {
                out.append("Storage \(Int(storage.usedPercent.rounded()))% full hai (\(formatGB(storage.freeGB)) free). Ek bada 4K project aate hi dikkat hogi — purane exports aur render files hata do.")
            } else if storage.freeGB < 50 {
                out.append("Sirf \(formatGB(storage.freeGB)) free hai. 4K editing ke liye 50–100 GB free rakhna safe rehta hai, sir.")
            }
        }

        // Battery health.
        if let maxCap = battery.maxCapacityPercent {
            if maxCap < 80 {
                out.append("Battery maximum capacity \(maxCap)% hai — Apple 80% ke neeche service recommend karta hai. Backup aur battery service ka plan bana lo.")
            } else if maxCap < 85 {
                out.append("Battery maximum capacity \(maxCap)% hai, thoda wear dikh raha hai. Heavy export ke time charger laga ke rakho.")
            }
        }
        if battery.condition.lowercased() != "normal"
            && battery.condition.lowercased() != "unknown" {
            out.append("Battery condition '\(battery.condition)' report ho rahi hai — Apple Diagnostics / service check karwana chahiye.")
        }
        if let cycles = battery.cycleCount {
            if cycles >= 800 {
                out.append("Cycle count \(cycles) hai, kaafi high. Battery life ab noticeably kam hogi; desk par plugged-in editing best rahegi.")
            } else if cycles >= 500 {
                out.append("Cycle count \(cycles) ho gaya hai. Battery abhi chalegi, bas charge cycles waste mat karo.")
            }
        }
        if let pct = battery.percent, pct < 20, !battery.isCharging {
            out.append("Battery sirf \(pct)% hai aur charging nahi hai — export se pehle charger lagao, sir.")
        }

        // CPU / memory hogs.
        if let top = processes.first {
            let isEditor = editorProcessMarkers.contains {
                top.name.lowercased().contains($0)
            }
            if top.cpuPercent >= 150 && !isEditor {
                out.append("\(top.name) CPU ka \(Int(top.cpuPercent.rounded()))% kha raha hai. Agar zaroori nahi hai toh use band/pause karo, editing smooth ho jayegi.")
            } else if top.cpuPercent >= 80 && !isEditor {
                out.append("\(top.name) kaafi CPU le raha hai (\(Int(top.cpuPercent.rounded()))%). Shoot/edit ke time background apps band rakho.")
            } else if top.cpuPercent >= 150 && isEditor {
                out.append("\(top.name) full zor laga raha hai (\(Int(top.cpuPercent.rounded()))% CPU) — render/export chal raha lagta hai, ye normal hai.")
            }
            if top.memoryMB >= 8000 {
                out.append("\(top.name) \(String(format: "%.1f", top.memoryMB / 1024)) GB RAM le raha hai. 24 GB machine par dusre heavy apps band rakho warna swap badhega.")
            }
        }

        // Login items.
        if loginItemCount > 10 {
            out.append("\(loginItemCount) login agents hain — boot aur background load zyada hai. System Settings > General > Login Items mein faltu wale band karo.")
        } else if loginItemCount > 5 {
            out.append("\(loginItemCount) login agents chal rahe hain. Jo roz nahi chahiye, use Login Items se hata do.")
        }

        // Caches.
        let cacheGB = Double(clearableCacheBytes) / gb
        if cacheGB >= 10 {
            out.append("User caches mein \(formatGB(cacheGB)) pada hai. 'Clear caches' bol do, main confirm karke Trash mein daal dunga.")
        } else if cacheGB >= 5 {
            out.append("Caches \(formatGB(cacheGB)) ke aas-paas hain — saaf karne se achhi jagah milegi.")
        }

        if out.isEmpty {
            out.append("Sab theek lag raha hai, sir. Battery, storage aur performance — koi red flag nahi.")
        }
        return Array(out.prefix(8))
    }

    // MARK: - File scanning (largest / stale)

    private struct ScanResult {
        var items: [FileItem] = []
        var scannedEntries: Int = 0
        var errorCount: Int = 0
        var truncated: Bool = false
    }

    private static var scanRoots: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["Movies", "Downloads", "Documents", "Desktop", "Pictures"]
            .map { home.appendingPathComponent($0, isDirectory: true) }
    }

    /// Bounded recursive scan of the user content folders. ~/Library/Caches
    /// is deliberately not scanned here (cacheItems handles it separately).
    private static func scanUserFolders(minBytes: Int64,
                                        deadlineSeconds: TimeInterval = 90,
                                        maxEntries: Int = 300_000) -> ScanResult {
        var result = ScanResult()
        let fm = FileManager.default
        let deadline = Date().addingTimeInterval(deadlineSeconds)
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
            .fileSizeKey, .totalFileAllocatedSizeKey,
            .contentModificationDateKey, .isPackageKey
        ]

        for root in scanRoots {
            if result.truncated { break }
            guard fm.fileExists(atPath: root.path) else { continue }
            let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in
                    result.errorCount += 1
                    return true // keep going past permission errors
                })
            guard let enumerator else { continue }

            while let url = enumerator.nextObject() as? URL {
                result.scannedEntries += 1
                if result.scannedEntries > maxEntries {
                    result.truncated = true
                    break
                }
                if result.scannedEntries % 512 == 0, Date() > deadline {
                    result.truncated = true
                    break
                }
                if url.lastPathComponent.hasPrefix(".") {
                    enumerator.skipDescendants()
                    continue
                }
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else {
                    result.errorCount += 1
                    continue
                }
                if values.isSymbolicLink == true {
                    enumerator.skipDescendants()
                    continue
                }

                let ext = url.pathExtension.lowercased()
                let isBundle = bundleExtensions.contains(ext)
                if isBundle || values.isPackage == true {
                    enumerator.skipDescendants()
                    guard isBundle else { continue } // other packages: skip quietly
                    let size = directorySize(of: url, deadline: deadline,
                                             maxEntries: 100_000).bytes
                    if size >= minBytes {
                        result.items.append(FileItem(
                            path: url.path, sizeBytes: size,
                            modified: values.contentModificationDate, lastUsed: nil))
                    }
                    continue
                }

                guard values.isRegularFile == true else { continue }
                let size = Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
                if size >= minBytes {
                    result.items.append(FileItem(
                        path: url.path, sizeBytes: size,
                        modified: values.contentModificationDate, lastUsed: nil))
                }
            }
        }
        return result
    }

    /// Allocated size of a directory tree, bounded by entries + deadline.
    /// Hidden files are counted (caches hide plenty); symlinks are not followed.
    private static func directorySize(of url: URL, deadline: Date,
                                      maxEntries: Int) -> (bytes: Int64, truncated: Bool) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isSymbolicLinkKey,
            .fileSizeKey, .totalFileAllocatedSizeKey
        ]
        guard let enumerator = fm.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [],
            errorHandler: { _, _ in true }) else {
            return (0, false)
        }
        var total: Int64 = 0
        var count = 0
        var truncated = false
        while let child = enumerator.nextObject() as? URL {
            count += 1
            if count > maxEntries {
                truncated = true
                break
            }
            if count % 1024 == 0, Date() > deadline {
                truncated = true
                break
            }
            guard let values = try? child.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values.isRegularFile == true {
                total += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
            }
        }
        return (total, truncated)
    }

    @MainActor
    static func largestFiles(state: AppState) {
        state.addLog(speaker: "SYSTEM",
                     text: "Largest files scan shuru — Movies, Downloads, Documents, Desktop, Pictures.")
        Task { @MainActor in
            let scan = await Task.detached(priority: .utility) {
                HealthModule.scanUserFolders(minBytes: 100 * HealthModule.mb)
            }.value

            let top = Array(scan.items.sorted { $0.sizeBytes > $1.sizeBytes }.prefix(50))
            state.largestFiles = top
            let totalBytes = top.reduce(Int64(0)) { $0 + $1.sizeBytes }

            if let biggest = top.first {
                state.reply("Scan done, sir. \(top.count) sabse badi files mili, "
                    + "total \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)). "
                    + "Sabse badi: \(biggest.name) (\(biggest.displaySize)).")
                let listing = top.prefix(5)
                    .map { "\($0.name) — \($0.displaySize)" }
                    .joined(separator: "; ")
                state.addLog(speaker: "SYSTEM", text: "Top 5 largest: \(listing)")
            } else {
                state.reply("Scan done, sir. 100 MB se badi koi file nahi mili in folders mein.")
            }
            logScanCaveats(state: state, scan: scan)
        }
    }

    @MainActor
    static func staleFiles(state: AppState) {
        state.addLog(speaker: "SYSTEM",
                     text: "Stale files scan shuru — 50 MB se badi, 180+ din se unused.")
        Task { @MainActor in
            let outcome = await Task.detached(priority: .utility) {
                () -> (items: [FileItem], scan: ScanResult, spotlightCount: Int) in
                let scan = HealthModule.scanUserFolders(minBytes: 50 * HealthModule.mb)
                let cutoff = Date().addingTimeInterval(-180 * 24 * 3600)
                var stale: [(item: FileItem, effective: Date)] = []
                var spotlightCount = 0
                // Bound the Spotlight lookups: oldest-modified first.
                let candidates = scan.items
                    .sorted { ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) }
                    .prefix(5000)
                for candidate in candidates {
                    let lastUsed = HealthModule.spotlightLastUsedDate(path: candidate.path)
                    if lastUsed != nil { spotlightCount += 1 }
                    guard let effective = lastUsed ?? candidate.modified,
                          effective <= cutoff else { continue }
                    stale.append((FileItem(path: candidate.path,
                                           sizeBytes: candidate.sizeBytes,
                                           modified: candidate.modified,
                                           lastUsed: lastUsed),
                                  effective))
                }
                stale.sort {
                    if $0.effective != $1.effective { return $0.effective < $1.effective }
                    return $0.item.sizeBytes > $1.item.sizeBytes
                }
                return (Array(stale.prefix(50).map { $0.item }), scan, spotlightCount)
            }.value

            state.staleFiles = outcome.items
            let totalBytes = outcome.items.reduce(Int64(0)) { $0 + $1.sizeBytes }
            if let oldest = outcome.items.first {
                let when = oldest.lastUsed ?? oldest.modified
                let whenText = when.map { dateString($0) } ?? "unknown date"
                state.reply("\(outcome.items.count) purani badi files mili, sir — "
                    + "total \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)). "
                    + "Sabse purani: \(oldest.name) (\(oldest.displaySize), last used \(whenText)).")
            } else {
                state.reply("Koi stale badi file nahi mili, sir. Sab kuch recent use mein lagta hai.")
            }
            state.addLog(speaker: "SYSTEM",
                         text: "Stale check used Spotlight last-used date where Spotlight provides it "
                             + "(\(outcome.spotlightCount) files), otherwise last-modified date. "
                             + "Spotlight metadata can be missing for files never opened via Finder.")
            logScanCaveats(state: state, scan: outcome.scan)
        }
    }

    @MainActor
    private static func logScanCaveats(state: AppState, scan: ScanResult) {
        if scan.truncated {
            state.addLog(speaker: "SYSTEM",
                         text: "Scan time/entry limit par roka gaya (\(scan.scannedEntries) entries) — results partial ho sakte hain.")
        }
        if scan.errorCount > 0 {
            state.addLog(speaker: "SYSTEM",
                         text: "\(scan.errorCount) jagah permission error aaya. Full Disk Access dene se scan pura hoga (System Settings > Privacy & Security > Full Disk Access).")
        }
    }

    /// Spotlight kMDItemLastUsedDate for a path, nil when Spotlight has none.
    private static func spotlightLastUsedDate(path: String) -> Date? {
        guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString) else {
            return nil
        }
        guard let raw = MDItemCopyAttribute(item, kMDItemLastUsedDate) else {
            return nil
        }
        return raw as? Date
    }

    // MARK: - Duplicates

    /// Duplicate candidates from the already-scanned large/stale files.
    /// Grouping is by exact byte size (with exact name+size matches being
    /// the high-confidence ones). This is NOT content hashing — candidates
    /// must be verified before deleting, which the log states plainly.
    /// Returns copies beyond the first in each group, largest first.
    @MainActor
    static func duplicates(state: AppState) -> [FileItem] {
        var byPath: [String: FileItem] = [:]
        for item in state.largestFiles + state.staleFiles {
            byPath[item.path] = item
        }
        let scanned = Array(byPath.values)
        guard !scanned.isEmpty else {
            state.addLog(speaker: "SYSTEM",
                         text: "Duplicates check ke liye pehle largest-files scan chalao, sir.")
            return []
        }

        var bySize: [Int64: [FileItem]] = [:]
        for item in scanned where item.sizeBytes > 0 {
            bySize[item.sizeBytes, default: []].append(item)
        }

        var extras: [FileItem] = []
        var exactNameGroups = 0
        for (_, group) in bySize where group.count > 1 {
            let sorted = group.sorted { $0.path < $1.path }
            // High confidence when names also match exactly.
            let names = Set(sorted.map { $0.name.lowercased() })
            if names.count < sorted.count { exactNameGroups += 1 }
            extras.append(contentsOf: sorted.dropFirst())
        }
        extras.sort { $0.sizeBytes > $1.sizeBytes }
        let bounded = Array(extras.prefix(50))
        let reclaimable = bounded.reduce(Int64(0)) { $0 + $1.sizeBytes }

        if bounded.isEmpty {
            state.addLog(speaker: "JARVIS",
                         text: "Scanned badi files mein koi duplicate candidate nahi mila, sir.")
        } else {
            state.addLog(speaker: "JARVIS",
                         text: "\(bounded.count) duplicate candidates mile (\(exactNameGroups) groups mein naam bhi exact same hai), "
                             + "lagbhag \(ByteCountFormatter.string(fromByteCount: reclaimable, countStyle: .file)) reclaim ho sakta hai. "
                             + "Ye size-based match hai, content hash nahi — delete se pehle confirm kar lena.")
        }
        return bounded
    }

    // MARK: - Caches

    private struct CacheScan {
        var items: [FileItem] = []
        var clearableBytes: Int64 = 0
        var truncated: Bool = false
    }

    static func cacheItems() -> [FileItem] {
        scanCaches().items
    }

    /// Sizes of ~/Library/Caches subfolders plus known editor cache/backup
    /// locations when present. Locations outside ~/Library/Caches (Final Cut
    /// backups, DaVinci CacheClip, Adobe media cache) are listed for
    /// visibility only — clearCaches never touches them, and Final Cut
    /// render files inside .fcpbundle libraries are never listed here.
    private static func scanCaches() -> CacheScan {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let cachesRoot = home.appendingPathComponent("Library/Caches", isDirectory: true)
        let deadline = Date().addingTimeInterval(45)
        var scan = CacheScan()
        var seenPaths: [String] = []

        func addItem(at url: URL) {
            let path = url.standardizedFileURL.path
            // Skip anything already covered by a listed parent folder.
            if seenPaths.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                return
            }
            guard fm.fileExists(atPath: path) else { return }
            let size: Int64
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                let measured = directorySize(of: url, deadline: deadline, maxEntries: 60_000)
                size = measured.bytes
                if measured.truncated { scan.truncated = true }
            } else if let attrs = try? fm.attributesOfItem(atPath: path),
                      let bytes = attrs[.size] as? NSNumber {
                size = bytes.int64Value
            } else {
                size = 0
            }
            guard size > 0 else { return }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
            scan.items.append(FileItem(path: path, sizeBytes: size,
                                       modified: modified, lastUsed: nil))
            seenPaths.append(path)
        }

        // 1) Every ~/Library/Caches subfolder.
        if let subfolders = try? fm.contentsOfDirectory(
            at: cachesRoot, includingPropertiesForKeys: nil, options: []) {
            for folder in subfolders {
                if Date() > deadline {
                    scan.truncated = true
                    break
                }
                addItem(at: folder)
            }
        }

        // 2) Known editor locations (listed only; most live outside Caches).
        let editorLocations = [
            "Movies/Final Cut Backups",
            "Library/Application Support/Blackmagic Design/DaVinci Resolve/CacheClip",
            "Movies/CacheClip",
            "Library/Application Support/Adobe/Common/Media Cache Files",
            "Library/Application Support/Adobe/Common/Media Cache",
            "Library/Containers/com.apple.FinalCut/Data/Library/Caches"
        ]
        for relative in editorLocations {
            addItem(at: home.appendingPathComponent(relative))
        }

        scan.items.sort { $0.sizeBytes > $1.sizeBytes }
        scan.clearableBytes = scan.items
            .filter { isSafeCacheItem($0) }
            .reduce(Int64(0)) { $0 + $1.sizeBytes }
        return scan
    }

    /// Safe to clear = strictly inside ~/Library/Caches, not protected,
    /// and big enough to be worth it.
    private static func isSafeCacheItem(_ item: FileItem) -> Bool {
        let cachesRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches").standardizedFileURL.path
        let path = URL(fileURLWithPath: item.path).standardizedFileURL.path
        guard path.hasPrefix(cachesRoot + "/") else { return false }
        let lower = path.lowercased()
        if protectedCacheMarkers.contains(where: { lower.contains($0) }) {
            return false
        }
        return item.sizeBytes >= mb
    }

    /// Computes caches, filters to safe-to-clear, and hands the list to
    /// `confirm` on the main actor. Nothing is deleted here — the caller
    /// confirms with Jay, then calls trashItems.
    @MainActor
    static func clearCaches(state: AppState, confirm: @escaping ([FileItem]) -> Void) {
        state.addLog(speaker: "SYSTEM", text: "Cache sizes measure kar raha hoon, sir.")
        Task { @MainActor in
            let scan = await Task.detached(priority: .utility) {
                HealthModule.scanCaches()
            }.value
            state.cacheItems = scan.items

            let safe = scan.items.filter { isSafeCacheItem($0) }
            let listedOnly = scan.items.count - safe.count
            let total = safe.reduce(Int64(0)) { $0 + $1.sizeBytes }

            if safe.isEmpty {
                state.reply("Clear karne layak bada cache nahi mila, sir.")
            } else {
                state.addLog(speaker: "JARVIS",
                             text: "\(safe.count) cache folders clear ho sakte hain, "
                                 + "total \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)). "
                                 + "\(listedOnly) locations sirf listed hain (editor backups/render areas — main unhe nahi chhoonga). "
                                 + "Editors band karke confirm karo; files Trash mein jayengi, space Trash empty karne par milega.")
            }
            if scan.truncated {
                state.addLog(speaker: "SYSTEM",
                             text: "Cache scan limit par roka gaya — kuch sizes asal se kam dikh sakte hain.")
            }
            confirm(safe)
        }
    }

    // MARK: - Trash (only deletion path)

    /// Moves items to Trash. Refuses system paths, the home folder itself,
    /// and the standard home content folders themselves. Never deletes
    /// permanently. Returns how many moved and which failed (with reason).
    static func trashItems(_ items: [FileItem]) -> (moved: Int, failed: [String]) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL.path
        let protectedPrefixes = ["/System", "/Library", "/Applications",
                                 "/usr", "/bin", "/sbin", "/etc", "/private"]
        let protectedExact: Set<String> = [
            "/", home,
            home + "/Movies", home + "/Downloads", home + "/Documents",
            home + "/Desktop", home + "/Pictures", home + "/Library",
            home + "/Library/Caches"
        ]

        var moved = 0
        var failed: [String] = []
        for item in items {
            let url = URL(fileURLWithPath: item.path).standardizedFileURL
            // Resolve symlinks for the safety check so a link inside a safe
            // folder cannot point the Trash operation at a system path.
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path

            if protectedExact.contains(resolved)
                || protectedPrefixes.contains(where: {
                    resolved == $0 || resolved.hasPrefix($0 + "/")
                }) {
                failed.append("\(item.path) — protected path, refuse kiya")
                AuditLog.append("TRASH REFUSED (protected): \(item.path)")
                continue
            }
            guard fm.fileExists(atPath: url.path) else {
                failed.append("\(item.path) — file mili nahi")
                continue
            }
            do {
                var resulting: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &resulting)
                moved += 1
                AuditLog.append("TRASHED: \(item.path) (\(item.displaySize))")
            } catch {
                failed.append("\(item.path) — \(error.localizedDescription)")
                AuditLog.append("TRASH FAILED: \(item.path) — \(error.localizedDescription)")
            }
        }
        return (moved, failed)
    }

    // MARK: - Weekly report

    @MainActor
    static func weeklyReport(state: AppState) -> URL? {
        let fm = FileManager.default
        let folder = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/JarvisReports", isDirectory: true)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            state.addLog(speaker: "SYSTEM",
                         text: "Report folder nahi ban paya: \(error.localizedDescription)")
            return nil
        }

        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let fileURL = folder.appendingPathComponent(
            "Jarvis-Health-\(dayFormatter.string(from: Date())).md")

        let health = state.health
        var md = "# Jarvis Mac Health Report — \(dayFormatter.string(from: Date()))\n\n"
        md += "Generated: \(dateTimeString(Date()))\n\n"

        md += "## Battery\n\n"
        md += "- Charge: \(health.battery.percent.map { "\($0)%" } ?? "Unknown")"
        md += health.battery.isCharging ? " (charging)\n" : "\n"
        md += "- Cycle count: \(health.battery.cycleCount.map(String.init) ?? "Unknown")\n"
        md += "- Maximum capacity: \(health.battery.maxCapacityPercent.map { "\($0)%" } ?? "Unknown")\n"
        md += "- Condition: \(health.battery.condition)\n\n"

        md += "## Storage\n\n"
        md += "- Total: \(formatGB(health.storage.totalGB))\n"
        md += "- Used: \(formatGB(health.storage.usedGB)) (\(String(format: "%.1f", health.storage.usedPercent))%)\n"
        md += "- Free: \(formatGB(health.storage.freeGB))\n\n"

        md += "## Top Processes (by CPU)\n\n"
        if health.topProcesses.isEmpty {
            md += "_No process data — run a health refresh first._\n\n"
        } else {
            md += "| Process | PID | CPU % | Memory MB |\n|---|---:|---:|---:|\n"
            for proc in health.topProcesses {
                let name = proc.name.replacingOccurrences(of: "|", with: "\\|")
                md += "| \(name) | \(proc.pid) | \(String(format: "%.1f", proc.cpuPercent)) | \(String(format: "%.0f", proc.memoryMB)) |\n"
            }
            md += "\n"
        }

        md += "## Suggestions\n\n"
        if health.suggestions.isEmpty {
            md += "- _Run a health refresh for suggestions._\n"
        } else {
            for suggestion in health.suggestions {
                md += "- \(suggestion)\n"
            }
        }
        md += "\n"

        md += fileSection(title: "Largest Files (top 10)",
                          items: Array(state.largestFiles.prefix(10)),
                          emptyNote: "Not scanned yet — run the largest-files scan.")
        md += fileSection(title: "Stale Files, 180+ days unused (top 10)",
                          items: Array(state.staleFiles.prefix(10)),
                          emptyNote: "Not scanned yet — run the stale-files scan.")
        md += fileSection(title: "Caches & Editor Cache Locations (top 10)",
                          items: Array(state.cacheItems.prefix(10)),
                          emptyNote: "Not measured yet — run a health refresh or cache check.")

        let agents = loginItems()
        md += "## Login Agents (~/Library/LaunchAgents)\n\n"
        if agents.isEmpty {
            md += "_None found. Note: SMAppService login items are not listed here._\n\n"
        } else {
            for agent in agents { md += "- \(agent)\n" }
            md += "\n_SMAppService login items (System Settings > Login Items) are not enumerable here._\n\n"
        }

        md += "## Notes\n\n"
        md += "- Deletions by Jarvis are Trash-only; space is reclaimed when Trash is emptied.\n"
        md += "- Stale dates use Spotlight last-used metadata where available, otherwise last-modified.\n"
        md += "- Full Disk Access improves scan completeness (System Settings > Privacy & Security).\n"

        do {
            try md.write(to: fileURL, atomically: true, encoding: .utf8)
        } catch {
            state.addLog(speaker: "SYSTEM",
                         text: "Report likh nahi paya: \(error.localizedDescription)")
            return nil
        }
        state.reply("Weekly health report ready hai, sir: \(fileURL.path)")
        return fileURL
    }

    private static func fileSection(title: String, items: [FileItem],
                                    emptyNote: String) -> String {
        var md = "## \(title)\n\n"
        guard !items.isEmpty else {
            return md + "_\(emptyNote)_\n\n"
        }
        md += "| File | Size | Last used / modified |\n|---|---:|---|\n"
        for item in items {
            let name = item.name.replacingOccurrences(of: "|", with: "\\|")
            let when = (item.lastUsed ?? item.modified).map { dateString($0) } ?? "—"
            md += "| \(name) | \(item.displaySize) | \(when) |\n"
            md += "| `\(item.path)` | | |\n"
        }
        md += "\n"
        return md
    }

    // MARK: - Formatting helpers

    private static func formatGB(_ value: Double) -> String {
        if value >= 100 { return String(format: "%.0f GB", value) }
        return String(format: "%.1f GB", value)
    }

    private static func dateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_IN")
        formatter.dateFormat = "d MMM yyyy"
        return formatter.string(from: date)
    }

    private static func dateTimeString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_IN")
        formatter.dateFormat = "d MMM yyyy, h:mm a"
        return formatter.string(from: date)
    }
}
