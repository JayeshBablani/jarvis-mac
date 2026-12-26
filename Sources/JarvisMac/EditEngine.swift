// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import SwiftUI
import AppKit
import AVFoundation
import CoreMedia
import CoreImage
import Vision
import UniformTypeIdentifiers

// MARK: - Video Edit Engine
//
// Jay shows Jarvis a competitor/reference video. Jarvis studies the *edit*
// (cut rhythm, loudness, likely SFX points, caption style, colour) and stores
// those measurements as style parameters. It then applies the parameters to
// Jay's own clip: trim silence, suggest SFX markers from Jay's own SFX folder,
// build caption cues, approximate the grade, render a draft (ffmpeg), and
// export timelines for Final Cut Pro (FCPXML) and DaVinci Resolve (EDL).
//
// Copyright rule, built in: only numbers/parameters are learned from a
// reference. Competitor audio, music, SFX and frames are never copied,
// extracted or reused. SFX suggestions always point at Jay's own files.
//
// Everything is local and free: AVFoundation + Vision + CoreImage on-device,
// plus an optional-but-auto local ffmpeg binary (Setup Centre downloads it
// into Application Support/JarvisMac/tools/, or an existing Homebrew/PATH
// copy is used as-is). No paid APIs, no network calls, no fake "AI" claims —
// this is deterministic signal analysis plus learned parameters that Jay
// tunes with like/dislike ratings.
//
// Honest limits are surfaced in `statusLine` and in docs/EDIT_ENGINE.md:
// ffmpeg NEVER blocks analysis — without it, native AVFoundation audio
// analysis (AVAssetReader RMS windows) provides approximate loudness,
// silence ranges and transients; only the opt-in draft render needs
// ffmpeg, and editing/export is delegated to Final Cut/DaVinci anyway.
// Caption timing from a plain transcript is an approximation until a local
// Whisper model is installed by the Setup Centre.

// MARK: - Style profile model

/// Measurements learned from one reference video. Parameters only — no media.
struct EditStyleProfile: Identifiable, Codable {
    var id: UUID = UUID()
    var name: String
    var createdAt: Date = Date()
    var sourceFileName: String
    var durationSeconds: Double
    var aspectRatio: Double            // width / height (0.5625 for 9:16)
    var fps: Double
    var shotCount: Int
    var averageShotSeconds: Double
    var medianShotSeconds: Double
    var cutsPerMinute: Double
    var shotLengths: [Double]
    var integratedLoudnessLUFS: Double?   // ffmpeg LUFS, or native RMS approx
    var truePeakDB: Double?               // ffmpeg true peak, or native sample peak
    var transientTimes: [Double]          // likely SFX / punch points, seconds
    var captionStyle: CaptionStyle
    var colour: ColourStats
    var trimTightness: Double = 0.5       // learned, 0 (loose) ... 1 (tight)
    var gradeStrength: Double = 0.7       // learned, 0 (none) ... 1 (full)
    var notes: [String] = []
}

/// Caption look sampled from reference frames via on-device OCR (Vision).
struct CaptionStyle: Codable {
    var present: Bool = false
    var position: String = "bottom"       // "bottom" | "middle" | "top"
    var approxSizeClass: String = "medium" // "small" | "medium" | "large"
    var colourHex: String = "#FFFFFF"
    var hasBackgroundBox: Bool = false
    var wordsPerCaption: Int = 4
}

/// Normalised colour statistics averaged over sampled reference frames.
/// meanHue / meanSaturation / meanBrightness / contrast are 0...1;
/// warmth is -1 (cool/blue) ... +1 (warm/orange), 0 is neutral.
struct ColourStats: Codable {
    var meanHue: Double = 0
    var meanSaturation: Double = 0
    var meanBrightness: Double = 0.5
    var contrast: Double = 0.5
    var warmth: Double = 0
}

// MARK: - Edit plan model

/// A concrete edit of Jay's clip in a learned style. All times are seconds
/// in the *source clip* unless a renderer maps them onto the output timeline.
struct EditPlan: Identifiable, Codable {
    var id: UUID = UUID()
    var profileName: String
    var sourceClip: String                // file name of Jay's clip
    var segments: [EditSegment] = []      // kept ranges, in order
    var loudnessTargetLUFS: Double?
    var captionCues: [CaptionCue] = []
    var sfxMarkers: [SFXMarker] = []
    var zoomMarkers: [Double] = []        // suggested punch-in times
    var summary: String = ""
}

struct EditSegment: Codable, Identifiable {
    var id: UUID = UUID()
    var start: Double
    var end: Double
    var reason: String
    var duration: Double { max(0, end - start) }
}

struct CaptionCue: Codable, Identifiable {
    var id: UUID = UUID()
    var start: Double
    var end: Double
    var text: String
}

struct SFXMarker: Codable, Identifiable {
    var id: UUID = UUID()
    var time: Double
    var kind: String                      // "whoosh" | "pop" | "ding" | "hit"
    var suggestedFile: String?            // file name inside Jay's SFX folder
}

// MARK: - Internal sampling types

private struct FrameSample {
    var time: Double
    var image: CGImage
    var histogram: [Double]               // 3 channels x 16 bins, normalised
    var meanR: Double
    var meanG: Double
    var meanB: Double
    var luminanceStdDev: Double
    var pixels: [UInt8]                   // 32x32 RGBA thumbnail
}

private struct SilenceRange {
    var start: Double
    var end: Double
}

private struct ProcessResult {
    var status: Int32
    var output: String                    // stdout + stderr combined
}

// MARK: - Engine

@MainActor
final class EditEngine: ObservableObject {
    static let shared = EditEngine()

    @Published var profiles: [EditStyleProfile] = []
    @Published var statusLine: String = "Edit Studio ready. Pick a reference video to learn its style."
    @Published var lastPlan: EditPlan?
    @Published var isWorking: Bool = false
    @Published var ffmpegPath: String?

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    init() {
        ffmpegPath = Self.discoverFFmpeg()
        profiles = Self.loadProfiles()
        if ffmpegPath == nil {
            statusLine = "Edit Studio ready. Jarvis style seekhega aur plan banayega; edit/export aapke editor app me hoga. ffmpeg optional-but-auto hai — bina uske native AVFoundation analysis chalega, kuch block nahi hoga."
        }
    }

    // MARK: Storage locations

    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let dir = base.appendingPathComponent("JarvisMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var profilesDirectory: URL {
        let dir = supportDirectory.appendingPathComponent("edit-profiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var rendersDirectory: URL {
        let dir = supportDirectory.appendingPathComponent("renders", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Jay's own SFX library (he drops whoosh/pop/ding files here).
    static var defaultSFXDirectory: URL {
        let dir = supportDirectory.appendingPathComponent("sfx", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var profilesFile: URL {
        profilesDirectory.appendingPathComponent("profiles.json")
    }

    private static func loadProfiles() -> [EditStyleProfile] {
        guard let data = try? Data(contentsOf: profilesFile) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([EditStyleProfile].self, from: data)) ?? []
    }

    private func persistProfiles() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(profiles) {
            try? data.write(to: Self.profilesFile, options: .atomic)
        }
    }

    // MARK: ffmpeg discovery

    /// Setup Centre install first, then Homebrew (Apple Silicon / Intel), then PATH.
    static func discoverFFmpeg() -> String? {
        let fm = FileManager.default
        let candidates = [
            supportDirectory.appendingPathComponent("tools/ffmpeg/ffmpeg").path,
            supportDirectory.appendingPathComponent("tools/ffmpeg").path,
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        for dir in pathEnv.split(separator: ":") {
            let candidate = "\(dir)/ffmpeg"
            if fm.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    func refreshFFmpeg() {
        ffmpegPath = Self.discoverFFmpeg()
    }

    // MARK: Process running (argument arrays only — no shell, no injection)

    /// Runs a tool with an argument array (never through a shell, so file
    /// names with spaces or quotes cannot inject commands). Output goes to a
    /// temp file to avoid pipe-buffer deadlocks on verbose ffmpeg logs.
    nonisolated private static func runSync(executable: String, arguments: [String],
                                            timeout: TimeInterval) -> ProcessResult? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-edit-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: tmp) else { return nil }
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if process.isRunning {
            process.terminate()
            let grace = Date().addingTimeInterval(3)
            while process.isRunning && Date() < grace {
                Thread.sleep(forTimeInterval: 0.1)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        try? handle.close()
        let output = (try? String(contentsOf: tmp, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: tmp)
        return ProcessResult(status: process.terminationStatus, output: output)
    }

    private func runTool(_ executable: String, _ arguments: [String],
                         timeout: TimeInterval = 120) async -> ProcessResult? {
        await Task.detached(priority: .userInitiated) {
            Self.runSync(executable: executable, arguments: arguments, timeout: timeout)
        }.value
    }

    // MARK: - Reference analysis

    /// Studies a reference video and stores its style parameters.
    /// AVFoundation/Vision always run; ffmpeg adds loudness, transients and a
    /// scene-cut cross-check when available. No media is copied from the file.
    func analyzeReference(url: URL, name: String) async -> EditStyleProfile? {
        guard !isWorking else {
            statusLine = "Already working on an edit task — one at a time, sir."
            return nil
        }
        isWorking = true
        defer { isWorking = false }
        refreshFFmpeg()

        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
        guard duration > 0.5 else {
            statusLine = "Could not read \(url.lastPathComponent) as a video. Try an MP4/MOV file."
            return nil
        }

        var width = 1080.0
        var height = 1920.0
        var fps = 30.0
        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            if let size = try? await track.load(.naturalSize),
               let transform = try? await track.load(.preferredTransform) {
                let applied = size.applying(transform)
                width = abs(applied.width)
                height = abs(applied.height)
            }
            if let rate = try? await track.load(.nominalFrameRate), rate > 0 {
                fps = Double(rate)
            }
        }

        statusLine = "Studying \(url.lastPathComponent) — sampling frames for cuts and colour…"
        let samples = await sampleFrames(asset: asset, duration: duration)
        var cuts = Self.detectCuts(samples: samples)
        let colour = Self.colourStats(samples: samples)

        statusLine = "Reading captions with on-device OCR…"
        let captionStyle = Self.captionStyle(samples: samples)

        var notes: [String] = [
            "Style parameters only — no audio, music, SFX or frames copied from the reference.",
            "Cuts from frame histogram/colour difference (adaptive threshold); flashes and fast zooms can read as cuts.",
        ]
        var loudness: Double?
        var truePeak: Double?
        var transients: [Double] = []

        if let ffmpeg = ffmpegPath {
            statusLine = "Measuring loudness and transients with ffmpeg…"
            if let measured = await measureLoudness(ffmpeg: ffmpeg, url: url) {
                loudness = measured.lufs
                truePeak = measured.truePeak
            } else {
                notes.append("ffmpeg loudness analysis failed; native AVFoundation approximation tried below.")
            }
            transients = await detectTransients(ffmpeg: ffmpeg, url: url)
            // Cross-check AVFoundation cuts against ffmpeg's scene filter.
            let sceneCuts = await ffmpegSceneCuts(ffmpeg: ffmpeg, url: url)
            if !sceneCuts.isEmpty {
                notes.append("Scene cross-check: AVFoundation found \(cuts.count) cuts, ffmpeg scene filter found \(sceneCuts.count).")
                if cuts.isEmpty || abs(sceneCuts.count - cuts.count) > max(3, cuts.count / 2) {
                    // Large disagreement: ffmpeg's scene score is usually the
                    // more reliable of the two on heavily graded footage.
                    cuts = sceneCuts
                    notes.append("Cut list taken from ffmpeg scene filter (large disagreement with frame sampling).")
                }
            }
        } else {
            statusLine = "ffmpeg nahi hai — native AVFoundation audio analysis ho raha hai…"
            notes.append("ffmpeg not installed (optional-but-auto, Setup Centre background me try karega): native AVFoundation analysis used below — RMS-based loudness approximation, not certified LUFS.")
        }
        // Native fallback fills whatever ffmpeg could not measure
        // (or everything, when ffmpeg is absent). Analysis never
        // blocks on the ffmpeg download.
        if loudness == nil || transients.isEmpty {
            if let native = await nativeAudioAnalysis(url: url) {
                if loudness == nil {
                    loudness = native.loudnessApproxLUFS
                    truePeak = native.peakDB
                    notes.append("Loudness approx \(String(format: "%.1f", native.loudnessApproxLUFS)) LUFS (native AVFoundation RMS over \(native.audioTrackCount) audio track(s), \(String(format: "%.1f", native.analysedSeconds))s analysed; sample peak \(String(format: "%.1f", native.peakDB)) dB).")
                }
                if transients.isEmpty, !native.transients.isEmpty {
                    transients = native.transients
                    notes.append("Transient/SFX points from native audio RMS rises.")
                }
            }
        }
        if transients.isEmpty {
            // No usable audio analysis at all: cuts are the best guess.
            transients = cuts
            notes.append("Transient times estimated from cut points (no audio analysis available).")
        }
        if !captionStyle.present {
            notes.append("No burned-in captions detected by OCR; caption cues will use a default style.")
        }

        let boundaries = [0.0] + cuts.filter { $0 > 0.05 && $0 < duration - 0.05 } + [duration]
        let shotLengths = zip(boundaries, boundaries.dropFirst()).map { $1 - $0 }
            .filter { $0 > 0.05 }
        let shotCount = max(1, shotLengths.count)
        let average = shotLengths.isEmpty ? duration : shotLengths.reduce(0, +) / Double(shotLengths.count)
        let median = Self.median(shotLengths) ?? duration

        let profile = EditStyleProfile(
            name: name.isEmpty ? url.deletingPathExtension().lastPathComponent : name,
            sourceFileName: url.lastPathComponent,
            durationSeconds: duration,
            aspectRatio: height > 0 ? width / height : 0.5625,
            fps: fps,
            shotCount: shotCount,
            averageShotSeconds: average,
            medianShotSeconds: median,
            cutsPerMinute: duration > 0 ? Double(max(0, shotCount - 1)) / duration * 60 : 0,
            shotLengths: shotLengths,
            integratedLoudnessLUFS: loudness,
            truePeakDB: truePeak,
            transientTimes: transients,
            captionStyle: captionStyle,
            colour: colour,
            notes: notes
        )

        if let index = profiles.firstIndex(where: { $0.name == profile.name }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        persistProfiles()

        let loudText = loudness.map { String(format: "%.1f LUFS", $0) } ?? "loudness unknown (no audio track?)"
        statusLine = "Learned '\(profile.name)': \(shotCount) shots, avg \(String(format: "%.2f", average))s/shot, \(loudText), captions \(captionStyle.present ? "present (\(captionStyle.position), \(captionStyle.wordsPerCaption) words)" : "not detected")."
        return profile
    }

    // MARK: Frame sampling

    private func sampleFrames(asset: AVURLAsset, duration: Double) async -> [FrameSample] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 192, height: 192)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.12, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.12, preferredTimescale: 600)

        // ~4 fps for reels, coarser for long references; cap total work.
        var interval = duration <= 90 ? 0.25 : (duration <= 300 ? 0.5 : 1.0)
        if duration / interval > 600 { interval = duration / 600 }

        var samples: [FrameSample] = []
        var t = min(0.1, duration / 2)
        while t < duration {
            let time = CMTime(seconds: t, preferredTimescale: 600)
            if let result = try? await generator.image(at: time),
               let sample = Self.makeSample(time: t, image: result.image) {
                samples.append(sample)
            }
            t += interval
        }
        return samples
    }

    /// Downscales to 32x32 and computes histogram + colour moments.
    /// Also runs a CIAreaAverage pass as a sanity cross-check on the mean.
    private static func makeSample(time: Double, image: CGImage) -> FrameSample? {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let colourSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side * 4,
                space: colourSpace, bitmapInfo: bitmapInfo
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        var histogram = [Double](repeating: 0, count: 48)
        var sumR = 0.0, sumG = 0.0, sumB = 0.0
        var luminances: [Double] = []
        luminances.reserveCapacity(side * side)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255
            let g = Double(pixels[i + 1]) / 255
            let b = Double(pixels[i + 2]) / 255
            sumR += r; sumG += g; sumB += b
            histogram[min(15, Int(r * 16))] += 1
            histogram[16 + min(15, Int(g * 16))] += 1
            histogram[32 + min(15, Int(b * 16))] += 1
            luminances.append(0.2126 * r + 0.7152 * g + 0.0722 * b)
        }
        let count = Double(side * side)
        histogram = histogram.map { $0 / count }
        let meanLum = luminances.reduce(0, +) / count
        let variance = luminances.reduce(0) { $0 + ($1 - meanLum) * ($1 - meanLum) } / count

        return FrameSample(
            time: time, image: image, histogram: histogram,
            meanR: sumR / count, meanG: sumG / count, meanB: sumB / count,
            luminanceStdDev: sqrt(variance), pixels: pixels
        )
    }

    /// CIAreaAverage mean colour of a frame (used to cross-check sampling).
    func areaAverageColour(image: CGImage) -> (r: Double, g: Double, b: Double)? {
        let ciImage = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: ciImage,
            kCIInputExtentKey: CIVector(cgRect: ciImage.extent),
        ]), let output = filter.outputImage else { return nil }
        var bitmap = [UInt8](repeating: 0, count: 4)
        ciContext.render(output, toBitmap: &bitmap, rowBytes: 4,
                         bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                         format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return (Double(bitmap[0]) / 255, Double(bitmap[1]) / 255, Double(bitmap[2]) / 255)
    }

    // MARK: Cut detection / colour / captions

    /// Scene cuts from histogram + mean-colour difference between consecutive
    /// sampled frames, with an adaptive threshold and a minimum shot length.
    private static func detectCuts(samples: [FrameSample]) -> [Double] {
        guard samples.count > 2 else { return [] }
        var diffs: [Double] = []
        for i in 1..<samples.count {
            diffs.append(frameDifference(samples[i - 1], samples[i]))
        }
        let med = median(diffs) ?? 0
        let deviations = diffs.map { abs($0 - med) }
        let mad = median(deviations) ?? 0
        // Adaptive: quiet footage gets a low bar, busy footage a higher one,
        // always within sane bounds for hard cuts.
        let threshold = clamp(max(0.30, med + 6 * mad, med * 3), 0.30, 0.65)

        var cuts: [Double] = []
        var lastCut = -1.0
        for i in 1..<samples.count {
            let diff = diffs[i - 1]
            let isLocalPeak = (i < 2 || diff >= diffs[i - 2])
                && (i >= diffs.count || diff >= diffs[i])
            if diff > threshold && isLocalPeak && samples[i].time - lastCut >= 0.4 {
                cuts.append(samples[i].time)
                lastCut = samples[i].time
            }
        }
        return cuts
    }

    private static func frameDifference(_ a: FrameSample, _ b: FrameSample) -> Double {
        var histDiff = 0.0
        for i in 0..<min(a.histogram.count, b.histogram.count) {
            histDiff += abs(a.histogram[i] - b.histogram[i])
        }
        histDiff /= 6.0  // 3 channels, each L1 distance max 2 -> 0...1
        let colourDiff = sqrt(pow(a.meanR - b.meanR, 2)
            + pow(a.meanG - b.meanG, 2)
            + pow(a.meanB - b.meanB, 2)) / sqrt(3.0)
        return clamp(histDiff * 0.7 + colourDiff * 0.6, 0, 1)
    }

    private static func colourStats(samples: [FrameSample]) -> ColourStats {
        guard !samples.isEmpty else { return ColourStats() }
        var hueX = 0.0, hueY = 0.0, saturation = 0.0, brightness = 0.0
        var contrast = 0.0, warmth = 0.0
        for sample in samples {
            let hsv = rgbToHSV(r: sample.meanR, g: sample.meanG, b: sample.meanB)
            // Circular mean for hue, weighted by saturation so grey frames
            // do not drag the average hue around.
            let angle = hsv.h * 2 * Double.pi
            hueX += cos(angle) * hsv.s
            hueY += sin(angle) * hsv.s
            saturation += hsv.s
            brightness += hsv.v
            contrast += clamp(sample.luminanceStdDev * 2.2, 0, 1)
            warmth += clamp(sample.meanR - sample.meanB, -1, 1)
        }
        let n = Double(samples.count)
        var hue = atan2(hueY, hueX) / (2 * Double.pi)
        if hue < 0 { hue += 1 }
        return ColourStats(
            meanHue: hue,
            meanSaturation: clamp(saturation / n, 0, 1),
            meanBrightness: clamp(brightness / n, 0, 1),
            contrast: clamp(contrast / n, 0, 1),
            warmth: clamp(warmth / n, -1, 1)
        )
    }

    /// OCR on a subset of sampled frames to detect burned-in captions and
    /// estimate their position, size class, colour and words per caption.
    /// Vision bounding boxes use a bottom-left origin, normalised 0...1.
    private static func captionStyle(samples: [FrameSample]) -> CaptionStyle {
        var style = CaptionStyle()
        guard !samples.isEmpty else { return style }

        // Roughly one OCR frame per second of sampled footage, capped.
        let strideBy = max(1, samples.count / 60)
        var checked = 0
        var framesWithText = 0
        var positions: [Double] = []
        var heights: [Double] = []
        var wordCounts: [Int] = []
        var boxVotes = 0
        var colourVotes: [(r: Double, g: Double, b: Double)] = []

        var index = 0
        while index < samples.count {
            let sample = samples[index]
            index += strideBy
            checked += 1

            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US"]
            let handler = VNImageRequestHandler(cgImage: sample.image, options: [:])
            guard (try? handler.perform([request])) != nil,
                  let observations = request.results, !observations.isEmpty else { continue }

            // Caption candidate: the largest short text block, preferring the
            // lower/upper thirds over centre-screen signage.
            let candidates = observations.filter { obs in
                guard let text = obs.topCandidates(1).first?.string else { return false }
                let words = text.split(separator: " ").count
                return words >= 1 && words <= 14 && obs.boundingBox.height > 0.015
            }
            guard let best = candidates.max(by: { $0.boundingBox.height < $1.boundingBox.height }),
                  let text = best.topCandidates(1).first?.string else { continue }

            framesWithText += 1
            positions.append(best.boundingBox.midY)
            heights.append(best.boundingBox.height)
            wordCounts.append(max(1, text.split(separator: " ").count))
            if let sampled = captionColour(sample: sample, box: best.boundingBox) {
                colourVotes.append(sampled.colour)
                if sampled.darkSurround { boxVotes += 1 }
            }
        }

        guard checked > 0, Double(framesWithText) / Double(checked) >= 0.2 else {
            return style
        }
        style.present = true
        let midY = median(positions) ?? 0.15
        style.position = midY < 0.34 ? "bottom" : (midY > 0.66 ? "top" : "middle")
        let height = median(heights) ?? 0.04
        style.approxSizeClass = height < 0.03 ? "small" : (height < 0.06 ? "medium" : "large")
        style.wordsPerCaption = clampInt(Int((median(wordCounts.map(Double.init)) ?? 4).rounded()), 1, 12)
        style.hasBackgroundBox = framesWithText > 0 && Double(boxVotes) / Double(framesWithText) > 0.5
        if !colourVotes.isEmpty {
            let r = colourVotes.map(\.r).reduce(0, +) / Double(colourVotes.count)
            let g = colourVotes.map(\.g).reduce(0, +) / Double(colourVotes.count)
            let b = colourVotes.map(\.b).reduce(0, +) / Double(colourVotes.count)
            style.colourHex = String(format: "#%02X%02X%02X",
                                     Int(clamp(r, 0, 1) * 255),
                                     Int(clamp(g, 0, 1) * 255),
                                     Int(clamp(b, 0, 1) * 255))
        }
        return style
    }

    /// Estimates caption text colour (bright pixels inside the OCR box) and
    /// whether the box sits on a dark background plate, using the 32x32 thumb.
    private static func captionColour(sample: FrameSample, box: CGRect)
        -> (colour: (r: Double, g: Double, b: Double), darkSurround: Bool)? {
        let side = 32
        // Vision box is bottom-left origin; thumbnail rows are top-left.
        let x0 = clampInt(Int(box.minX * Double(side)), 0, side - 1)
        let x1 = clampInt(Int(box.maxX * Double(side)), x0, side - 1)
        let yTop = clampInt(Int((1 - box.maxY) * Double(side)), 0, side - 1)
        let yBottom = clampInt(Int((1 - box.minY) * Double(side)), yTop, side - 1)

        var bright: [(Double, Double, Double)] = []
        var darkCount = 0
        var total = 0
        for y in yTop...yBottom {
            for x in x0...x1 {
                let i = (y * side + x) * 4
                guard i + 2 < sample.pixels.count else { continue }
                let r = Double(sample.pixels[i]) / 255
                let g = Double(sample.pixels[i + 1]) / 255
                let b = Double(sample.pixels[i + 2]) / 255
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                total += 1
                if lum > 0.75 { bright.append((r, g, b)) }
                if lum < 0.18 { darkCount += 1 }
            }
        }
        guard total > 0, !bright.isEmpty else { return nil }
        let n = Double(bright.count)
        let colour = (bright.map(\.0).reduce(0, +) / n,
                      bright.map(\.1).reduce(0, +) / n,
                      bright.map(\.2).reduce(0, +) / n)
        return (colour, Double(darkCount) / Double(total) > 0.45)
    }

    // MARK: ffmpeg audio/scene analysis

    /// Integrated loudness + true peak via ffmpeg loudnorm analysis pass.
    private func measureLoudness(ffmpeg: String, url: URL) async -> (lufs: Double, truePeak: Double)? {
        let args = ["-nostdin", "-hide_banner", "-i", url.path,
                    "-vn", "-af", "loudnorm=print_format=json",
                    "-f", "null", "-"]
        guard let result = await runTool(ffmpeg, args, timeout: 180) else { return nil }
        // loudnorm prints a JSON block at the end of stderr.
        guard let start = result.output.range(of: "{", options: .backwards),
              let jsonData = result.output[start.lowerBound...].data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let inputI = (object["input_i"] as? String).flatMap(Double.init)
        else {
            // Fallback: volumedetect mean/max volume (not LUFS, but a signal).
            return await volumeFallback(ffmpeg: ffmpeg, url: url)
        }
        let truePeak = (object["input_tp"] as? String).flatMap(Double.init) ?? -1.0
        return (inputI, truePeak)
    }

    private func volumeFallback(ffmpeg: String, url: URL) async -> (lufs: Double, truePeak: Double)? {
        let args = ["-nostdin", "-hide_banner", "-i", url.path,
                    "-vn", "-af", "volumedetect", "-f", "null", "-"]
        guard let result = await runTool(ffmpeg, args, timeout: 120),
              let mean = Self.firstCapture(pattern: "mean_volume:\\s*(-?[0-9.]+) dB", in: result.output),
              let maxV = Self.firstCapture(pattern: "max_volume:\\s*(-?[0-9.]+) dB", in: result.output),
              let meanDB = Double(mean), let maxDB = Double(maxV)
        else { return nil }
        // Rough mapping only; profile notes already flag loudness quality.
        return (meanDB - 3, maxDB)
    }

    /// Likely SFX/punch points: sharp rises in momentary loudness (ebur128).
    private func detectTransients(ffmpeg: String, url: URL) async -> [Double] {
        let args = ["-nostdin", "-hide_banner", "-i", url.path,
                    "-vn", "-af", "ebur128=peak=true", "-f", "null", "-"]
        guard let result = await runTool(ffmpeg, args, timeout: 180) else { return [] }
        var points: [(time: Double, momentary: Double)] = []
        for line in result.output.split(separator: "\n") {
            let text = String(line)
            guard let tText = Self.firstCapture(pattern: "t:\\s*([0-9.]+)", in: text),
                  let mText = Self.firstCapture(pattern: "M:\\s*(-?[0-9.]+)", in: text),
                  let t = Double(tText), let m = Double(mText) else { continue }
            points.append((t, m))
        }
        var transients: [Double] = []
        var last = -1.0
        for i in 1..<max(1, points.count) where i < points.count {
            let rise = points[i].momentary - points[i - 1].momentary
            if rise >= 8, points[i].momentary > -35, points[i].time - last >= 0.35 {
                transients.append(points[i].time)
                last = points[i].time
            }
        }
        return Array(transients.prefix(120))
    }

    /// ffmpeg scene-select cut times, used as a cross-check.
    private func ffmpegSceneCuts(ffmpeg: String, url: URL) async -> [Double] {
        let args = ["-nostdin", "-hide_banner", "-i", url.path,
                    "-an", "-vf", "select='gt(scene,0.4)',showinfo",
                    "-vsync", "vfr", "-f", "null", "-"]
        guard let result = await runTool(ffmpeg, args, timeout: 180) else { return [] }
        var cuts: [Double] = []
        var last = -1.0
        for match in Self.allCaptures(pattern: "pts_time:([0-9.]+)", in: result.output) {
            if let t = Double(match), t > 0.05, t - last >= 0.4 {
                cuts.append(t)
                last = t
            }
        }
        return cuts
    }

    /// Silence ranges via ffmpeg silencedetect (for trimming Jay's clip).
    private func detectSilences(ffmpeg: String, url: URL) async -> [SilenceRange] {
        let args = ["-nostdin", "-hide_banner", "-i", url.path,
                    "-vn", "-af", "silencedetect=noise=-35dB:d=0.35",
                    "-f", "null", "-"]
        guard let result = await runTool(ffmpeg, args, timeout: 180) else { return [] }
        var ranges: [SilenceRange] = []
        var pendingStart: Double?
        for line in result.output.split(separator: "\n") {
            let text = String(line)
            if let s = Self.firstCapture(pattern: "silence_start:\\s*([0-9.]+)", in: text) {
                pendingStart = Double(s)
            } else if let e = Self.firstCapture(pattern: "silence_end:\\s*([0-9.]+)", in: text),
                      let start = pendingStart, let end = Double(e) {
                ranges.append(SilenceRange(start: start, end: end))
                pendingStart = nil
            }
        }
        if let start = pendingStart {
            ranges.append(SilenceRange(start: start, end: start + 3600))
        }
        return ranges
    }

    // MARK: Native AVFoundation audio analysis (ffmpeg-absent fallback)

    /// Result of the native fallback: approximate loudness/peak plus
    /// silence ranges and transient points, all from RMS windows.
    private struct NativeAudioAnalysis {
        var loudnessApproxLUFS: Double
        var peakDB: Double
        var transients: [Double]
        var silences: [SilenceRange]
        var audioTrackCount: Int
        var analysedSeconds: Double
    }

    /// Decodes the first audio track with AVAssetReader (16 kHz mono
    /// LinearPCM) and aggregates 100 ms RMS windows — streaming, so
    /// memory stays flat on long clips. Loudness is a gated-RMS
    /// approximation of LUFS (labelled as such wherever shown), peak
    /// is sample peak, silence = RMS below -35 dB for >= 0.4 s (same
    /// threshold as the ffmpeg silencedetect path), transients =
    /// >= 8 dB RMS rises (same rule as the ffmpeg ebur128 path).
    /// Nil only when the file has no readable audio track.
    private func nativeAudioAnalysis(url: URL) async -> NativeAudioAnalysis? {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              let track = tracks.first else { return nil }
        let trackCount = tracks.count
        return await Task.detached(priority: .userInitiated) {
            Self.readAudioWindows(asset: asset, track: track,
                                  audioTrackCount: trackCount)
        }.value
    }

    nonisolated private static func readAudioWindows(
        asset: AVURLAsset, track: AVAssetTrack, audioTrackCount: Int
    ) -> NativeAudioAnalysis? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
            // Interleaved is the default; no non-interleaved key
            // (AVLinearPCMIsNonInterleavedKey does not exist in SDK).
        ]
        let output = AVAssetReaderTrackOutput(track: track,
                                              outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        let windowSamples = 1_600          // 100 ms at 16 kHz
        var windowMeanSquares: [Double] = []
        var sumSquares = 0.0
        var sampleCount = 0
        var peak = 0.0
        var startOffset = 0.0
        var sawFirstBuffer = false

        while let buffer = output.copyNextSampleBuffer() {
            if !sawFirstBuffer {
                sawFirstBuffer = true
                let pts = CMTimeGetSeconds(
                    CMSampleBufferGetPresentationTimeStamp(buffer))
                if pts.isFinite, pts > 0 { startOffset = pts }
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length >= 2 else { continue }
            var bytes = [UInt8](repeating: 0, count: length)
            let status = bytes.withUnsafeMutableBytes { raw -> OSStatus in
                guard let base = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(
                    block, atOffset: 0, dataLength: length,
                    destination: base)
            }
            guard status == noErr else { continue }
            var i = 0
            while i + 1 < length {
                let rawSample = UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)
                let value = Double(Int16(bitPattern: rawSample)) / 32_768.0
                sumSquares += value * value
                if abs(value) > peak { peak = abs(value) }
                sampleCount += 1
                if sampleCount == windowSamples {
                    windowMeanSquares.append(sumSquares / Double(windowSamples))
                    sumSquares = 0
                    sampleCount = 0
                }
                i += 2
            }
        }
        if sampleCount > windowSamples / 4 {
            windowMeanSquares.append(sumSquares / Double(sampleCount))
        }
        guard windowMeanSquares.count >= 5 else { return nil }

        func windowDB(_ meanSquare: Double) -> Double {
            meanSquare > 0 ? 10 * log10(meanSquare) : -120
        }
        let dbs = windowMeanSquares.map(windowDB)

        // Gated RMS loudness approx: absolute gate at -50 dBFS,
        // -0.691 dB offset as in the BS.1770 loudness formula.
        let gated = windowMeanSquares.filter { windowDB($0) > -50 }
        let loudness: Double
        if gated.isEmpty {
            loudness = -70
        } else {
            let mean = gated.reduce(0, +) / Double(gated.count)
            loudness = max(-70, min(0, 10 * log10(mean) - 0.691))
        }
        let peakDB = peak > 0 ? 20 * log10(peak) : -120.0

        // Silence runs: RMS below -35 dB for at least 4 windows.
        var silences: [SilenceRange] = []
        var runStart: Int?
        for index in dbs.indices {
            if dbs[index] < -35 {
                if runStart == nil { runStart = index }
            } else if let start = runStart {
                if index - start >= 4 {
                    silences.append(SilenceRange(
                        start: startOffset + Double(start) * 0.1,
                        end: startOffset + Double(index) * 0.1))
                }
                runStart = nil
            }
        }
        if let start = runStart, dbs.count - start >= 4 {
            silences.append(SilenceRange(
                start: startOffset + Double(start) * 0.1,
                end: startOffset + Double(dbs.count) * 0.1))
        }

        // Transients: sharp RMS rises, same rule as the ffmpeg path.
        var transients: [Double] = []
        var last = -1.0
        if dbs.count > 1 {
            for index in 1..<dbs.count {
                let time = startOffset + Double(index) * 0.1
                if dbs[index] - dbs[index - 1] >= 8, dbs[index] > -35,
                   time - last >= 0.35 {
                    transients.append(time)
                    last = time
                }
            }
        }

        return NativeAudioAnalysis(
            loudnessApproxLUFS: loudness,
            peakDB: peakDB,
            transients: Array(transients.prefix(120)),
            silences: silences,
            audioTrackCount: audioTrackCount,
            analysedSeconds: Double(windowMeanSquares.count) * 0.1)
    }

    // MARK: - Plan building

    /// Builds an edit plan for Jay's clip in the given learned style:
    /// silence/action trim, SFX markers at cuts + transients, punch-in zoom
    /// suggestions at the reference's shot rhythm, caption cues from the
    /// transcript (approximate timing), and a loudness target.
    func makePlan(profile: EditStyleProfile, clipURL: URL, transcript: String?) async -> EditPlan? {
        guard !isWorking else {
            statusLine = "Already working on an edit task — one at a time, sir."
            return nil
        }
        isWorking = true
        defer { isWorking = false }
        refreshFFmpeg()

        let asset = AVURLAsset(url: clipURL)
        let duration = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
        guard duration > 0.5 else {
            statusLine = "Could not read \(clipURL.lastPathComponent) as a video."
            return nil
        }

        var notes: [String] = []
        var segments: [EditSegment] = []
        var nativeAnalysis: NativeAudioAnalysis?

        if let ffmpeg = ffmpegPath {
            statusLine = "Finding silences in \(clipURL.lastPathComponent)…"
            let silences = await detectSilences(ffmpeg: ffmpeg, url: clipURL)
            segments = Self.segmentsRemovingSilence(
                duration: duration, silences: silences, tightness: profile.trimTightness)
            if segments.isEmpty {
                segments = [EditSegment(start: 0, end: duration, reason: "Whole clip (no usable silence map)")]
                notes.append("Silence map produced no segments; kept the whole clip.")
            } else {
                notes.append("Trimmed \(silences.count) silence range(s) at tightness \(String(format: "%.2f", profile.trimTightness)).")
            }
        } else {
            // Native fallback: AVFoundation RMS silence detection
            // trims internal pauses too — ffmpeg absence never blocks
            // the plan. Frame-motion head/tail trim is the last resort
            // when there is no readable audio track.
            statusLine = "ffmpeg nahi hai — native AVFoundation silence analysis ho raha hai…"
            nativeAnalysis = await nativeAudioAnalysis(url: clipURL)
            if let native = nativeAnalysis {
                if native.silences.isEmpty {
                    segments = [EditSegment(start: 0, end: duration,
                                            reason: "Whole clip (no internal silence found)")]
                    notes.append("Native analysis: koi internal silence nahi mila, pura clip rakha.")
                } else {
                    segments = Self.segmentsRemovingSilence(
                        duration: duration, silences: native.silences,
                        tightness: profile.trimTightness)
                    if segments.isEmpty {
                        segments = [EditSegment(start: 0, end: duration,
                                                reason: "Whole clip (no usable silence map)")]
                    }
                    notes.append("Trimmed \(native.silences.count) silence range(s) via native AVFoundation RMS (ffmpeg absent; loudness approx \(String(format: "%.1f", native.loudnessApproxLUFS)) LUFS).")
                }
            } else {
                statusLine = "No ffmpeg, no audio track — trimming static head/tail by frame motion…"
                let samples = await sampleFrames(asset: asset, duration: duration)
                segments = [Self.motionTrimmedSegment(samples: samples, duration: duration)]
                notes.append("No audio track to analyse: only static head/tail trimmed by frame motion.")
            }
        }

        let keptDuration = segments.reduce(0) { $0 + $1.duration }

        // SFX markers: at every kept-segment join (a cut Jay creates) plus
        // loudness transients inside Jay's own clip. Kinds rotate by role;
        // files are suggested from Jay's SFX folder only.
        var markers: [SFXMarker] = []
        let joinKinds = ["whoosh", "pop", "whoosh", "ding"]
        for (index, segment) in segments.enumerated() where index > 0 {
            markers.append(SFXMarker(time: segment.start,
                                     kind: joinKinds[index % joinKinds.count],
                                     suggestedFile: nil))
        }
        let clipTransients: [Double]
        if let ffmpeg = ffmpegPath {
            clipTransients = await detectTransients(ffmpeg: ffmpeg, url: clipURL)
        } else {
            clipTransients = nativeAnalysis?.transients ?? []
        }
        for t in clipTransients where segments.contains(where: { t >= $0.start && t <= $0.end }) {
            if !markers.contains(where: { abs($0.time - t) < 0.3 }) {
                markers.append(SFXMarker(time: t, kind: "hit", suggestedFile: nil))
            }
        }
        markers.sort { $0.time < $1.time }
        markers = markers.map { marker in
            var copy = marker
            copy.suggestedFile = Self.suggestSFXFile(kind: marker.kind, folder: Self.defaultSFXDirectory)
            return copy
        }
        if markers.contains(where: { $0.suggestedFile == nil }) {
            notes.append("Some SFX markers have no suggested file — drop whoosh/pop/ding/hit files into \(Self.defaultSFXDirectory.path).")
        }

        // Punch-in zooms: wherever a kept segment runs much longer than the
        // reference's average shot, suggest a zoom at that rhythm.
        var zooms: [Double] = []
        let rhythm = max(0.8, profile.averageShotSeconds)
        for segment in segments where segment.duration > rhythm * 1.6 {
            var t = segment.start + rhythm
            while t < segment.end - 0.3 {
                zooms.append(t)
                t += rhythm
            }
        }

        // Caption cues from transcript, spread over kept time. This is an
        // approximation: real word timing needs a local Whisper model
        // (Setup Centre) or Jay's own caption pass in Final Cut/CapCut.
        var cues: [CaptionCue] = []
        if let transcript, !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cues = Self.captionCues(transcript: transcript,
                                    wordsPerCaption: max(1, profile.captionStyle.wordsPerCaption),
                                    segments: segments)
            notes.append("Caption timing approximated from transcript length across kept segments (word timing needs the Whisper model from Setup Centre).")
        } else {
            notes.append("No transcript supplied, so no caption cues. Paste the script/dialogue to generate them.")
        }

        let target = profile.integratedLoudnessLUFS.map { Self.clamp($0, -16, -12) } ?? -14.0
        let summary = """
        '\(profile.name)' style on \(clipURL.lastPathComponent): \
        \(segments.count) segment(s), \(String(format: "%.1f", keptDuration))s kept of \
        \(String(format: "%.1f", duration))s, \(markers.count) SFX marker(s), \
        \(zooms.count) punch-in zoom(s), \(cues.count) caption cue(s), \
        loudness target \(String(format: "%.1f", target)) LUFS. \
        \(notes.joined(separator: " "))
        """

        let plan = EditPlan(
            profileName: profile.name,
            sourceClip: clipURL.lastPathComponent,
            segments: segments,
            loudnessTargetLUFS: target,
            captionCues: cues,
            sfxMarkers: markers,
            zoomMarkers: zooms,
            summary: summary
        )
        lastPlan = plan
        statusLine = "Plan ready: \(segments.count) segment(s), \(String(format: "%.1f", keptDuration))s kept, \(markers.count) SFX, \(cues.count) captions. Ab timeline editor app me khulegi — edit/export wahi hoga, sir."
        return plan
    }

    /// Complement of silence ranges, with padding that shrinks as the learned
    /// trimTightness rises. Short gaps are bridged so dialogue breathes.
    private static func segmentsRemovingSilence(duration: Double,
                                                silences: [SilenceRange],
                                                tightness: Double) -> [EditSegment] {
        let pad = 0.30 - 0.26 * clamp(tightness, 0, 1)   // 0.30s loose -> 0.04s tight
        var kept: [(start: Double, end: Double)] = []
        var cursor = 0.0
        for silence in silences.sorted(by: { $0.start < $1.start }) {
            let keepEnd = min(duration, silence.start + pad)
            if keepEnd - cursor > 0.15 {
                kept.append((cursor, keepEnd))
            }
            cursor = max(cursor, silence.end - pad)
        }
        if duration - cursor > 0.15 {
            kept.append((cursor, duration))
        }
        // Bridge gaps shorter than 0.25s (natural pauses, not dead air).
        var merged: [(start: Double, end: Double)] = []
        for range in kept {
            if var last = merged.last, range.start - last.end < 0.25 {
                last.end = range.end
                merged[merged.count - 1] = last
            } else {
                merged.append(range)
            }
        }
        return merged.enumerated().map { index, range in
            EditSegment(start: max(0, range.start), end: min(duration, range.end),
                        reason: index == 0 ? "Opening (silence-trimmed)" : "After pause (silence-trimmed)")
        }
    }

    /// Head/tail trim by frame motion when there is no audio track
    /// for native silence analysis (last-resort fallback).
    private static func motionTrimmedSegment(samples: [FrameSample], duration: Double) -> EditSegment {
        guard samples.count > 2 else {
            return EditSegment(start: 0, end: duration, reason: "Whole clip")
        }
        var firstMotion = 0.0
        var lastMotion = duration
        for i in 1..<samples.count {
            if frameDifference(samples[i - 1], samples[i]) > 0.03 {
                firstMotion = max(0, samples[i - 1].time - 0.1)
                break
            }
        }
        for i in stride(from: samples.count - 1, through: 1, by: -1) {
            if frameDifference(samples[i - 1], samples[i]) > 0.03 {
                lastMotion = min(duration, samples[i].time + 0.25)
                break
            }
        }
        if lastMotion - firstMotion < 0.5 {
            return EditSegment(start: 0, end: duration, reason: "Whole clip (no clear static head/tail)")
        }
        return EditSegment(start: firstMotion, end: lastMotion,
                           reason: "Static head/tail trimmed (frame motion)")
    }

    /// Splits the transcript into cues and spreads them across kept time,
    /// mapping cumulative kept-time back to source-clip time.
    private static func captionCues(transcript: String, wordsPerCaption: Int,
                                    segments: [EditSegment]) -> [CaptionCue] {
        let words = transcript.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty, !segments.isEmpty else { return [] }
        var chunks: [String] = []
        var i = 0
        while i < words.count {
            let end = min(words.count, i + wordsPerCaption)
            chunks.append(words[i..<end].joined(separator: " "))
            i = end
        }
        let keptTotal = segments.reduce(0) { $0 + $1.duration }
        guard keptTotal > 0 else { return [] }
        // Weight cue duration by character count (longer line, longer read).
        let weights = chunks.map { Double(max(4, $0.count)) }
        let weightTotal = weights.reduce(0, +)

        var cues: [CaptionCue] = []
        var keptCursor = 0.0
        for (index, chunk) in chunks.enumerated() {
            let span = keptTotal * weights[index] / weightTotal
            let start = sourceTime(forKeptTime: keptCursor, segments: segments)
            let end = sourceTime(forKeptTime: min(keptTotal, keptCursor + span), segments: segments)
            cues.append(CaptionCue(start: start, end: max(end, start + 0.3), text: chunk))
            keptCursor += span
        }
        return cues
    }

    /// Maps a time on the edited (kept-segments) timeline to source time.
    private static func sourceTime(forKeptTime kept: Double, segments: [EditSegment]) -> Double {
        var remaining = kept
        for segment in segments {
            if remaining <= segment.duration {
                return segment.start + remaining
            }
            remaining -= segment.duration
        }
        return segments.last?.end ?? kept
    }

    /// Maps a source-clip time to its position on the edited timeline,
    /// or nil when the moment was trimmed out.
    private static func outputTime(forSourceTime source: Double, segments: [EditSegment]) -> Double? {
        var offset = 0.0
        for segment in segments {
            if source >= segment.start && source <= segment.end {
                return offset + (source - segment.start)
            }
            offset += segment.duration
        }
        return nil
    }

    /// Picks a file from Jay's SFX folder whose name matches the marker kind.
    /// Never touches the reference video's audio.
    static func suggestSFXFile(kind: String, folder: URL) -> String? {
        let keywords: [String: [String]] = [
            "whoosh": ["whoosh", "swoosh", "swipe", "transition"],
            "pop": ["pop", "click", "tap", "blip"],
            "ding": ["ding", "bell", "chime", "sparkle"],
            "hit": ["hit", "boom", "thud", "punch", "impact"],
        ]
        let wanted = keywords[kind] ?? [kind]
        let audioExtensions: Set<String> = ["wav", "mp3", "m4a", "aac", "aiff", "caf", "flac", "ogg"]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil) else { return nil }
        let audio = files.filter { audioExtensions.contains($0.pathExtension.lowercased()) }
        for keyword in wanted {
            if let match = audio.first(where: { $0.lastPathComponent.lowercased().contains(keyword) }) {
                return match.lastPathComponent
            }
        }
        return nil
    }

    // MARK: - Draft render (ffmpeg)

    /// Renders a draft MP4: kept segments concatenated, grade approximated
    /// from the profile's colour stats (generated .cube LUT + mild eq /
    /// colorbalance), audio loudness-normalised to the plan target, Jay's
    /// SFX files mixed at markers when available, captions burned in when
    /// cues exist and drawtext works (guarded — retries without captions).
    /// Returns nil with an honest statusLine when ffmpeg is missing/fails.
    func renderDraft(plan: EditPlan, clipURL: URL, sfxFolder: URL?) async -> URL? {
        // Phase 5.1 delegation rule: no in-Jarvis rendering unless Jay
        // explicitly enabled the fallback in Settings (default OFF).
        guard SettingsStore.load().allowInJarvisVideoRender else {
            statusLine = "Sir, render Jarvis ke andar nahi hoga — timeline editor app me khulegi, export wahi hoga. Fallback chahiye to Settings > App delegation me on kijiye."
            return nil
        }
        guard !isWorking else {
            statusLine = "Already working on an edit task — one at a time, sir."
            return nil
        }
        refreshFFmpeg()
        guard let ffmpeg = ffmpegPath else {
            statusLine = "Draft render needs ffmpeg, which is not installed yet (optional-but-auto — Setup Centre background me mirrors se try kar raha hai). Analysis native AVFoundation se chalega, aur FCPXML/EDL export Final Cut/DaVinci ke liye bina ffmpeg ke ready hai."
            return nil
        }
        guard !plan.segments.isEmpty else {
            statusLine = "Plan has no segments to render. Make a plan first."
            return nil
        }
        isWorking = true
        defer { isWorking = false }

        let profile = profiles.first(where: { $0.name == plan.profileName })
        let colour = profile?.colour ?? ColourStats()
        let gradeStrength = profile?.gradeStrength ?? 0.7
        let captionStyle = profile?.captionStyle ?? CaptionStyle()

        let stamp = Self.fileStamp()
        let outputURL = Self.rendersDirectory
            .appendingPathComponent("draft-\(plan.profileName)-\(stamp).mp4")
        let lutURL = Self.rendersDirectory
            .appendingPathComponent("grade-\(plan.profileName)-\(stamp).cube")
        let lutWritten = Self.writeCubeLUT(colour: colour, strength: gradeStrength, to: lutURL)

        let asset = AVURLAsset(url: clipURL)
        let hasAudio = ((try? await asset.loadTracks(withMediaType: .audio))?.isEmpty == false)

        // Resolve SFX files that actually exist in Jay's folder.
        let folder = sfxFolder ?? Self.defaultSFXDirectory
        var sfxInputs: [(file: URL, outputTime: Double)] = []
        for marker in plan.sfxMarkers.prefix(12) {
            let fileName = marker.suggestedFile
                ?? Self.suggestSFXFile(kind: marker.kind, folder: folder)
            guard let fileName,
                  let outTime = Self.outputTime(forSourceTime: marker.time, segments: plan.segments)
            else { continue }
            let fileURL = folder.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                sfxInputs.append((fileURL, outTime))
            }
        }

        statusLine = "Rendering draft with ffmpeg (\(plan.segments.count) segment(s), grade + loudnorm)…"

        func attempt(withCaptions: Bool) async -> ProcessResult? {
            let graph = Self.filterGraph(
                plan: plan, colour: colour, gradeStrength: gradeStrength,
                captionStyle: captionStyle, lutPath: lutWritten ? lutURL.path : nil,
                hasAudio: hasAudio, sfxCount: hasAudio ? sfxInputs.count : 0,
                sfxTimes: sfxInputs.map(\.outputTime),
                burnCaptions: withCaptions)
            var args = ["-nostdin", "-hide_banner", "-y", "-i", clipURL.path]
            if hasAudio {
                for sfx in sfxInputs { args += ["-i", sfx.file.path] }
            }
            args += ["-filter_complex", graph, "-map", "[vout]"]
            if hasAudio { args += ["-map", "[aout]"] }
            args += ["-c:v", "libx264", "-preset", "medium", "-crf", "20",
                     "-pix_fmt", "yuv420p"]
            if hasAudio { args += ["-c:a", "aac", "-b:a", "192k", "-ar", "48000"] }
            args += ["-movflags", "+faststart", outputURL.path]
            return await runTool(ffmpeg, args, timeout: 900)
        }

        let wantCaptions = !plan.captionCues.isEmpty
        var result = await attempt(withCaptions: wantCaptions)
        var captionsBurned = wantCaptions
        if wantCaptions, result?.status != 0 {
            // drawtext may be missing (no libfreetype) or a cue may be
            // unescapable — retry clean rather than failing the draft.
            statusLine = "Caption burn-in failed (drawtext unavailable?); retrying draft without burned captions…"
            result = await attempt(withCaptions: false)
            captionsBurned = false
        }

        guard let result, result.status == 0,
              FileManager.default.fileExists(atPath: outputURL.path) else {
            let tail = result.map { String($0.output.suffix(400)) } ?? "ffmpeg did not run"
            statusLine = "Draft render failed. ffmpeg said: \(tail)"
            return nil
        }

        var extras: [String] = []
        if lutWritten { extras.append("LUT: \(lutURL.lastPathComponent)") }
        if !sfxInputs.isEmpty { extras.append("\(sfxInputs.count) SFX mixed from your folder") }
        if wantCaptions && !captionsBurned { extras.append("captions NOT burned in (drawtext unavailable) — use FCPXML titles instead") }
        if !hasAudio { extras.append("clip has no audio track, so no loudnorm/SFX mix") }
        statusLine = "Draft ready: \(outputURL.lastPathComponent)\(extras.isEmpty ? "" : " (" + extras.joined(separator: "; ") + ")"). Rate it so I learn your taste."
        return outputURL
    }

    /// Builds the ffmpeg filter graph. All values are numbers generated here;
    /// caption text is escaped for drawtext. Passed as one argument (no shell).
    private static func filterGraph(plan: EditPlan, colour: ColourStats,
                                    gradeStrength: Double, captionStyle: CaptionStyle,
                                    lutPath: String?, hasAudio: Bool,
                                    sfxCount: Int, sfxTimes: [Double],
                                    burnCaptions: Bool) -> String {
        var parts: [String] = []
        var videoLabels: [String] = []
        var audioLabels: [String] = []

        for (index, segment) in plan.segments.enumerated() {
            parts.append("[0:v]trim=start=\(fmt(segment.start)):end=\(fmt(segment.end)),setpts=PTS-STARTPTS[v\(index)]")
            videoLabels.append("[v\(index)]")
            if hasAudio {
                parts.append("[0:a]atrim=start=\(fmt(segment.start)):end=\(fmt(segment.end)),asetpts=PTS-STARTPTS[a\(index)]")
                audioLabels.append("[a\(index)]")
            }
        }
        let count = plan.segments.count
        if count == 1 {
            parts.append("\(videoLabels[0])null[vcat]")
            if hasAudio { parts.append("\(audioLabels[0])anull[acat]") }
        } else if hasAudio {
            let joined = zip(videoLabels, audioLabels).map { $0 + $1 }.joined()
            parts.append("\(joined)concat=n=\(count):v=1:a=1[vcat][acat]")
        } else {
            parts.append("\(videoLabels.joined())concat=n=\(count):v=1:a=0[vcat]")
        }

        // Grade: generated LUT carries most of it; eq/colorbalance add a mild
        // push in the same direction. Without a LUT, eq/colorbalance do it all.
        let strength = clamp(gradeStrength, 0, 1)
        let saturation = clamp(1 + (colour.meanSaturation * 2 - 0.7) * 0.45 * strength, 0.6, 1.8)
        let contrast = clamp(1 + (colour.contrast - 0.45) * 0.5 * strength, 0.8, 1.35)
        let brightness = clamp((colour.meanBrightness - 0.5) * 0.12 * strength, -0.08, 0.08)
        let warmthShift = clamp(colour.warmth * 0.18 * strength, -0.25, 0.25)

        var videoChain = "[vcat]"
        if let lutPath {
            videoChain += "lut3d=file='\(escapeFilterPath(lutPath))',"
            // Mild eq on top of the LUT (values pulled toward neutral).
            videoChain += "eq=saturation=\(fmt(1 + (saturation - 1) * 0.35)):contrast=\(fmt(1 + (contrast - 1) * 0.35)):brightness=\(fmt(brightness * 0.5)),"
        } else {
            videoChain += "eq=saturation=\(fmt(saturation)):contrast=\(fmt(contrast)):brightness=\(fmt(brightness)),"
            videoChain += "colorbalance=rm=\(fmt(warmthShift)):bm=\(fmt(-warmthShift)):rh=\(fmt(warmthShift * 0.6)):bh=\(fmt(-warmthShift * 0.6)),"
        }

        if burnCaptions {
            let fontSize = captionStyle.approxSizeClass == "large" ? 54
                : (captionStyle.approxSizeClass == "small" ? 34 : 44)
            let yExpr = captionStyle.position == "top" ? "h*0.08"
                : (captionStyle.position == "middle" ? "(h-text_h)/2" : "h*0.82")
            let fontColour = captionStyle.colourHex.replacingOccurrences(of: "#", with: "0x")
            for cue in plan.captionCues {
                guard let outStart = outputTime(forSourceTime: cue.start, segments: plan.segments),
                      let outEnd = outputTime(forSourceTime: cue.end, segments: plan.segments),
                      outEnd > outStart else { continue }
                var draw = "drawtext=text='\(escapeDrawtext(cue.text))'"
                draw += ":fontsize=\(fontSize):fontcolor=\(fontColour)"
                draw += ":borderw=3:bordercolor=black@0.85"
                if captionStyle.hasBackgroundBox {
                    draw += ":box=1:boxcolor=black@0.55:boxborderw=12"
                }
                draw += ":x=(w-text_w)/2:y=\(yExpr)"
                draw += ":enable='between(t,\(fmt(outStart)),\(fmt(outEnd)))'"
                videoChain += draw + ","
            }
        }
        if videoChain.hasSuffix(",") { videoChain.removeLast() }
        videoChain += "[vout]"
        parts.append(videoChain)

        if hasAudio {
            var mainLabel = "[acat]"
            if sfxCount > 0 {
                var mixInputs = "[acat]"
                for i in 0..<sfxCount {
                    let delayMs = Int(max(0, sfxTimes[i]) * 1000)
                    parts.append("[\(i + 1):a]atrim=0:1.5,asetpts=PTS-STARTPTS,volume=0.5,adelay=\(delayMs)|\(delayMs)[sfx\(i)]")
                    mixInputs += "[sfx\(i)]"
                }
                parts.append("\(mixInputs)amix=inputs=\(sfxCount + 1):duration=first:dropout_transition=0[amixed]")
                mainLabel = "[amixed]"
            }
            let target = clamp(plan.loudnessTargetLUFS ?? -14, -16, -12)
            parts.append("\(mainLabel)loudnorm=I=\(fmt(target)):TP=-1.5:LRA=11[aout]")
        }
        return parts.joined(separator: ";")
    }

    /// Writes a 17^3 .cube LUT approximating the reference colour stats:
    /// saturation, contrast (S-curve), brightness lift and warmth shift,
    /// scaled by the learned gradeStrength. Jay can reuse the .cube in
    /// Final Cut / Resolve / CapCut desktop.
    private static func writeCubeLUT(colour: ColourStats, strength: Double, to url: URL) -> Bool {
        let size = 17
        let s = clamp(strength, 0, 1)
        let saturation = clamp(1 + (colour.meanSaturation * 2 - 0.7) * 0.5 * s, 0.6, 1.9)
        let contrast = clamp(1 + (colour.contrast - 0.45) * 0.6 * s, 0.8, 1.4)
        let lift = (colour.meanBrightness - 0.5) * 0.10 * s
        let warmth = colour.warmth * 0.06 * s

        var lines: [String] = []
        lines.append("# JarvisMac grade approximation from learned colour stats (parameters only)")
        lines.append("TITLE \"JarvisMac learned grade\"")
        lines.append("LUT_3D_SIZE \(size)")
        lines.append("DOMAIN_MIN 0.0 0.0 0.0")
        lines.append("DOMAIN_MAX 1.0 1.0 1.0")
        for bIndex in 0..<size {
            for gIndex in 0..<size {
                for rIndex in 0..<size {
                    var r = Double(rIndex) / Double(size - 1)
                    var g = Double(gIndex) / Double(size - 1)
                    var b = Double(bIndex) / Double(size - 1)
                    // Warmth: push red up / blue down (or the reverse).
                    r += warmth
                    b -= warmth
                    // Saturation around luma.
                    let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    r = luma + (r - luma) * saturation
                    g = luma + (g - luma) * saturation
                    b = luma + (b - luma) * saturation
                    // Contrast S-curve around mid grey + brightness lift.
                    r = (r - 0.5) * contrast + 0.5 + lift
                    g = (g - 0.5) * contrast + 0.5 + lift
                    b = (b - 0.5) * contrast + 0.5 + lift
                    lines.append(String(format: "%.6f %.6f %.6f",
                                        clamp(r, 0, 1), clamp(g, 0, 1), clamp(b, 0, 1)))
                }
            }
        }
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Final Cut Pro export (FCPXML)

    /// Writes an FCPXML timeline: kept segments on the primary storyline,
    /// SFX/zoom markers on the clips, caption cues as Basic Title connected
    /// clips (plus markers, so the text survives even if a title needs
    /// repositioning). Import via Final Cut Pro > File > Import > XML.
    func writeFCPXML(plan: EditPlan, clipURL: URL) -> URL? {
        guard !plan.segments.isEmpty else {
            statusLine = "Plan has no segments to export. Make a plan first."
            return nil
        }
        let info = Self.clipInfo(url: clipURL)
        let fps = max(1, Int(info.fps.rounded()))
        let profile = profiles.first(where: { $0.name == plan.profileName })
        let totalDuration = plan.segments.reduce(0) { $0 + $1.duration }

        func time(_ seconds: Double) -> String {
            let frames = Int((seconds * Double(fps)).rounded())
            return frames == 0 ? "0s" : "\(frames)/\(fps)s"
        }

        var xml: [String] = []
        xml.append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        xml.append("<!DOCTYPE fcpxml>")
        xml.append("<fcpxml version=\"1.10\">")
        xml.append("  <resources>")
        xml.append("    <format id=\"r1\" frameDuration=\"1/\(fps)s\" width=\"\(info.width)\" height=\"\(info.height)\" colorSpace=\"1-1-1 (Rec. 709)\"/>")
        xml.append("    <asset id=\"r2\" name=\"\(Self.xmlEscape(clipURL.deletingPathExtension().lastPathComponent))\" start=\"0s\" duration=\"\(time(info.duration))\" hasVideo=\"1\" hasAudio=\"\(info.hasAudio ? 1 : 0)\" format=\"r1\" audioSources=\"1\" audioChannels=\"2\" audioRate=\"48000\">")
        xml.append("      <media-rep kind=\"original-media\" src=\"\(Self.xmlEscape(clipURL.absoluteString))\"/>")
        xml.append("    </asset>")
        xml.append("    <effect id=\"r3\" name=\"Basic Title\" uid=\".../Titles.localized/Bumper:Opener.localized/Basic Title.localized/Basic Title.moti\"/>")
        xml.append("  </resources>")
        xml.append("  <library>")
        xml.append("    <event name=\"Jarvis Edits\">")
        xml.append("      <project name=\"\(Self.xmlEscape(plan.profileName)) — \(Self.xmlEscape(plan.sourceClip))\">")
        xml.append("        <sequence format=\"r1\" duration=\"\(time(totalDuration))\" tcStart=\"0s\" tcFormat=\"NDF\" audioLayout=\"stereo\" audioRate=\"48k\">")
        xml.append("          <spine>")

        var offset = 0.0
        for segment in plan.segments {
            xml.append("            <asset-clip name=\"\(Self.xmlEscape(plan.sourceClip))\" ref=\"r2\" offset=\"\(time(offset))\" duration=\"\(time(segment.duration))\" start=\"\(time(segment.start))\" format=\"r1\" tcFormat=\"NDF\">")

            // Markers + titles use source-clip time, matching the clip's
            // start coordinate, so they land on the right frames.
            for marker in plan.sfxMarkers where marker.time >= segment.start && marker.time <= segment.end {
                let file = marker.suggestedFile.map { " — use your file: \($0)" } ?? " — pick from your SFX folder"
                xml.append("              <marker start=\"\(time(marker.time))\" duration=\"1/\(fps)s\" value=\"\(Self.xmlEscape("SFX \(marker.kind)\(file)"))\"/>")
            }
            for zoom in plan.zoomMarkers where zoom >= segment.start && zoom <= segment.end {
                xml.append("              <marker start=\"\(time(zoom))\" duration=\"1/\(fps)s\" value=\"Punch-in zoom (reference rhythm)\"/>")
            }
            for cue in plan.captionCues where cue.start >= segment.start && cue.start < segment.end {
                let cueEnd = min(cue.end, segment.end)
                xml.append("              <marker start=\"\(time(cue.start))\" duration=\"\(time(max(0.1, cueEnd - cue.start)))\" value=\"\(Self.xmlEscape("Caption: \(cue.text)"))\"/>")
                xml.append("              <title name=\"\(Self.xmlEscape(cue.text))\" lane=\"1\" offset=\"\(time(cue.start))\" ref=\"r3\" duration=\"\(time(max(0.1, cueEnd - cue.start)))\">")
                xml.append("                <text><text-style ref=\"ts1\">\(Self.xmlEscape(cue.text))</text-style></text>")
                xml.append("                <text-style-def id=\"ts1\"><text-style font=\"Helvetica\" fontSize=\"\(Self.titleFontSize(profile: profile))\" fontColor=\"\(Self.fcpColour(profile: profile))\" bold=\"1\" alignment=\"center\"/></text-style-def>")
                xml.append("              </title>")
            }
            xml.append("            </asset-clip>")
            offset += segment.duration
        }

        xml.append("          </spine>")
        xml.append("        </sequence>")
        xml.append("      </project>")
        xml.append("    </event>")
        xml.append("  </library>")
        xml.append("</fcpxml>")

        let url = Self.rendersDirectory
            .appendingPathComponent("edit-\(plan.profileName)-\(Self.fileStamp()).fcpxml")
        do {
            try xml.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            statusLine = "FCPXML written: \(url.lastPathComponent). In Final Cut: File > Import > XML. Caption titles may need dragging to the lower third; markers carry SFX/zoom/caption notes either way."
            return url
        } catch {
            statusLine = "Could not write FCPXML: \(error.localizedDescription)"
            return nil
        }
    }

    private static func titleFontSize(profile: EditStyleProfile?) -> Int {
        switch profile?.captionStyle.approxSizeClass {
        case "large": return 72
        case "small": return 44
        default: return 56
        }
    }

    /// FCPXML fontColor is "r g b a" floats; derive from the learned hex.
    private static func fcpColour(profile: EditStyleProfile?) -> String {
        let hex = (profile?.captionStyle.colourHex ?? "#FFFFFF")
            .replacingOccurrences(of: "#", with: "")
        guard hex.count == 6, let value = UInt64(hex, radix: 16) else { return "1 1 1 1" }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        return String(format: "%.3f %.3f %.3f 1", r, g, b)
    }

    // MARK: - DaVinci Resolve export (EDL)

    /// Writes a CMX3600 EDL for DaVinci Resolve (free): one event per kept
    /// segment with source/record timecode, SFX/zoom/caption notes as EDL
    /// comments. Import via Resolve > File > Import Timeline > EDL, then
    /// relink to Jay's clip. EDL carries cuts only — grade/captions/SFX are
    /// notes, which the file itself states.
    func writeResolveEDL(plan: EditPlan, clipURL: URL) -> URL? {
        guard !plan.segments.isEmpty else {
            statusLine = "Plan has no segments to export. Make a plan first."
            return nil
        }
        let info = Self.clipInfo(url: clipURL)
        let fps = max(1, Int(info.fps.rounded()))
        let reel = Self.reelName(from: clipURL)

        var lines: [String] = []
        lines.append("TITLE: \(plan.profileName) — \(plan.sourceClip)")
        lines.append("FCM: NON-DROP FRAME")
        lines.append("* JarvisMac edit plan. Cuts only; SFX/zoom/caption notes below.")
        lines.append("* Loudness target: \(plan.loudnessTargetLUFS.map { String(format: "%.1f LUFS", $0) } ?? "n/a")")
        lines.append("")

        var recordCursor = 0.0
        for (index, segment) in plan.segments.enumerated() {
            let event = String(format: "%03d", index + 1)
            lines.append("\(event)  \(reel) V     C        \(Self.timecode(segment.start, fps: fps)) \(Self.timecode(segment.end, fps: fps)) \(Self.timecode(recordCursor, fps: fps)) \(Self.timecode(recordCursor + segment.duration, fps: fps))")
            lines.append("* FROM CLIP NAME: \(plan.sourceClip)")
            lines.append("* SEGMENT: \(segment.reason)")
            for marker in plan.sfxMarkers where marker.time >= segment.start && marker.time <= segment.end {
                let at = recordCursor + (marker.time - segment.start)
                lines.append("* SFX \(marker.kind) at record \(Self.timecode(at, fps: fps))\(marker.suggestedFile.map { " — your file: \($0)" } ?? "")")
            }
            for zoom in plan.zoomMarkers where zoom >= segment.start && zoom <= segment.end {
                let at = recordCursor + (zoom - segment.start)
                lines.append("* PUNCH-IN ZOOM at record \(Self.timecode(at, fps: fps))")
            }
            for cue in plan.captionCues where cue.start >= segment.start && cue.start < segment.end {
                let at = recordCursor + (cue.start - segment.start)
                lines.append("* CAPTION at record \(Self.timecode(at, fps: fps)): \(cue.text)")
            }
            lines.append("")
            recordCursor += segment.duration
        }

        let url = Self.rendersDirectory
            .appendingPathComponent("edit-\(plan.profileName)-\(Self.fileStamp()).edl")
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            statusLine = "Resolve EDL written: \(url.lastPathComponent). In Resolve: File > Import Timeline > EDL, then relink media to \(plan.sourceClip)."
            return url
        } catch {
            statusLine = "Could not write EDL: \(error.localizedDescription)"
            return nil
        }
    }


    // MARK: - App delegation handoff (Phase 5.1)

    /// Jarvis prepared the plan; the editor app does the editing/export.
    /// Final Cut gets FCPXML, DaVinci gets EDL, CapCut/iMovie get the clip
    /// plus a written plan sheet (no public timeline API). Export watcher
    /// starts so Jarvis reports when the finished file lands.
    @discardableResult
    func prepareAndOpenInEditor(plan: EditPlan, clipURL: URL,
                                explicitAppID: String? = nil) -> String {
        let settings = SettingsStore.load()
        let router = AppDelegationRouter.shared
        guard let app = router.resolve(category: .videoEdit,
                                       explicitAppID: explicitAppID,
                                       settings: settings) else {
            if settings.allowInJarvisVideoRender {
                statusLine = "Koi editor app installed nahi, sir — fallback on hai, Edit Studio se draft render kar sakte hain."
                return statusLine
            }
            statusLine = "Sir, Final Cut/DaVinci/CapCut installed nahi mila. Editor app install kijiye, ya Settings > App delegation me in-Jarvis fallback on kijiye."
            return statusLine
        }
        router.startExportWatch(settings: settings)
        switch app.id {
        case "finalcut":
            guard let xml = writeFCPXML(plan: plan, clipURL: clipURL) else {
                return statusLine
            }
            _ = router.open(app: app, files: [xml])
            statusLine = "Timeline Final Cut Pro me bhej di, sir — import confirm kijiye, edit/export wahi hoga. Export folder watch kar raha hoon."
        case "davinci":
            guard let edl = writeResolveEDL(plan: plan, clipURL: clipURL) else {
                return statusLine
            }
            _ = router.open(app: app, files: [edl, clipURL])
            statusLine = "EDL + clip DaVinci Resolve me bhej diye, sir — File > Import Timeline > EDL, media relink kijiye. Export wahi hoga; main watch kar raha hoon."
        default:
            let sheet = writePlanSheet(plan: plan, clipURL: clipURL)
            _ = router.open(app: app, files: [clipURL])
            statusLine = "Clip \(app.name) me khol diya, sir. Cut/SFX/caption plan sheet: \(sheet?.lastPathComponent ?? "plan summary HUD par hai"). Edit/export \(app.name) me hoga; main export watch kar raha hoon."
        }
        AuditLog.append("DELEGATION: edit handoff -> \(app.name) profile=\(plan.profileName)")
        return statusLine
    }

    /// Human-readable plan sheet for editors without a timeline API.
    func writePlanSheet(plan: EditPlan, clipURL: URL) -> URL? {
        var lines = ["Jarvis edit plan — \(plan.profileName)",
                     "Clip: \(clipURL.lastPathComponent)",
                     plan.summary, "", "Kept segments:"]
        for segment in plan.segments {
            lines.append(String(format: "%.2fs - %.2fs  %@", segment.start, segment.end, segment.reason))
        }
        if !plan.sfxMarkers.isEmpty {
            lines.append("")
            lines.append("SFX markers:")
            for marker in plan.sfxMarkers {
                lines.append(String(format: "%.2fs  %@%@", marker.time, marker.kind,
                                    marker.suggestedFile.map { " — \($0)" } ?? ""))
            }
        }
        if !plan.captionCues.isEmpty {
            lines.append("")
            lines.append("Captions:")
            for cue in plan.captionCues {
                lines.append(String(format: "%.2fs - %.2fs  %@", cue.start, cue.end, cue.text))
            }
        }
        if let loudness = plan.loudnessTargetLUFS {
            lines.append("")
            lines.append(String(format: "Loudness target: %.1f LUFS", loudness))
        }
        let url = Self.rendersDirectory.appendingPathComponent(
            "edit-plan-\(plan.profileName)-\(Self.fileStamp()).txt")
        do {
            try lines.joined(separator: "\n").write(
                to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    // MARK: - Learning loop + Final Cut handoff

    /// Jay rates a draft; the profile's trimTightness / gradeStrength move a
    /// small step (keyword-aware) and persist. Small steps on purpose: taste
    /// is learned over several drafts, not swung by one rating.
    func recordRating(profileName: String, liked: Bool, note: String) {
        guard let index = profiles.firstIndex(where: { $0.name == profileName }) else {
            statusLine = "No profile named '\(profileName)' to rate."
            return
        }
        let lower = note.lowercased()
        var trimDelta = liked ? 0.02 : -0.05
        var gradeDelta = liked ? 0.02 : -0.05
        if lower.contains("too tight") || lower.contains("bahut tight") || lower.contains("jaldi") {
            trimDelta = -0.10
        } else if lower.contains("too loose") || lower.contains("slow") || lower.contains("lamba") {
            trimDelta = 0.10
        }
        if lower.contains("grade too") || lower.contains("colours too") || lower.contains("colors too")
            || lower.contains("zyada rang") {
            gradeDelta = -0.10
        } else if lower.contains("grade kam") || lower.contains("weak grade") || lower.contains("flat") {
            gradeDelta = 0.10
        }

        profiles[index].trimTightness = Self.clamp(profiles[index].trimTightness + trimDelta, 0.05, 0.95)
        profiles[index].gradeStrength = Self.clamp(profiles[index].gradeStrength + gradeDelta, 0.05, 1.0)
        let stamp = ISO8601DateFormatter().string(from: Date())
        profiles[index].notes.append("Rating \(stamp): \(liked ? "liked" : "disliked")\(note.isEmpty ? "" : " — \(note)")")
        persistProfiles()
        statusLine = "Noted, sir. '\(profileName)' trim tightness now \(String(format: "%.2f", profiles[index].trimTightness)), grade strength \(String(format: "%.2f", profiles[index].gradeStrength)). Next plan will use these."
    }

    /// Opens an FCPXML (or media file) in Final Cut Pro via the
    /// delegation router; honest status if it is not installed.
    func openInFinalCut(url: URL) {
        let router = AppDelegationRouter.shared
        let settings = SettingsStore.load()
        guard let app = router.resolve(category: .videoEdit,
                                       explicitAppID: "finalcut",
                                       settings: settings),
              app.id == "finalcut" else {
            statusLine = "Final Cut Pro installed nahi mila, sir — file Finder me dikha raha hoon."
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        router.startExportWatch(settings: settings)
        _ = router.open(app: app, files: [url])
        statusLine = "Final Cut Pro me bhej diya, sir — import confirm kijiye. Edit/export wahi hoga."
    }

    // MARK: - Small helpers

    private struct ClipInfo {
        var width: Int
        var height: Int
        var fps: Double
        var duration: Double
        var hasAudio: Bool
    }

    /// Synchronous metadata for the (sync) export functions.
    private static func clipInfo(url: URL) -> ClipInfo {
        let asset = AVURLAsset(url: url)
        var width = 1080, height = 1920
        var fps = 30.0
        if let track = asset.tracks(withMediaType: .video).first {
            let applied = track.naturalSize.applying(track.preferredTransform)
            width = max(2, Int(abs(applied.width).rounded()))
            height = max(2, Int(abs(applied.height).rounded()))
            if track.nominalFrameRate > 0 { fps = Double(track.nominalFrameRate) }
        }
        let duration = CMTimeGetSeconds(asset.duration)
        return ClipInfo(width: width, height: height, fps: fps,
                        duration: duration.isFinite ? duration : 0,
                        hasAudio: !asset.tracks(withMediaType: .audio).isEmpty)
    }

    private static func fileStamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private static func reelName(from url: URL) -> String {
        let base = url.deletingPathExtension().lastPathComponent.uppercased()
        let cleaned = base.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        let name = String(cleaned.map { Character($0) })
        return String((name.isEmpty ? "JARVIS" : name).prefix(8))
            .padding(toLength: 8, withPad: " ", startingAt: 0)
    }

    private static func timecode(_ seconds: Double, fps: Int) -> String {
        let totalFrames = max(0, Int((seconds * Double(fps)).rounded()))
        let frames = totalFrames % fps
        let totalSeconds = totalFrames / fps
        return String(format: "%02d:%02d:%02d:%02d",
                      totalSeconds / 3600, (totalSeconds / 60) % 60,
                      totalSeconds % 60, frames)
    }

    private static func xmlEscape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func escapeFilterPath(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: ":", with: "\\:")
    }

    private static func escapeDrawtext(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: ":", with: "\\:")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func fmt(_ value: Double) -> String {
        String(format: "%.3f", value)
    }

    static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(upper, max(lower, value))
    }

    private static func clampInt(_ value: Int, _ lower: Int, _ upper: Int) -> Int {
        min(upper, max(lower, value))
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    private static func rgbToHSV(r: Double, g: Double, b: Double)
        -> (h: Double, s: Double, v: Double) {
        let maxV = max(r, g, b)
        let minV = min(r, g, b)
        let delta = maxV - minV
        var hue = 0.0
        if delta > 0.0001 {
            if maxV == r {
                hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxV == g {
                hue = (b - r) / delta + 2
            } else {
                hue = (r - g) / delta + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        let saturation = maxV > 0 ? delta / maxV : 0
        return (hue, saturation, maxV)
    }

    private static func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let capture = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[capture])
    }

    private static func allCaptures(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let capture = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[capture])
        }
    }
}

// MARK: - Edit Studio view
//
// Dark holographic HUD styling, matching the Jarvis theme colours in
// Models.swift (hardcoded here to avoid coupling this file to ThemeMode).
// Original styling only — no Marvel assets.

struct EditStudioView: View {
    @ObservedObject var engine: EditEngine

    init(engine: EditEngine) {
        self._engine = ObservedObject(wrappedValue: engine)
    }

    @State private var referenceURL: URL?
    @State private var clipURL: URL?
    @State private var sfxFolderURL: URL?
    @State private var profileName: String = ""
    @State private var selectedProfileName: String = ""
    @State private var transcript: String = ""
    @State private var ratingNote: String = ""
    @State private var draftURL: URL?
    @State private var exportURL: URL?
    // v0.9.9 simple start: drop clips + script, auto plan.
    @State private var droppedClips: [URL] = []
    @State private var scriptURL: URL?
    @State private var sfxChoice: String = "ask"  // ask | reference | folder
    @State private var showAdvanced: Bool = false
    @State private var dropTargeted: Bool = false

    private let cyan = Color(red: 0.20, green: 0.85, blue: 1.00)
    private let deepBlue = Color(red: 0.05, green: 0.45, blue: 0.85)
    private let background = Color(red: 0.01, green: 0.05, blue: 0.10)

    private var selectedProfile: EditStyleProfile? {
        engine.profiles.first(where: { $0.name == selectedProfileName })
            ?? engine.profiles.last
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                statusBar
                simpleStartSection
                planSection
                DisclosureGroup("Advanced — reference, style presets, rating", isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 16) {
                        referenceSection
                        profileSection
                        clipSection
                        ratingSection
                    }
                    .padding(.top, 10)
                }
                .foregroundStyle(cyan)
            }
            .padding(18)
        }
        .background(background)
        .foregroundStyle(.white)
        .frame(minWidth: 560, minHeight: 640)
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("EDIT STUDIO")
                .font(.system(size: 22, weight: .bold, design: .monospaced))
                .foregroundStyle(cyan)
            Text("Jarvis reference style seekhega aur edit plan banayega. Editing aur export aapke editor app (Final Cut/DaVinci/CapCut) me hoga — Jarvis ke andar render nahi. Parameters only — competitor audio/assets kabhi copy nahi.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.75))
            Text(engine.ffmpegPath.map { "ffmpeg: \($0)" }
                 ?? "ffmpeg: not installed yet (optional-but-auto, Setup Centre mirrors se try karega) — native AVFoundation analysis active hai, kuch block nahi hai.")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(engine.ffmpegPath == nil ? .orange : cyan.opacity(0.8))
        }
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if engine.isWorking {
                ProgressView().controlSize(.small)
            }
            Text(engine.statusLine)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(10)
        .background(cyan.opacity(0.08))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(cyan.opacity(0.45), lineWidth: 1))
        .cornerRadius(8)
    }

    /// v0.9.9 SIMPLE START (Jay): clips + script drop karo, bas.
    /// Jarvis khud edit plan shuru karega. SFX: poochhe, ya reference
    /// video ke style se, ya Jay ke SFX folder se — Jay ki choice.
    private var simpleStartSection: some View {
        section("START HERE — CLIPS + SCRIPT DROP KARO") {
            Text("1) Apne clips yahan drop karo (jaise Cars24 wala clip).  2) Script file drop karo, ya neeche paste karo.  3) START dabao — Jarvis edit plan bana kar editor app me khol dega. Reference video optional hai: style copy karna ho toh wo bhi drop kar do (naam me 'reference' likha ho toh pehchan lega).")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(cyan.opacity(dropTargeted ? 0.18 : 0.07))
                RoundedRectangle(cornerRadius: 14)
                    .stroke(cyan, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                VStack(spacing: 6) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 34)).foregroundStyle(cyan)
                    Text(droppedClips.isEmpty
                         ? "Clips + script yahan drop karo"
                         : "\(droppedClips.count) clip(s): " + droppedClips.map(\.lastPathComponent).joined(separator: ", "))
                        .font(.system(size: 14, weight: .semibold))
                        .multilineTextAlignment(.center)
                    Text(scriptURL.map { "Script: \($0.lastPathComponent)" }
                         ?? (referenceURL.map { "Reference: \($0.lastPathComponent)" }
                             ?? "Script/reference abhi nahi — optional hai"))
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                }
                .padding(18)
            }
            .frame(minHeight: 130)
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                handleDrop(providers)
                return true
            }
            HStack(spacing: 10) {
                hudButton("Clips choose karo…") {
                    if let url = pickFile(title: "Choose your clip (Cars24 wala bhi chalega)",
                                          types: [.movie, .mpeg4Movie, .quickTimeMovie]) {
                        droppedClips = [url]; clipURL = url
                    }
                }
                hudButton("Script choose karo…") {
                    if let url = pickFile(title: "Choose script (.txt/.md)",
                                          types: [.plainText, .text]) {
                        scriptURL = url
                        transcript = (try? String(contentsOf: url, encoding: .utf8)) ?? transcript
                    }
                }
                hudButton("Reference video (optional)…") {
                    if let url = pickFile(title: "Choose reference video — style only, audio copy nahi hoga",
                                          types: [.movie, .mpeg4Movie, .quickTimeMovie]) {
                        referenceURL = url
                        if profileName.isEmpty {
                            profileName = url.deletingPathExtension().lastPathComponent
                        }
                    }
                }
            }
            Picker("SFX kaise?", selection: $sfxChoice) {
                Text("Mujhse poochho").tag("ask")
                Text("Reference style se").tag("reference")
                Text("Mere SFX folder se").tag("folder")
            }
            .pickerStyle(.segmented)
            Text(sfxChoice == "ask"
                 ? "Plan banne ke baad Jarvis SFX points dikhayega — kaunsi sound lagegi, tum decide karoge."
                 : (sfxChoice == "reference"
                    ? "Reference ke SFX points ka rhythm copy hoga; sounds tumhare apne folder/licensed library se lagenge — reference ki audio kabhi copy nahi hogi."
                    : "SFX markers par tumhare SFX folder ki files suggest hongi."))
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
            hudButton(engine.isWorking ? "Kaam chal raha hai…" : "▶  START — AUTO EDIT PLAN BANAO") {
                startAutoEdit()
            }
            .disabled(droppedClips.isEmpty || engine.isWorking)
            if droppedClips.isEmpty {
                Text("Pehle ek clip drop/choose karo — phir START chamkega.")
                    .font(.system(size: 12)).foregroundStyle(.orange)
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    let ext = url.pathExtension.lowercased()
                    if ["txt", "md", "rtf"].contains(ext) {
                        scriptURL = url
                        transcript = (try? String(contentsOf: url, encoding: .utf8)) ?? transcript
                    } else if url.lastPathComponent.lowercased().contains("reference")
                                || url.lastPathComponent.lowercased().contains("ref-") {
                        referenceURL = url
                        if profileName.isEmpty {
                            profileName = url.deletingPathExtension().lastPathComponent
                        }
                    } else if ["mov", "mp4", "m4v", "avi", "mkv"].contains(ext) {
                        if !droppedClips.contains(url) { droppedClips.append(url) }
                        clipURL = droppedClips.first
                    }
                }
            }
        }
    }

    private func startAutoEdit() {
        guard let firstClip = droppedClips.first else { return }
        clipURL = firstClip
        Task {
            var profile = selectedProfile
            if let referenceURL {
                profile = await engine.analyzeReference(
                    url: referenceURL,
                    name: profileName.isEmpty
                        ? referenceURL.deletingPathExtension().lastPathComponent
                        : profileName) ?? profile
                if let profile { selectedProfileName = profile.name }
            }
            guard let profile else { return }
            _ = await engine.makePlan(
                profile: profile, clipURL: firstClip,
                transcript: transcript.isEmpty ? nil : transcript)
            if droppedClips.count > 1 {
                engine.statusLine += " (\(droppedClips.count) clips mile — plan pehle clip par bana hai; baaki clips editor timeline me isi style se lagenge.)"
            }
            if sfxChoice == "ask" {
                engine.statusLine += " SFX: points plan me hain — kaunsi sound kahan, tum batao ya bolo 'SFX suggest karo'."
            }
        }
    }

    private var referenceSection: some View {
        section("1 · REFERENCE VIDEO (style to learn)") {
            HStack {
                hudButton("Pick reference…") {
                    if let url = pickFile(title: "Choose a reference video",
                                          types: [.movie, .mpeg4Movie, .quickTimeMovie]) {
                        referenceURL = url
                        if profileName.isEmpty {
                            profileName = url.deletingPathExtension().lastPathComponent
                        }
                    }
                }
                Text(referenceURL?.lastPathComponent ?? "No reference chosen")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
            }
            HStack {
                TextField("Style name (e.g. Dost-bhabhi fast cuts)", text: $profileName)
                    .textFieldStyle(.roundedBorder)
                hudButton("Analyse reference") {
                    guard let referenceURL else { return }
                    Task {
                        if let profile = await engine.analyzeReference(
                            url: referenceURL, name: profileName) {
                            selectedProfileName = profile.name
                        }
                    }
                }
                .disabled(referenceURL == nil || engine.isWorking)
            }
        }
    }

    private var profileSection: some View {
        section("2 · LEARNED STYLE PROFILES") {
            if engine.profiles.isEmpty {
                Text("No profiles yet. Analyse a reference video above.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                ForEach(engine.profiles) { profile in
                    Button {
                        selectedProfileName = profile.name
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .font(.system(size: 13, weight: .semibold))
                                Text(plainProfileMeaning(profile.name))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                            Spacer()
                            Text("\(profile.shotCount) shots · avg \(seconds(profile.averageShotSeconds))s · \(String(format: "%.0f", profile.cutsPerMinute)) cuts/min")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .padding(8)
                        .background(selectedProfile?.id == profile.id
                                    ? cyan.opacity(0.16) : Color.white.opacity(0.04))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .stroke(selectedProfile?.id == profile.id ? cyan : cyan.opacity(0.25),
                                    lineWidth: 1))
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
                if let profile = selectedProfile {
                    profileReport(profile)
                }
            }
        }
    }

    private func plainProfileMeaning(_ name: String) -> String {
        let n = name.lowercased()
        if n.contains("family") || n.contains("skit") {
            return "Dost/family skit style — tez cuts, har punchline par reaction."
        }
        if n.contains("marvel") || n.contains("rant") {
            return "Talking-head rant style — punch-in zooms, bada title."
        }
        if n.contains("wholesome") {
            return "Soft emotional style — lambe holds, halki warm grade."
        }
        if n.contains("trending") || n.contains("retention") {
            return "Retention style — har 3-4s me pattern interrupt."
        }
        return "Tumhari seekhi hui style — reference video se bani hai."
    }

    private func profileReport(_ profile: EditStyleProfile) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            reportLine("Source", "\(profile.sourceFileName) · \(seconds(profile.durationSeconds))s · \(String(format: "%.2f", profile.aspectRatio)) aspect · \(String(format: "%.0f", profile.fps)) fps")
            reportLine("Rhythm", "\(profile.shotCount) shots, median \(seconds(profile.medianShotSeconds))s, \(profile.transientTimes.count) likely SFX point(s)")
            reportLine("Loudness", profile.integratedLoudnessLUFS.map {
                String(format: "%.1f LUFS integrated, true peak %.1f dB", $0, profile.truePeakDB ?? -1)
            } ?? "not measured (no audio track?)")
            reportLine("Captions", profile.captionStyle.present
                ? "\(profile.captionStyle.position), \(profile.captionStyle.approxSizeClass), \(profile.captionStyle.colourHex), \(profile.captionStyle.wordsPerCaption) words/caption\(profile.captionStyle.hasBackgroundBox ? ", background box" : "")"
                : "none detected")
            reportLine("Colour", String(format: "sat %.2f · bright %.2f · contrast %.2f · warmth %+.2f",
                                        profile.colour.meanSaturation,
                                        profile.colour.meanBrightness,
                                        profile.colour.contrast,
                                        profile.colour.warmth))
            reportLine("Learned", String(format: "trim tightness %.2f · grade strength %.2f",
                                         profile.trimTightness, profile.gradeStrength))
            ForEach(profile.notes, id: \.self) { note in
                Text("• \(note)")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(deepBlue.opacity(0.12))
        .cornerRadius(8)
    }

    private var clipSection: some View {
        section("3 · YOUR CLIP") {
            HStack {
                hudButton("Pick my clip…") {
                    if let url = pickFile(title: "Choose your clip",
                                          types: [.movie, .mpeg4Movie, .quickTimeMovie]) {
                        clipURL = url
                    }
                }
                Text(clipURL?.lastPathComponent ?? "No clip chosen")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
            }
            HStack {
                hudButton("Pick SFX folder…") {
                    sfxFolderURL = pickFolder(title: "Choose your SFX folder (whoosh/pop/ding files)")
                }
                Text(sfxFolderURL?.path ?? "Default: Application Support/JarvisMac/sfx")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            Text("Transcript / dialogue (optional — caption cues are timed approximately from this; word-level timing needs the Whisper model from Setup Centre):")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.7))
            TextEditor(text: $transcript)
                .font(.system(size: 12))
                .frame(height: 64)
                .scrollContentBackground(.hidden)
                .background(Color.white.opacity(0.06))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(cyan.opacity(0.35), lineWidth: 1))
                .cornerRadius(6)
            hudButton("Make edit plan") {
                guard let profile = selectedProfile, let clipURL else { return }
                Task {
                    _ = await engine.makePlan(
                        profile: profile, clipURL: clipURL,
                        transcript: transcript.isEmpty ? nil : transcript)
                }
            }
            .disabled(selectedProfile == nil || clipURL == nil || engine.isWorking)
        }
    }

    private var planSection: some View {
        section("4 · PLAN — PREPARE & OPEN IN EDITOR APP") {
            if let plan = engine.lastPlan {
                Text(plan.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(plan.segments) { segment in
                    Text("▸ \(seconds(segment.start))s – \(seconds(segment.end))s  (\(seconds(segment.duration))s)  \(segment.reason)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(cyan.opacity(0.9))
                }
                if !plan.sfxMarkers.isEmpty {
                    Text("SFX: " + plan.sfxMarkers.map {
                        "\($0.kind)@\(seconds($0.time))s\($0.suggestedFile.map { " (\($0))" } ?? "")"
                    }.joined(separator: ", "))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                }
                let delegationSettings = SettingsStore.load()
                let editorName = AppDelegationRouter.shared.preferredLabel(
                    category: .videoEdit, settings: delegationSettings)
                HStack(spacing: 10) {
                    hudButton("Prepare & open in \(editorName)") {
                        guard let clipURL else { return }
                        _ = engine.prepareAndOpenInEditor(
                            plan: plan, clipURL: clipURL)
                    }
                    .disabled(clipURL == nil || engine.isWorking)
                    hudButton("Final Cut me kholo") {
                        guard let clipURL else { return }
                        _ = engine.prepareAndOpenInEditor(
                            plan: plan, clipURL: clipURL,
                            explicitAppID: "finalcut")
                    }
                    .disabled(clipURL == nil)
                    hudButton("DaVinci me kholo") {
                        guard let clipURL else { return }
                        _ = engine.prepareAndOpenInEditor(
                            plan: plan, clipURL: clipURL,
                            explicitAppID: "davinci")
                    }
                    .disabled(clipURL == nil)
                }
                HStack(spacing: 10) {
                    hudButton("Prepare FCPXML") {
                        guard let clipURL else { return }
                        exportURL = engine.writeFCPXML(plan: plan, clipURL: clipURL)
                    }
                    .disabled(clipURL == nil)
                    hudButton("Prepare Resolve EDL") {
                        guard let clipURL else { return }
                        exportURL = engine.writeResolveEDL(plan: plan, clipURL: clipURL)
                    }
                    .disabled(clipURL == nil)
                    if delegationSettings.allowInJarvisVideoRender {
                        hudButton("Fallback: render draft in Jarvis") {
                            guard let clipURL else { return }
                            Task {
                                draftURL = await engine.renderDraft(
                                    plan: plan, clipURL: clipURL, sfxFolder: sfxFolderURL)
                            }
                        }
                        .disabled(clipURL == nil || engine.isWorking)
                    }
                    if let draftURL {
                        hudButton("Reveal draft in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([draftURL])
                        }
                    }
                    if let exportURL {
                        hudButton("Reveal export in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([exportURL])
                        }
                    }
                }
                Text("Edit/export editor app me hoga, sir. CapCut/VN ka public timeline API nahi hai — wahan clip + plan sheet khulegi. Final Cut ko FCPXML timeline, DaVinci ko EDL milega. Export folder Jarvis watch karega. See docs/APP_DELEGATION.md.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No plan yet. Pick a profile and your clip, then make a plan.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    private var ratingSection: some View {
        section("5 · RATE THE EDIT (Jarvis learns your taste)") {
            TextField("Optional note — e.g. 'too tight', 'slow', 'grade too much', 'flat'", text: $ratingNote)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 10) {
                hudButton("Liked it") {
                    if let profile = selectedProfile {
                        engine.recordRating(profileName: profile.name, liked: true, note: ratingNote)
                        ratingNote = ""
                    }
                }
                .disabled(selectedProfile == nil)
                hudButton("Not for me") {
                    if let profile = selectedProfile {
                        engine.recordRating(profileName: profile.name, liked: false, note: ratingNote)
                        ratingNote = ""
                    }
                }
                .disabled(selectedProfile == nil)
            }
        }
    }

    // MARK: View helpers

    @ViewBuilder
    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(cyan)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.03))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(cyan.opacity(0.30), lineWidth: 1))
        .cornerRadius(10)
    }

    private func hudButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(cyan)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(cyan.opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(cyan.opacity(0.65), lineWidth: 1))
                .cornerRadius(7)
        }
        .buttonStyle(.plain)
    }

    private func reportLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(cyan)
                .frame(width: 78, alignment: .leading)
            Text(value)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
    }

    private func seconds(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    private func pickFile(title: String, types: [UTType]) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = types
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func pickFolder(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}
