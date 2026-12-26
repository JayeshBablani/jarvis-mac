// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Bundle ID: com.jayeshbablani.jarvis
//
// v0.9.9 ALL-APP STATUS / ACTIONS (Jay: "generic thing, all apps,
// not just Chrome — full disk access diya hai, kaam karna chahiye").
//
// Honest mechanics:
//  * Browser downloads: Chrome/Safari write partial files
//    (.crdownload / .download) into ~/Downloads — size + age are
//    readable with Full Disk Access, so status is real. Exact %
//    needs total size, which the partial file does not carry.
//  * Google Drive WEB upload % lives only inside the browser tab;
//    no app can read it. Drive desktop sync temp/partial files and
//    recent Drive-folder files ARE checked; otherwise we say so
//    plainly and offer to open Drive — never fake a percentage.
//  * Current Safari/Chrome page: title/URL via AppleScript;
//    page text via JavaScript-from-Apple-Events when Jay enabled
//    it, else fetch the URL directly and summarise that.
//  * YouTube Music: open the search in Chrome and try to start
//    the first result; autoplay policy may need one click — said
//    honestly if playback cannot be confirmed.
//  * Terminal: Jay dictates a command; safe allowlisted commands
//    run in Terminal, dangerous ones need confirmation first
//    (router gates), destructive patterns are refused outright.

import Foundation
import AppKit

enum AppActions {

    // MARK: - Download / upload status (all apps)

    static func transferStatus(hindi: Bool) -> String {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var lines: [String] = []

        // Partial downloads anywhere common: Downloads + Desktop.
        let partialExts = ["crdownload", "download", "part", "partial", "tmp"]
        var partials: [(name: String, bytes: Int64, modified: Date)] = []
        for folder in ["Downloads", "Desktop"] {
            let dir = home.appendingPathComponent(folder, isDirectory: true)
            let items = (try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
            for item in items where partialExts.contains(item.pathExtension.lowercased()) {
                let values = try? item.resourceValues(
                    forKeys: [.fileSizeKey, .contentModificationDateKey])
                partials.append((item.lastPathComponent,
                                 Int64(values?.fileSize ?? 0),
                                 values?.contentModificationDate ?? .distantPast))
            }
        }
        partials.sort { $0.modified > $1.modified }
        if partials.isEmpty {
            lines.append(hindi
                ? "Sir, Downloads/Desktop me koi aadha download nahi dikh raha — ya toh complete ho gaya, ya browser ne kahin aur save kiya hai."
                : "Sir, no partial download is visible in Downloads/Desktop — it has either finished, or the browser saved it elsewhere.")
            // Most recent finished download as a sanity anchor.
            let dir = home.appendingPathComponent("Downloads", isDirectory: true)
            let items = ((try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? [])
                .sorted {
                    (($0 as URL).resourceValuesOrNil?.contentModificationDate ?? .distantPast)
                        > (($1 as URL).resourceValuesOrNil?.contentModificationDate ?? .distantPast)
                }
            if let latest = items.first,
               let modified = latest.resourceValuesOrNil?.contentModificationDate,
               Date().timeIntervalSince(modified) < 3600 {
                lines.append(hindi
                    ? "Sabse recent file: \(latest.lastPathComponent) (\(sizeText(Int64(latest.resourceValuesOrNil?.fileSize ?? 0)))) — lagta hai download complete hai."
                    : "Most recent file: \(latest.lastPathComponent) (\(sizeText(Int64(latest.resourceValuesOrNil?.fileSize ?? 0)))) — the download looks complete.")
            }
        } else {
            for partial in partials.prefix(4) {
                let age = Int(Date().timeIntervalSince(partial.modified))
                let fresh = age < 20
                lines.append(hindi
                    ? "\(partial.name): \(sizeText(partial.bytes)) aa gaya hai, \(fresh ? "abhi bhi download ho raha hai" : "aakhri change \(age) second pehle — ruka hua lagta hai"). Exact percent partial file me nahi hota, sir."
                    : "\(partial.name): \(sizeText(partial.bytes)) downloaded so far, \(fresh ? "still actively downloading" : "last change \(age)s ago — looks stalled"). The partial file does not carry an exact percentage, sir.")
            }
        }

        // Google Drive: desktop sync partials + recent Drive files.
        let cloud = home.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        let drives = ((try? fm.contentsOfDirectory(at: cloud, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.lowercased().contains("googledrive") }
        if drives.isEmpty {
            lines.append(hindi
                ? "Google Drive ka desktop app sync folder nahi mila — web upload ka percent sirf browser tab ke andar dikhta hai, koi app use padh nahi sakta. Boliye toh Drive khol deta hoon."
                : "No Google Drive desktop sync folder found — a web upload's percentage exists only inside the browser tab; no app can read it. Say the word and I will open Drive.")
        } else {
            var drivePartials: [String] = []
            var recent: [(String, Date)] = []
            for drive in drives {
                if let enumerator = fm.enumerator(
                    at: drive, includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsHiddenFiles]) {
                    var count = 0
                    for case let file as URL in enumerator {
                        count += 1
                        if count > 4000 { break }
                        let ext = file.pathExtension.lowercased()
                        if ["tmp", "partial", "part"].contains(ext) {
                            drivePartials.append(file.lastPathComponent)
                        }
                        if let modified = file.resourceValuesOrNil?.contentModificationDate,
                           Date().timeIntervalSince(modified) < 1800 {
                            recent.append((file.lastPathComponent, modified))
                        }
                    }
                }
            }
            if !drivePartials.isEmpty {
                lines.append(hindi
                    ? "Drive sync abhi chal raha hai — \(drivePartials.count) temp/partial file(s): \(drivePartials.prefix(3).joined(separator: ", "))."
                    : "Drive sync is active — \(drivePartials.count) temp/partial file(s): \(drivePartials.prefix(3).joined(separator: ", ")).")
            } else if let latest = recent.sorted(by: { $0.1 > $1.1 }).first {
                lines.append(hindi
                    ? "Drive me koi partial nahi hai; sabse recent file \(latest.0) hai — upload/sync complete lagta hai."
                    : "No Drive partials; most recent file is \(latest.0) — upload/sync looks complete.")
            } else {
                lines.append(hindi
                    ? "Drive folder shaant hai — koi upload chal raha nahi lagta."
                    : "The Drive folder is quiet — no upload appears to be running.")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - Current browser page (loaded? summary)

    /// Returns (title, url, pageText?) for front Safari/Chrome tab.
    static func currentPage(browser: String) -> (title: String, url: String, text: String?) {
        let app = browser == "safari" ? "Safari" : "Google Chrome"
        let titleScript = browser == "safari"
            ? "tell application \"Safari\" to get name of current tab of front window"
            : "tell application \"Google Chrome\" to get title of active tab of front window"
        let urlScript = browser == "safari"
            ? "tell application \"Safari\" to get URL of current tab of front window"
            : "tell application \"Google Chrome\" to get URL of active tab of front window"
        let title = SystemControl.runProcess(
            executable: "/usr/bin/osascript", arguments: ["-e", titleScript]).output
        let url = SystemControl.runProcess(
            executable: "/usr/bin/osascript", arguments: ["-e", urlScript]).output
        // Page text + readyState via JS-from-Apple-Events (needs the
        // browser's "Allow JavaScript from Apple Events" toggle).
        let js = "document.readyState + '|||' + (document.body ? document.body.innerText.slice(0,6000) : '')"
        let jsScript = browser == "safari"
            ? "tell application \"Safari\" to do JavaScript \"\(js)\" in current tab of front window"
            : "tell application \"Google Chrome\" to execute active tab of front window javascript \"\(js)\""
        let jsResult = SystemControl.runProcess(
            executable: "/usr/bin/osascript", arguments: ["-e", jsScript])
        var text: String? = nil
        if jsResult.succeeded, jsResult.output.contains("|||") {
            let parts = jsResult.output.components(separatedBy: "|||")
            let ready = parts.first ?? ""
            let body = parts.dropFirst().joined(separator: "|||")
            text = "[loaded: \(ready)] " + body
        }
        _ = app
        return (title, url, text)
    }

    static func pageSummary(browser: String, hindi: Bool) async -> String {
        let page = currentPage(browser: browser)
        guard !page.url.isEmpty, page.url.hasPrefix("http") else {
            return hindi
                ? "Sir, \(browser == "safari" ? "Safari" : "Chrome") ka current page padh nahi paya — browser khula hai aur Automation permission mili hai, ye check kijiye. Phir bhi main page khol ke summary kar sakta hoon agar link bol dein."
                : "Sir, I could not read the current \(browser == "safari" ? "Safari" : "Chrome") page — check the browser is open and Automation permission is granted. Give me the link and I will summarise it directly."
        }
        var bodyText = page.text ?? ""
        var loadedNote = ""
        if bodyText.hasPrefix("[loaded:") {
            if let end = bodyText.firstIndex(of: "]") {
                loadedNote = String(bodyText[..<end]).replacingOccurrences(of: "[loaded: ", with: "")
                bodyText = String(bodyText[bodyText.index(after: end)...])
            }
        }
        if bodyText.trimmingCharacters(in: .whitespacesAndNewlines).count < 200,
           let url = URL(string: page.url),
           let (data, _) = try? await URLSession.shared.data(from: url) {
            bodyText = stripHTML(String(decoding: data, as: UTF8.self))
        }
        let clean = bodyText
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }.joined(separator: " ")
        let sentences = clean.split(separator: ".").prefix(4)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count > 25 }
        let summary = sentences.isEmpty
            ? String(clean.prefix(500))
            : sentences.joined(separator: ". ") + "."
        let loaded = loadedNote.isEmpty ? ""
            : (hindi ? " Page \(loadedNote == "complete" ? "poora load ho gaya hai" : "abhi load ho raha hai (\(loadedNote))")."
                     : " The page is \(loadedNote == "complete" ? "fully loaded" : "still loading (\(loadedNote))").")
        return hindi
            ? "Sir, \(browser == "safari" ? "Safari" : "Chrome") par \"\(page.title)\" khula hai.\(loaded) Summary: \(summary)"
            : "Sir, \(browser == "safari" ? "Safari" : "Chrome") is showing \"\(page.title)\".\(loaded) Summary: \(summary)"
    }

    private static func stripHTML(_ html: String) -> String {
        var text = html
        for tag in ["script", "style", "noscript"] {
            while let start = text.range(of: "<\(tag)", options: .caseInsensitive),
                  let end = text.range(of: "</\(tag)>", options: .caseInsensitive,
                                        range: start.lowerBound..<text.endIndex) {
                text.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        text = text.replacingOccurrences(
            of: "<[^>]+>", with: " ", options: .regularExpression)
        for (entity, replacement) in [("&amp;", "&"), ("&lt;", "<"),
                                      ("&gt;", ">"), ("&quot;", "\""),
                                      ("&#39;", "'"), ("&nbsp;", " ")] {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        return text
    }

    // MARK: - YouTube Music play

    static func playYouTubeMusic(song: String, hindi: Bool) -> String {
        var components = URLComponents(string: "https://music.youtube.com/search")!
        components.queryItems = [URLQueryItem(name: "q", value: song)]
        guard let url = components.url else {
            return hindi ? "Sir, gaana samajh nahi aaya." : "Sir, I did not catch the song."
        }
        _ = SystemControl.openURL(url, inChrome: true)
        // After the page loads, click the first song result / play
        // button via JS-from-Apple-Events. Autoplay policy may
        // still require one click; we never claim playing blindly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            let js = """
            (function(){var b=document.querySelector('ytmusic-responsive-list-item-renderer ytmusic-play-button-renderer, ytmusic-shelf-renderer ytmusic-play-button-renderer, tp-yt-paper-icon-button.play-pause-button'); if(b){b.click(); return 'clicked';} var r=document.querySelector('ytmusic-responsive-list-item-renderer a'); if(r){r.click(); return 'opened';} return 'none';})()
            """
            let script = "tell application \"Google Chrome\" to execute active tab of front window javascript \"\(js.replacingOccurrences(of: "\"", with: "\\\""))\""
            let result = SystemControl.runProcess(
                executable: "/usr/bin/osascript", arguments: ["-e", script])
            AuditLog.append("YouTube Music play attempt '\(song)': \(result.output)")
        }
        return hindi
            ? "Sir, Chrome me YouTube Music par \"\(song)\" khol diya hai aur pehla result chalane ki koshish kar raha hoon. Agar awaaz na aaye toh ek click play par karna padega — browser autoplay rokta hai."
            : "Sir, I have opened \"\(song)\" on YouTube Music in Chrome and am starting the first result. If you hear nothing, one click on play may be needed — browsers block autoplay."
    }

    // MARK: - Terminal command (dictated, gated)

    enum TerminalVerdict { case safe, confirm, refuse }

    static func terminalVerdict(_ command: String) -> TerminalVerdict {
        let cmd = command.lowercased().trimmingCharacters(in: .whitespaces)
        let refuse = ["rm -rf", "rm -fr", "sudo rm", "mkfs", "dd if=",
                      ":(){", "chmod -r 777 /", "curl", "| sh", "| bash",
                      "shutdown", "reboot", "diskutil erase", "> /dev/"]
        if refuse.contains(where: { cmd.contains($0) }) { return .refuse }
        let safePrefixes = ["ls", "pwd", "whoami", "date", "echo", "brew --version",
                            "brew list", "git status", "git log", "df -h",
                            "sw_vers", "uptime", "which", "open .", "cat ",
                            "head ", "tail ", "ping -c"]
        if safePrefixes.contains(where: { cmd == $0 || cmd.hasPrefix($0 + " ") || cmd.hasPrefix($0) }) {
            return .safe
        }
        return .confirm
    }

    static func runInTerminal(_ command: String) -> String {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "\(escaped)"
        end tell
        """
        let result = SystemControl.runProcess(
            executable: "/usr/bin/osascript", arguments: ["-e", script])
        AuditLog.append("Terminal command run: \(command) status=\(result.status)")
        return result.succeeded
            ? "Terminal me chala diya, sir: \(command)"
            : "Sir, Terminal command nahi chala: \(result.output)"
    }
}

private extension URL {
    var resourceValuesOrNil: URLResourceValues? {
        try? resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    }
}
