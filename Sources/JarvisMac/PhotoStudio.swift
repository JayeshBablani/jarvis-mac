// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import SwiftUI
import AppKit
import CoreImage
import CoreVideo
import Vision
import UniformTypeIdentifiers
import ImageIO

// MARK: - Photo Studio (Module B)
//
// Jay's still-photo counterpart to the Edit Studio: import one photo or a
// batch, learn a reference photo's colour style as *parameters only*
// (warmth / saturation / contrast / fade / grain estimate / aspect — the
// reference pixels are never copied into Jay's photo), auto-enhance,
// colour-match toward the reference, hand-tune with sliders, crop
// face-aware for reels/posts, burn a reel-cover title, compare
// before/after, batch-apply a preset, and export JPEG/PNG/HEIC copies.
// Originals are never overwritten: exports always get fresh unique names.
//
// Everything is local and free: CoreImage filters + Vision (face
// rectangles, person segmentation) on-device. No paid APIs, no network.
//
// Honest limits (also shown in the UI):
//   - No generative inpainting / object removal / sky replacement. There
//     is no local model for that in this app, so Jarvis does not pretend.
//   - Background blur IS implemented, via VNGeneratePersonSegmentation-
//     Request compositing (sharp person over a blurred copy). Mask edges
//     can halo around hair/glasses and it needs a recognisable person;
//     with no person found the photo is left unblurred and Jarvis says so.
//   - Colour match is a statistical grade approximation from sampled
//     colour moments, not a true colour-transfer / LUT clone.
//   - Grain/fade numbers are estimates from a downscaled sample; heavy
//     texture (foliage, crowds) inflates the grain estimate.
//   - Face-aware crop uses face rectangles only — no identity, no
//     facial recognition, nothing stored about who is in the photo.
//
// Integration (coordinator):
//   1. Models.swift: add `case photoStudio` to HUDMode (+ label/icon).
//   2. HUDView.swift rightColumn switch:
//        case .photoStudio:
//            PhotoStudioView(engine: PhotoStudioEngine.shared, theme: theme)
//   3. CommandRouter: before generic fallbacks, offer the transcript to
//        if let reply = PhotoStudioEngine.shared.handleVoiceCommand(text) {
//            state.reply(reply); return
//        }
//      nil means "not a photo intent" — keep routing as before.
//   4. No new permissions/entitlements: fileImporter + drag/drop only.
//      If the app is ever sandboxed, imported URLs already call
//      startAccessingSecurityScopedResource() in importPhotos(_:).

// MARK: - Crop / export / text enums

enum PhotoCropPreset: String, Codable, CaseIterable, Identifiable {
    case original
    case reel9x16
    case portrait4x5
    case square1x1
    case wide16x9

    var id: String { rawValue }

    var label: String {
        switch self {
        case .original: return "Original"
        case .reel9x16: return "9:16 Reel"
        case .portrait4x5: return "4:5 Post"
        case .square1x1: return "1:1 Square"
        case .wide16x9: return "16:9 Wide"
        }
    }

    /// width / height; nil keeps the photo's own aspect.
    var aspectRatio: Double? {
        switch self {
        case .original: return nil
        case .reel9x16: return 9.0 / 16.0
        case .portrait4x5: return 4.0 / 5.0
        case .square1x1: return 1.0
        case .wide16x9: return 16.0 / 9.0
        }
    }
}

enum PhotoExportFormat: String, Codable, CaseIterable, Identifiable {
    case jpeg
    case png
    case heic

    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
    var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
    var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        }
    }
}

enum PhotoTextPosition: String, Codable, CaseIterable, Identifiable {
    case top
    case upperThird
    case center
    case lowerThird
    case bottom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .top: return "Top"
        case .upperThird: return "Upper third"
        case .center: return "Centre"
        case .lowerThird: return "Lower third"
        case .bottom: return "Bottom"
        }
    }

    /// Centre of the text block as a fraction of image height,
    /// measured from the TOP (AppKit drawing flips internally).
    var heightFractionFromTop: Double {
        switch self {
        case .top: return 0.14
        case .upperThird: return 0.30
        case .center: return 0.50
        case .lowerThird: return 0.68
        case .bottom: return 0.84
        }
    }
}

enum PhotoTextColour: String, Codable, CaseIterable, Identifiable {
    case white
    case black
    case yellow
    case cyan

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var nsColor: NSColor {
        switch self {
        case .white: return .white
        case .black: return .black
        case .yellow: return NSColor(red: 1.0, green: 0.85, blue: 0.15, alpha: 1)
        case .cyan: return NSColor(red: 0.20, green: 0.85, blue: 1.0, alpha: 1)
        }
    }
}

// MARK: - Adjustments

/// All slider state for one grade. Neutral values are the defaults, so a
/// fresh PhotoAdjustments() renders the photo unchanged. Ranges are the
/// UI slider ranges; the render pipeline clamps again defensively.
struct PhotoAdjustments: Codable, Equatable {
    var autoEnhance: Bool = false
    var exposureEV: Double = 0          // -2 ... +2 (CIExposureAdjust)
    var contrast: Double = 1            // 0.5 ... 1.5, 1 = neutral
    var saturation: Double = 1          // 0 ... 2, 1 = neutral
    var temperature: Double = 0         // -100 (cool) ... +100 (warm)
    var tint: Double = 0                // -100 (green) ... +100 (magenta)
    var sharpness: Double = 0           // 0 ... 1
    var noiseReduction: Double = 0      // 0 ... 1
    var vignette: Double = 0            // 0 ... 1
    var grain: Double = 0               // 0 ... 1 (synthetic monochrome grain)
    var fade: Double = 0                // 0 ... 1 (lifted blacks, film fade)
    var straightenDegrees: Double = 0   // -15 ... +15
    var backgroundBlur: Double = 0      // 0 ... 1 (Vision person segmentation)

    private enum CodingKeys: String, CodingKey {
        case autoEnhance, exposureEV, contrast, saturation, temperature, tint
        case sharpness, noiseReduction, vignette, grain, fade
        case straightenDegrees, backgroundBlur
    }

    init() {}

    // decodeIfPresent everywhere so presets saved by older versions
    // (missing newer keys) still load instead of vanishing.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoEnhance = try c.decodeIfPresent(Bool.self, forKey: .autoEnhance) ?? false
        exposureEV = try c.decodeIfPresent(Double.self, forKey: .exposureEV) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0
        tint = try c.decodeIfPresent(Double.self, forKey: .tint) ?? 0
        sharpness = try c.decodeIfPresent(Double.self, forKey: .sharpness) ?? 0
        noiseReduction = try c.decodeIfPresent(Double.self, forKey: .noiseReduction) ?? 0
        vignette = try c.decodeIfPresent(Double.self, forKey: .vignette) ?? 0
        grain = try c.decodeIfPresent(Double.self, forKey: .grain) ?? 0
        fade = try c.decodeIfPresent(Double.self, forKey: .fade) ?? 0
        straightenDegrees = try c.decodeIfPresent(Double.self, forKey: .straightenDegrees) ?? 0
        backgroundBlur = try c.decodeIfPresent(Double.self, forKey: .backgroundBlur) ?? 0
    }

    var isNeutral: Bool { self == PhotoAdjustments() }
}

// MARK: - Colour statistics (reference learning)

/// Colour moments sampled from one photo. Extends the EditEngine
/// ColourStats idea (hue/saturation/brightness/contrast/warmth) with the
/// still-photo extras Jay asked for: fade, grain estimate and aspect.
/// All values normalised; warmth is -1 (cool) ... +1 (warm).
struct PhotoColourStats: Codable, Equatable {
    var meanR: Double = 0.5
    var meanG: Double = 0.5
    var meanB: Double = 0.5
    var meanHue: Double = 0             // 0...1 circular mean, sat-weighted
    var meanSaturation: Double = 0      // 0...1 per-pixel HSV mean
    var meanBrightness: Double = 0.5    // 0...1
    var contrast: Double = 0.5          // 0...1 from luminance std-dev
    var warmth: Double = 0              // -1...1, meanR - meanB
    var fade: Double = 0                // 0...1 estimate from lifted blacks
    var grainEstimate: Double = 0       // 0...1 estimate from neighbour diffs
    var blackPoint: Double = 0          // 5th-percentile luminance
    var whitePoint: Double = 1          // 95th-percentile luminance
    var aspectRatio: Double = 1         // width / height
    var pixelWidth: Int = 0
    var pixelHeight: Int = 0

    /// Bridge to the video engine's stats type, for shared reporting.
    var asColourStats: ColourStats {
        ColourStats(meanHue: meanHue,
                    meanSaturation: meanSaturation,
                    meanBrightness: meanBrightness,
                    contrast: contrast,
                    warmth: warmth)
    }

    var summary: String {
        String(format: "warmth %+.2f · sat %.2f · bright %.2f · contrast %.2f · fade %.2f · grain~%.2f · %.2f aspect (%d×%d)",
               warmth, meanSaturation, meanBrightness, contrast,
               fade, grainEstimate, aspectRatio, pixelWidth, pixelHeight)
    }
}

/// A learned reference look: parameters only, never the reference pixels.
struct PhotoReferenceStyle: Identifiable, Codable {
    var id: UUID = UUID()
    var name: String
    var createdAt: Date = Date()
    var sourceFileName: String
    var stats: PhotoColourStats
}

/// A named, reusable grade. Persisted as JSON in Application Support.
struct PhotoPreset: Identifiable, Codable {
    var id: UUID = UUID()
    var name: String
    var createdAt: Date = Date()
    var adjustments: PhotoAdjustments
    var crop: PhotoCropPreset
    /// Reference the grade was matched toward, if any (for display and
    /// per-photo batch colour-match; sliders above are the frozen grade).
    var referenceStats: PhotoColourStats?
    var referenceName: String?
    var likedCount: Int = 0
    var dislikedCount: Int = 0
}

// MARK: - Reel-cover text overlay

struct PhotoTextOverlay: Codable, Equatable {
    var title: String = ""
    var subtitle: String = ""
    /// Title size as a fraction of image width, so preview and full-res
    /// export match. 0.09 ≈ big cover title on a 1080-wide reel cover.
    var fontSizeFraction: Double = 0.09
    var position: PhotoTextPosition = .lowerThird
    var colour: PhotoTextColour = .white
    var backgroundBox: Bool = true
    var showSafeZoneGuides: Bool = true   // preview only, never exported

    private enum CodingKeys: String, CodingKey {
        case title, subtitle, fontSizeFraction, position, colour
        case backgroundBox, showSafeZoneGuides
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        fontSizeFraction = try c.decodeIfPresent(Double.self, forKey: .fontSizeFraction) ?? 0.09
        position = try c.decodeIfPresent(PhotoTextPosition.self, forKey: .position) ?? .lowerThird
        colour = try c.decodeIfPresent(PhotoTextColour.self, forKey: .colour) ?? .white
        backgroundBox = try c.decodeIfPresent(Bool.self, forKey: .backgroundBox) ?? true
        showSafeZoneGuides = try c.decodeIfPresent(Bool.self, forKey: .showSafeZoneGuides) ?? true
    }

    var hasText: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - Imported photo + detected editor

struct PhotoItem: Identifiable {
    let id = UUID()
    let url: URL
    var thumbnail: NSImage?
    var stats: PhotoColourStats?
    /// Per-photo grade, set by batch-apply / batch colour-match.
    /// The engine's live `adjustments` edit the selected photo and are
    /// written back here on selection change and before export.
    var adjustments: PhotoAdjustments = PhotoAdjustments()
    var crop: PhotoCropPreset = .original

    var name: String { url.lastPathComponent }
}

struct ExternalPhotoEditor: Identifiable {
    let id: String          // bundle ID when known, else app path
    let name: String
    let bundleID: String?
    let appURL: URL
}

// MARK: - Voice intent

enum PhotoVoiceIntent {
    case editPhoto          // "photo edit karo"
    case reelCover          // "reel cover banao"
    case matchReference     // "is photo jaisa grade lagao"
    case autoEnhance        // "photo auto enhance karo"
    case backgroundBlur     // "background blur karo"
    case exportPhoto        // "photo export karo"
    case ratePhoto(liked: Bool)

    /// Returns nil for anything that is not clearly a photo command, so
    /// the CommandRouter can fall through to its other intents. Generic
    /// phrases ("pasand aaya") deliberately do NOT match — those belong
    /// to the edit engine unless Jay says photo/cover/grade.
    static func match(_ transcript: String) -> PhotoVoiceIntent? {
        var text = transcript.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["jarvis,", "jarvis "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespaces)
        }
        let mentionsPhoto = text.contains("photo") || text.contains("tasveer")
            || text.contains("image") || text.contains("cover")
            || text.contains("grade") || text.contains("background blur")
        guard mentionsPhoto else { return nil }

        if text.contains("reel cover") || text.contains("cover banao")
            || text.contains("cover bana") {
            return .reelCover
        }
        if text.contains("jaisa grade") || text.contains("jaisa colour")
            || text.contains("jaisa color") || text.contains("reference jaisa")
            || text.contains("usi photo jaisa") || text.contains("is photo jaisa") {
            return .matchReference
        }
        if text.contains("background blur") || text.contains("bg blur") {
            return .backgroundBlur
        }
        if text.contains("auto enhance") || text.contains("enhance karo") {
            return .autoEnhance
        }
        if text.contains("export") || text.contains("save kar do photo")
            || text.contains("photo save") {
            return .exportPhoto
        }
        if text.contains("pasand nahi") || text.contains("achha nahi laga") {
            return .ratePhoto(liked: false)
        }
        if text.contains("pasand aaya") || text.contains("bahut badhiya") {
            return .ratePhoto(liked: true)
        }
        if text.contains("photo edit") || text.contains("photo studio")
            || text.contains("edit karo") || text.contains("edit kar do") {
            return .editPhoto
        }
        return nil
    }
}

// MARK: - Engine

@MainActor
final class PhotoStudioEngine: ObservableObject {
    static let shared = PhotoStudioEngine()

    @Published var items: [PhotoItem] = []
    @Published var selectedID: UUID?
    @Published var adjustments: PhotoAdjustments = PhotoAdjustments()
    @Published var cropPreset: PhotoCropPreset = .original
    @Published var textOverlay: PhotoTextOverlay = PhotoTextOverlay()
    @Published var referenceStyle: PhotoReferenceStyle?
    @Published var referenceStyles: [PhotoReferenceStyle] = []
    @Published var presets: [PhotoPreset] = []
    @Published var selectedPresetID: UUID?
    @Published var exportFormat: PhotoExportFormat = .jpeg
    @Published var lastExports: [URL] = []
    @Published var detectedEditors: [ExternalPhotoEditor] = []
    /// Face rectangles for the selected photo, normalised 0...1 with a
    /// TOP-LEFT origin (converted from Vision's bottom-left origin), so
    /// the SwiftUI preview overlay can use them directly.
    @Published var faceBoxes: [CGRect] = []
    @Published var previewImage: NSImage?
    @Published var originalPreviewImage: NSImage?
    @Published var comparisonFraction: Double = 0.5   // before/after wipe
    @Published var isWorking: Bool = false
    @Published var statusLine: String =
        "Photo Studio ready, sir. Photo drop kijiye ya import kijiye — original kabhi overwrite nahi hoga."

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var previewToken = 0

    var selectedItem: PhotoItem? {
        items.first(where: { $0.id == selectedID }) ?? items.first
    }

    var selectedPreset: PhotoPreset? {
        presets.first(where: { $0.id == selectedPresetID })
    }

    init() {
        presets = Self.loadJSON([PhotoPreset].self, from: Self.presetsFile) ?? []
        referenceStyles = Self.loadJSON([PhotoReferenceStyle].self,
                                        from: Self.referenceStylesFile) ?? []
        referenceStyle = referenceStyles.last
        detectedEditors = Self.detectExternalEditors()
    }

    // MARK: Storage

    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let dir = base.appendingPathComponent("JarvisMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        return dir
    }

    private static var presetsFile: URL {
        supportDirectory.appendingPathComponent("photo-presets.json")
    }

    private static var referenceStylesFile: URL {
        supportDirectory.appendingPathComponent("photo-reference-styles.json")
    }

    private static func loadJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    private func saveJSON<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: Import (single + batch)

    /// Adds photos (skips duplicates and non-images), analyses each one
    /// and selects the first newly added photo. Originals are only read.
    func importPhotos(_ urls: [URL]) {
        let imageURLs = urls.filter { url in
            guard let type = UTType(filenameExtension: url.pathExtension.lowercased())
            else { return false }
            return type.conforms(to: .image)
        }
        guard !imageURLs.isEmpty else {
            statusLine = "Sir, woh image file nahi lagi. JPG, PNG, HEIC jaisi photo dijiye."
            return
        }
        var firstNewID: UUID?
        var added = 0
        for url in imageURLs {
            // Harmless when unsandboxed; required if ever sandboxed.
            _ = url.startAccessingSecurityScopedResource()
            if items.contains(where: { $0.url == url }) { continue }
            var item = PhotoItem(url: url)
            item.thumbnail = Self.thumbnail(for: url, maxPixel: 320)
            item.stats = analysePhoto(at: url)
            items.append(item)
            added += 1
            if firstNewID == nil { firstNewID = item.id }
        }
        if let firstNewID {
            select(id: firstNewID)
            statusLine = added == 1
                ? "Photo aa gayi, sir: \(selectedItem?.name ?? ""). Auto-enhance, reference grade ya reel cover — boliye."
                : "\(added) photos import ho gayi, sir. Ek select karke grade kijiye, ya preset batch-apply kar dijiye."
        } else {
            statusLine = "Woh photo pehle se studio me hai, sir."
        }
    }

    func removeItem(id: UUID) {
        items.removeAll(where: { $0.id == id })
        if selectedID == id {
            selectedID = items.first?.id
            if let next = items.first { loadLiveState(from: next) }
            refreshPreview()
        }
        statusLine = "Photo studio se hata di, sir. Original file waise ki waisi hai."
    }

    func select(id: UUID) {
        writeBackLiveState()
        selectedID = id
        faceBoxes = []
        if let item = items.first(where: { $0.id == id }) {
            loadLiveState(from: item)
        }
        refreshPreview()
    }

    private func loadLiveState(from item: PhotoItem) {
        adjustments = item.adjustments
        cropPreset = item.crop
    }

    /// The live sliders edit the selected photo; persist them onto the
    /// item before switching selection or exporting a batch.
    func writeBackLiveState() {
        guard let id = selectedID,
              let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].adjustments = adjustments
        items[index].crop = cropPreset
    }

    private static func thumbnail(for url: URL, maxPixel: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    // MARK: Reference style learning

    /// Learns a reference photo's colour parameters and saves the style.
    /// Only numbers are stored — never the reference image itself.
    @discardableResult
    func learnReference(url: URL, name: String) -> PhotoReferenceStyle? {
        _ = url.startAccessingSecurityScopedResource()
        guard let stats = analysePhoto(at: url) else {
            statusLine = "Reference photo padh nahi paya, sir. Doosri file try kijiye."
            return nil
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let style = PhotoReferenceStyle(
            name: cleanName.isEmpty
                ? url.deletingPathExtension().lastPathComponent
                : cleanName,
            sourceFileName: url.lastPathComponent,
            stats: stats)
        referenceStyles.removeAll(where: { $0.name == style.name })
        referenceStyles.append(style)
        referenceStyle = style
        saveJSON(referenceStyles, to: Self.referenceStylesFile)
        statusLine = "Reference seekh liya, sir (\(style.name)): \(stats.summary). Ab 'is photo jaisa grade lagao' boliye."
        return style
    }

    func learnReferenceFromSelected(name: String) {
        guard let item = selectedItem else {
            statusLine = "Pehle ek photo import kijiye, sir — phir usee ko reference bana dunga."
            return
        }
        learnReference(url: item.url, name: name)
    }

    func useReferenceStyle(_ style: PhotoReferenceStyle) {
        referenceStyle = style
        statusLine = "Reference set hai, sir: \(style.name). \(style.stats.summary)"
    }

    /// Colour statistics via a 96×96 sampled bitmap (histogram, moments,
    /// percentiles) cross-checked with a CIAreaAverage mean colour —
    /// same sampling approach as EditEngine.makeSample.
    func analysePhoto(at url: URL) -> PhotoColourStats? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }

        // True pixel size from the source properties when available.
        var pixelWidth = cg.width
        var pixelHeight = cg.height
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int,
           let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 {
            // EXIF orientations 5-8 swap width/height once applied.
            let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
            if (5...8).contains(orientation) {
                pixelWidth = h; pixelHeight = w
            } else {
                pixelWidth = w; pixelHeight = h
            }
        }

        let side = 96
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let colourSpace = CGColorSpaceCreateDeviceRGB()
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side * 4,
                space: colourSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        var sumR = 0.0, sumG = 0.0, sumB = 0.0
        var saturationSum = 0.0, brightnessSum = 0.0
        var hueX = 0.0, hueY = 0.0
        var luminances: [Double] = []
        luminances.reserveCapacity(side * side)
        var histogram = [Double](repeating: 0, count: 16)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255
            let g = Double(pixels[i + 1]) / 255
            let b = Double(pixels[i + 2]) / 255
            sumR += r; sumG += g; sumB += b
            let hsv = Self.rgbToHSV(r: r, g: g, b: b)
            saturationSum += hsv.s
            brightnessSum += hsv.v
            let angle = hsv.h * 2 * Double.pi
            hueX += cos(angle) * hsv.s
            hueY += sin(angle) * hsv.s
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            luminances.append(lum)
            histogram[min(15, Int(lum * 16))] += 1
        }
        let count = Double(side * side)
        var meanR = sumR / count, meanG = sumG / count, meanB = sumB / count

        // CIAreaAverage cross-check on the full image (mean colour only).
        if let ci = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
           let avg = areaAverageColour(ciImage: ci) {
            meanR = (meanR + avg.r) / 2
            meanG = (meanG + avg.g) / 2
            meanB = (meanB + avg.b) / 2
        }

        let meanLum = luminances.reduce(0, +) / count
        let variance = luminances.reduce(0) { $0 + ($1 - meanLum) * ($1 - meanLum) } / count
        let sorted = luminances.sorted()
        let blackPoint = sorted[Int(0.05 * Double(sorted.count - 1))]
        let whitePoint = sorted[Int(0.95 * Double(sorted.count - 1))]

        // Grain estimate: mean absolute neighbour difference. Real grain
        // raises it everywhere; busy texture raises it too — labelled ~.
        var neighbourDiff = 0.0
        var neighbourCount = 0.0
        for y in 0..<side {
            for x in 0..<(side - 1) {
                neighbourDiff += abs(luminances[y * side + x + 1] - luminances[y * side + x])
                neighbourCount += 1
            }
        }
        let meanNeighbourDiff = neighbourCount > 0 ? neighbourDiff / neighbourCount : 0

        var hue = atan2(hueY, hueX) / (2 * Double.pi)
        if hue < 0 { hue += 1 }
        // Histogram shadow mass: faded photos pile pixels just above
        // black instead of in the darkest bin. Blended into fade below.
        let shadowMass = (histogram[0] + histogram[1]) / count
        let histogramFade = Self.clamp((blackPoint - 0.02) / 0.18, 0, 1)
            * Self.clamp(1 - shadowMass, 0, 1)

        return PhotoColourStats(
            meanR: meanR, meanG: meanG, meanB: meanB,
            meanHue: hue,
            meanSaturation: Self.clamp(saturationSum / count, 0, 1),
            meanBrightness: Self.clamp(brightnessSum / count, 0, 1),
            contrast: Self.clamp(sqrt(variance) * 2.2, 0, 1),
            warmth: Self.clamp(meanR - meanB, -1, 1),
            fade: Self.clamp(histogramFade + (blackPoint - 0.02) / 0.36, 0, 1),
            grainEstimate: Self.clamp((meanNeighbourDiff - 0.015) / 0.10, 0, 1),
            blackPoint: blackPoint,
            whitePoint: whitePoint,
            aspectRatio: pixelHeight > 0 ? Double(pixelWidth) / Double(pixelHeight) : 1,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight)
    }

    private func areaAverageColour(ciImage: CIImage) -> (r: Double, g: Double, b: Double)? {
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

    // MARK: Grade actions

    func applyAutoEnhance() {
        guard selectedItem != nil else {
            statusLine = "Pehle photo import kijiye, sir, phir auto-enhance kar dunga."
            return
        }
        adjustments.autoEnhance = true
        refreshPreview()
        statusLine = "Auto-enhance laga diya, sir (CoreImage auto-adjustment). Sliders se upar-neeche kar sakte hain."
    }

    func resetAdjustments() {
        adjustments = PhotoAdjustments()
        refreshPreview()
        statusLine = "Grade reset kar diya, sir. Photo original jaisi hai preview me."
    }

    /// Sets the live sliders so the selected photo moves toward the
    /// reference stats. Strength 0...1 (0.8 default: close, not cloned).
    func applyColourMatch(strength: Double = 0.8) {
        guard let item = selectedItem else {
            statusLine = "Pehle apni photo import kijiye, sir."
            return
        }
        guard let reference = referenceStyle else {
            statusLine = "Reference photo pehle seekhna padega, sir — reference import karke 'Learn reference' dabaiye."
            return
        }
        let current = item.stats ?? analysePhoto(at: item.url) ?? PhotoColourStats()
        adjustments = Self.adjustments(matching: reference.stats,
                                       from: current,
                                       strength: strength,
                                       keeping: adjustments)
        refreshPreview()
        statusLine = "Reference jaisa grade laga diya, sir (\(reference.name)). Ye statistical match hai, exact clone nahi — sliders se fine-tune kijiye."
    }

    /// Pure mapping: reference stats + this photo's stats -> sliders.
    /// Shared by single colour-match and per-photo batch colour-match.
    static func adjustments(matching ref: PhotoColourStats,
                            from current: PhotoColourStats,
                            strength: Double,
                            keeping base: PhotoAdjustments = PhotoAdjustments())
        -> PhotoAdjustments {
        let s = clamp(strength, 0, 1)
        var result = base
        result.autoEnhance = false
        // Exposure toward reference brightness (log-ish, gentle).
        result.exposureEV = clamp((ref.meanBrightness - current.meanBrightness) * 1.6 * s,
                                  -1.5, 1.5)
        // Saturation/contrast as ratios toward the reference levels.
        let satRatio = (ref.meanSaturation + 0.05) / (current.meanSaturation + 0.05)
        result.saturation = clamp(1 + (satRatio - 1) * s, 0.2, 2.0)
        let contrastRatio = (ref.contrast + 0.10) / (current.contrast + 0.10)
        result.contrast = clamp(1 + (contrastRatio - 1) * 0.8 * s, 0.6, 1.5)
        // Warmth difference -> temperature slider; green/magenta from the
        // reference's green balance relative to its red/blue mean.
        result.temperature = clamp((ref.warmth - current.warmth) * 220 * s, -100, 100)
        let refTint = ref.meanG - (ref.meanR + ref.meanB) / 2
        let curTint = current.meanG - (current.meanR + current.meanB) / 2
        result.tint = clamp((curTint - refTint) * 300 * s, -60, 60)
        result.fade = clamp(ref.fade * s, 0, 1)
        result.grain = clamp(ref.grainEstimate * 0.7 * s, 0, 1)
        return result
    }

    /// Reel-cover setup: 9:16 face-aware crop + safe-zone guides on.
    /// Does not invent a title — Jay's words stay Jay's.
    func setupReelCover() {
        cropPreset = .reel9x16
        textOverlay.showSafeZoneGuides = true
        if textOverlay.position == .center { textOverlay.position = .lowerThird }
        detectFaces()
        refreshPreview()
        statusLine = textOverlay.hasText
            ? "Reel cover ready hai, sir: 9:16 crop, safe-zone guides on. Title safe area me hai ya nahi, preview me dekh lijiye."
            : "Reel cover frame set hai, sir: 9:16 crop aur safe-zone guides on. Ab cover ka title type kijiye — main guess nahi karunga."
    }

    // MARK: Face detection (crop guidance only, no identification)

    /// Runs VNDetectFaceRectanglesRequest on a downscaled copy of the
    /// selected photo. Boxes only — who the person is, is never asked.
    @discardableResult
    func detectFaces() -> [CGRect] {
        guard let item = selectedItem else { faceBoxes = []; return [] }
        faceBoxes = Self.faceRectangles(at: item.url)
        if cropPreset != .original {
            statusLine = faceBoxes.isEmpty
                ? "Face nahi mila, sir — crop centre se hoga. Photo me chehra saaf dikhna chahiye face-aware crop ke liye."
                : "\(faceBoxes.count) face mila, sir — \(cropPreset.label) crop chehre ko frame me rakhega."
        }
        return faceBoxes
    }

    /// Normalised face boxes, TOP-LEFT origin.
    static func faceRectangles(at url: URL) -> [CGRect] {
        guard let cg = downscaledCGImage(at: url, maxPixel: 1024) else { return [] }
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).map { observation in
            let box = observation.boundingBox   // Vision: bottom-left origin
            return CGRect(x: box.minX,
                          y: 1 - box.maxY,
                          width: box.width,
                          height: box.height)
        }
    }

    private static func downscaledCGImage(at url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: Preview

    /// Re-renders the before/after previews at preview resolution.
    /// Cheap enough on slider drag for typical photos; a token guards
    /// against stale renders landing after a newer one.
    func refreshPreview() {
        guard let item = selectedItem else {
            previewImage = nil
            originalPreviewImage = nil
            return
        }
        previewToken += 1
        let token = previewToken
        let edited = render(item: item, adjustments: adjustments, crop: cropPreset,
                            text: textOverlay, maxDimension: 1100)
        let original = render(item: item, adjustments: PhotoAdjustments(),
                              crop: cropPreset, text: nil, maxDimension: 1100)
        guard token == previewToken else { return }
        previewImage = edited.map { NSImage(cgImage: $0,
                                            size: NSSize(width: $0.width, height: $0.height)) }
        originalPreviewImage = original.map { NSImage(cgImage: $0,
                                                      size: NSSize(width: $0.width, height: $0.height)) }
    }

    // MARK: Render pipeline

    /// Full pipeline for one photo. `maxDimension` nil = full resolution
    /// (export). Text is burned in only when `text` has content; safe-zone
    /// guides are a preview overlay and are never rendered here.
    func render(item: PhotoItem,
                adjustments adj: PhotoAdjustments,
                crop: PhotoCropPreset,
                text: PhotoTextOverlay?,
                maxDimension: Int?) -> CGImage? {
        guard var image = CIImage(contentsOf: item.url,
                                  options: [.applyOrientationProperty: true])
        else { return nil }

        // Background blur first, while mask and image still share the
        // original extent (before straighten/crop move things around).
        if adj.backgroundBlur > 0.01 {
            image = backgroundBlurred(image, amount: adj.backgroundBlur,
                                      sourceURL: item.url) ?? image
        }

        if abs(adj.straightenDegrees) > 0.05 {
            image = straightened(image, degrees: adj.straightenDegrees)
        }

        if adj.autoEnhance {
            for filter in image.autoAdjustmentFilters(
                options: [CIImageAutoAdjustmentOption.enhance: true,
                          CIImageAutoAdjustmentOption.redEye: false]) {
                filter.setValue(image, forKey: kCIInputImageKey)
                if let output = filter.outputImage { image = output }
            }
            image = image.cropped(to: image.extent)
        }

        if abs(adj.exposureEV) > 0.001 {
            image = apply("CIExposureAdjust", to: image,
                          params: ["inputEV": adj.exposureEV])
        }
        if abs(adj.temperature) > 0.5 || abs(adj.tint) > 0.5 {
            // Slider + = warmer: a lower neutral Kelvin warms the result.
            let neutralKelvin = 6500 - Self.clamp(adj.temperature, -100, 100) * 25
            image = apply("CITemperatureAndTint", to: image, params: [
                "inputNeutral": CIVector(x: neutralKelvin,
                                         y: Self.clamp(adj.tint, -100, 100)),
                "inputTargetNeutral": CIVector(x: 6500, y: 0),
            ])
        }
        if abs(adj.saturation - 1) > 0.001 || abs(adj.contrast - 1) > 0.001 {
            image = apply("CIColorControls", to: image, params: [
                "inputSaturation": Self.clamp(adj.saturation, 0, 2),
                "inputContrast": Self.clamp(adj.contrast, 0.5, 1.5),
                "inputBrightness": 0.0,
            ])
        }
        if adj.fade > 0.001 {
            let lift = adj.fade * 0.12
            let scale = 1 - adj.fade * 0.15
            image = apply("CIColorMatrix", to: image, params: [
                "inputRVector": CIVector(x: scale, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: scale, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: scale, w: 0),
                "inputBiasVector": CIVector(x: lift, y: lift, z: lift, w: 0),
            ])
        }
        if adj.noiseReduction > 0.001 {
            image = apply("CINoiseReduction", to: image, params: [
                "inputNoiseLevel": adj.noiseReduction * 0.08,
                "inputSharpness": 0.4,
            ])
        }
        if adj.sharpness > 0.001 {
            image = apply("CISharpenLuminance", to: image, params: [
                "inputRadius": 1.69,
                "inputSharpness": adj.sharpness * 1.2,
            ])
        }
        if adj.grain > 0.001 {
            image = addingGrain(to: image, amount: adj.grain)
        }
        if adj.vignette > 0.001 {
            let radius = Double(min(image.extent.width, image.extent.height)) * 0.75
            image = apply("CIVignette", to: image, params: [
                "inputRadius": radius,
                "inputIntensity": adj.vignette * 1.2,
            ])
        }

        // Crop last (face-aware), so the grade is judged on the frame
        // Jay will actually post.
        if let aspect = crop.aspectRatio {
            let faces = (item.id == selectedID && !faceBoxes.isEmpty)
                ? faceBoxes
                : Self.faceRectangles(at: item.url)
            let rect = Self.cropRect(in: image.extent, aspect: aspect, faces: faces)
            image = image.cropped(to: rect)
        }

        // Normalise origin to (0,0) and optionally downscale for preview.
        image = image.transformed(by: CGAffineTransform(
            translationX: -image.extent.origin.x,
            y: -image.extent.origin.y))
        if let maxDimension {
            let longest = max(image.extent.width, image.extent.height)
            if longest > CGFloat(maxDimension) {
                let scale = CGFloat(maxDimension) / longest
                image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
        }

        guard let cg = ciContext.createCGImage(image, from: image.extent) else { return nil }
        if let text, text.hasText {
            return Self.drawingText(text, over: cg) ?? cg
        }
        return cg
    }

    private func apply(_ name: String, to image: CIImage,
                       params: [String: Any]) -> CIImage {
        var parameters = params
        parameters[kCIInputImageKey] = image
        guard let filter = CIFilter(name: name, parameters: parameters),
              let output = filter.outputImage else { return image }
        // Keep the working extent stable across filters that grow it.
        return output.cropped(to: image.extent)
    }

    private func straightened(_ image: CIImage, degrees: Double) -> CIImage {
        let extent = image.extent
        let center = CGPoint(x: extent.midX, y: extent.midY)
        let radians = CGFloat(degrees * Double.pi / 180)
        let transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: radians)
            .translatedBy(x: -center.x, y: -center.y)
        let rotated = image.transformed(by: transform)
        // Crop to the largest centred rectangle that stays inside the
        // rotated frame, so no transparent corners survive.
        let angle = abs(Double(radians))
        let w = Double(extent.width), h = Double(extent.height)
        let innerW = max(10, w * cos(angle) - h * sin(angle))
        let innerH = max(10, h * cos(angle) - w * sin(angle))
        let rect = CGRect(x: center.x - CGFloat(innerW) / 2,
                          y: center.y - CGFloat(innerH) / 2,
                          width: CGFloat(innerW), height: CGFloat(innerH))
        return rotated.cropped(to: rect)
    }

    private func addingGrain(to image: CIImage, amount: Double) -> CIImage {
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else {
            return image
        }
        var grain = noise.cropped(to: image.extent)
        grain = apply("CIColorControls", to: grain, params: [
            "inputSaturation": 0.0, "inputContrast": 1.0, "inputBrightness": 0.0,
        ])
        // Grey noise at low alpha: lifts blacks, dulls whites = film grain.
        let alpha = Self.clamp(amount, 0, 1) * 0.18
        grain = apply("CIColorMatrix", to: grain, params: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha),
        ])
        return apply("CISourceOverCompositing", to: grain,
                     params: ["inputBackgroundImage": image])
    }

    /// Person-segmentation background blur. Returns nil (photo unchanged)
    /// when Vision finds no person — Jarvis says so instead of faking it.
    private func backgroundBlurred(_ image: CIImage, amount: Double,
                                   sourceURL: URL) -> CIImage? {
        guard let cg = Self.downscaledCGImage(at: sourceURL, maxPixel: 1536) else {
            return nil
        }
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first else {
            statusLine = "Background blur ke liye person nahi mila, sir — photo waise hi rakhi hai. Chehra/person saaf dikhne par segmentation kaam karega."
            return nil
        }
        var mask = CIImage(cvPixelBuffer: observation.pixelBuffer)
        // Scale the mask onto the working image extent.
        let scaleX = image.extent.width / mask.extent.width
        let scaleY = image.extent.height / mask.extent.height
        mask = mask.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .cropped(to: image.extent)

        let radius = Double(max(image.extent.width, image.extent.height))
            * 0.02 * Self.clamp(amount, 0, 1)
        let blurred = apply("CIGaussianBlur",
                            to: image.clampedToExtent(),
                            params: ["inputRadius": max(1, radius)])
            .cropped(to: image.extent)
        return apply("CIBlendWithMask", to: image, params: [
            "inputBackgroundImage": blurred,
            "inputMaskImage": mask,
        ])
    }

    /// Largest rect of `aspect` inside `extent`, centred on the face
    /// union when faces exist (with headroom bias), else centred.
    /// `faces` are normalised with a top-left origin; CIImage extent
    /// uses a bottom-left origin — converted here.
    static func cropRect(in extent: CGRect, aspect: Double,
                         faces: [CGRect]) -> CGRect {
        let extentAspect = Double(extent.width / extent.height)
        var cropW = extent.width
        var cropH = extent.height
        if extentAspect > aspect {
            cropW = extent.height * CGFloat(aspect)
        } else {
            cropH = extent.width / CGFloat(aspect)
        }

        var centerX = extent.midX
        var centerY = extent.midY
        if !faces.isEmpty {
            let union = faces.reduce(faces[0]) { $0.union($1) }
            centerX = extent.minX + union.midX * extent.width
            // Top-left normalised y -> bottom-left CI y. Bias the crop
            // slightly below the face centre so heads keep headroom.
            let faceCenterFromBottom = 1 - union.midY
            centerY = extent.minY + CGFloat(faceCenterFromBottom) * extent.height
                - cropH * 0.08
        }
        let originX = min(max(centerX - cropW / 2, extent.minX),
                          extent.maxX - cropW)
        let originY = min(max(centerY - cropH / 2, extent.minY),
                          extent.maxY - cropH)
        return CGRect(x: originX, y: originY, width: cropW, height: cropH)
    }

    // MARK: Reel-cover text drawing (burned into export + preview)

    private static func drawingText(_ overlay: PhotoTextOverlay,
                                    over cg: CGImage) -> CGImage? {
        let width = CGFloat(cg.width)
        let height = CGFloat(cg.height)
        let image = NSImage(cgImage: cg, size: NSSize(width: width, height: height))
        let output = NSImage(size: NSSize(width: width, height: height))
        output.lockFocus()
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))

        let title = overlay.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = overlay.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleSize = max(12, width * CGFloat(clamp(overlay.fontSizeFraction, 0.03, 0.20)))
        let subtitleSize = titleSize * 0.45
        let maxTextWidth = width * 0.86

        func attributed(_ text: String, size: CGFloat) -> NSAttributedString {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byWordWrapping
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.65)
            shadow.shadowBlurRadius = size * 0.08
            shadow.shadowOffset = NSSize(width: 0, height: -size * 0.03)
            return NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .heavy),
                .foregroundColor: overlay.colour.nsColor,
                .paragraphStyle: paragraph,
                // Negative stroke width = fill + outline, cover-style.
                .strokeColor: overlay.colour == .black ? NSColor.white : NSColor.black,
                .strokeWidth: -2.5,
                .shadow: shadow,
            ])
        }

        let titleString = title.isEmpty ? nil : attributed(title, size: titleSize)
        let subtitleString = subtitle.isEmpty ? nil : attributed(subtitle, size: subtitleSize)
        let titleBounds = titleString?.boundingRect(
            with: NSSize(width: maxTextWidth, height: height),
            options: [.usesLineFragmentOrigin]) ?? .zero
        let subtitleBounds = subtitleString?.boundingRect(
            with: NSSize(width: maxTextWidth, height: height),
            options: [.usesLineFragmentOrigin]) ?? .zero
        let gap: CGFloat = (titleString != nil && subtitleString != nil) ? titleSize * 0.18 : 0
        let blockHeight = titleBounds.height + gap + subtitleBounds.height

        // AppKit origin is bottom-left; position fraction is from top.
        let blockCenterY = height * CGFloat(1 - overlay.position.heightFractionFromTop)
        var cursorTop = blockCenterY + blockHeight / 2
        let blockX = (width - maxTextWidth) / 2

        if overlay.backgroundBox {
            let padX = width * 0.035
            let padY = titleSize * 0.28
            let boxRect = NSRect(x: blockX - padX,
                                 y: blockCenterY - blockHeight / 2 - padY,
                                 width: maxTextWidth + padX * 2,
                                 height: blockHeight + padY * 2)
            NSColor.black.withAlphaComponent(0.45).setFill()
            NSBezierPath(roundedRect: boxRect,
                         xRadius: titleSize * 0.22,
                         yRadius: titleSize * 0.22).fill()
        }
        if let titleString {
            cursorTop -= titleBounds.height
            titleString.draw(in: NSRect(x: blockX, y: cursorTop,
                                        width: maxTextWidth,
                                        height: titleBounds.height))
            cursorTop -= gap
        }
        if let subtitleString {
            cursorTop -= subtitleBounds.height
            subtitleString.draw(in: NSRect(x: blockX, y: cursorTop,
                                           width: maxTextWidth,
                                           height: subtitleBounds.height))
        }
        output.unlockFocus()

        var rect = NSRect(x: 0, y: 0, width: width, height: height)
        return output.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    // MARK: Presets + batch

    @discardableResult
    func savePreset(name: String) -> PhotoPreset? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            statusLine = "Preset ka naam dijiye, sir — bina naam save nahi karunga."
            return nil
        }
        var preset = PhotoPreset(name: clean,
                                 adjustments: adjustments,
                                 crop: cropPreset,
                                 referenceStats: referenceStyle?.stats,
                                 referenceName: referenceStyle?.name)
        if let existing = presets.first(where: { $0.name == clean }) {
            preset.id = existing.id
            preset.likedCount = existing.likedCount
            preset.dislikedCount = existing.dislikedCount
            presets.removeAll(where: { $0.id == existing.id })
        }
        presets.append(preset)
        selectedPresetID = preset.id
        saveJSON(presets, to: Self.presetsFile)
        statusLine = "Preset save ho gaya, sir: \(clean). Batch me sab photos par laga sakte hain."
        return preset
    }

    func applyPreset(_ preset: PhotoPreset) {
        selectedPresetID = preset.id
        adjustments = preset.adjustments
        cropPreset = preset.crop
        writeBackLiveState()
        refreshPreview()
        statusLine = "Preset laga diya, sir: \(preset.name) (\(preset.crop.label))."
    }

    func deletePreset(_ preset: PhotoPreset) {
        presets.removeAll(where: { $0.id == preset.id })
        if selectedPresetID == preset.id { selectedPresetID = nil }
        saveJSON(presets, to: Self.presetsFile)
        statusLine = "Preset hata diya, sir: \(preset.name)."
    }

    /// Applies one preset's frozen grade + crop to every imported photo.
    func batchApplyPreset(_ preset: PhotoPreset) {
        guard !items.isEmpty else {
            statusLine = "Batch ke liye pehle photos import kijiye, sir."
            return
        }
        for index in items.indices {
            items[index].adjustments = preset.adjustments
            items[index].crop = preset.crop
        }
        selectedPresetID = preset.id
        if let item = selectedItem { loadLiveState(from: item) }
        refreshPreview()
        statusLine = "Preset '\(preset.name)' \(items.count) photos par lag gaya, sir. Export batch se sab copies ban jayengi — originals untouched."
    }

    /// Per-photo colour match: each photo's own stats are matched toward
    /// the reference individually (better than one frozen grade).
    func batchColourMatch(strength: Double = 0.8) {
        guard let reference = referenceStyle else {
            statusLine = "Reference pehle seekhna padega, sir."
            return
        }
        guard !items.isEmpty else {
            statusLine = "Batch ke liye pehle photos import kijiye, sir."
            return
        }
        for index in items.indices {
            let current = items[index].stats
                ?? analysePhoto(at: items[index].url)
                ?? PhotoColourStats()
            items[index].stats = current
            items[index].adjustments = Self.adjustments(
                matching: reference.stats, from: current, strength: strength,
                keeping: items[index].adjustments)
        }
        if let item = selectedItem { loadLiveState(from: item) }
        refreshPreview()
        statusLine = "\(items.count) photos ko '\(reference.name)' jaisa grade kar diya, sir — har photo apne hisaab se match hui hai."
    }

    // MARK: Export (copies only, unique names, never overwrite)

    /// Exports the selected photo with live sliders + cover text.
    @discardableResult
    func exportSelected(to folder: URL) -> URL? {
        // Phase 5.1: in-Jarvis photo export is opt-in fallback only.
        guard SettingsStore.load().allowInJarvisPhotoExport else {
            statusLine = "Sir, photo export Jarvis ke andar nahi hoga — Photos/editor app me khulega, final edit/export wahi hoga. Fallback chahiye to Settings > App delegation me on kijiye."
            return nil
        }
        writeBackLiveState()
        guard let item = selectedItem else {
            statusLine = "Export ke liye pehle photo select kijiye, sir."
            return nil
        }
        guard let url = export(item: item, adjustments: adjustments,
                               crop: cropPreset, text: textOverlay, to: folder)
        else { return nil }
        lastExports = [url]
        statusLine = "Export ho gaya, sir: \(url.lastPathComponent) (\(exportFormat.label)). Original waise ka waisa hai."
        return url
    }

    /// Exports every imported photo with its own stored grade/crop.
    /// Cover text is applied only to the selected photo (titles are
    /// per-cover, not per-batch).
    @discardableResult
    func exportAll(to folder: URL) -> [URL] {
        guard SettingsStore.load().allowInJarvisPhotoExport else {
            statusLine = "Sir, batch export bhi editor app me hoga. Jarvis style/preset taiyaar karke Photos/editor me kholega; fallback Settings > App delegation me hai."
            return []
        }
        writeBackLiveState()
        guard !items.isEmpty else {
            statusLine = "Export ke liye pehle photos import kijiye, sir."
            return []
        }
        isWorking = true
        var exported: [URL] = []
        for item in items {
            let text = item.id == selectedID ? textOverlay : nil
            if let url = export(item: item, adjustments: item.adjustments,
                                crop: item.crop, text: text, to: folder) {
                exported.append(url)
            }
        }
        isWorking = false
        lastExports = exported
        statusLine = exported.count == items.count
            ? "Batch export complete, sir: \(exported.count) copies \(exportFormat.label) me. Originals untouched."
            : "Sir, \(exported.count)/\(items.count) photos export hui — baaki me dikkat aayi, format badal kar try kijiye (HEIC har Mac par encode nahi hota)."
        return exported
    }

    private func export(item: PhotoItem, adjustments adj: PhotoAdjustments,
                        crop: PhotoCropPreset, text: PhotoTextOverlay?,
                        to folder: URL) -> URL? {
        guard let cg = render(item: item, adjustments: adj, crop: crop,
                              text: text, maxDimension: nil) else {
            statusLine = "Photo render nahi hui, sir: \(item.name)."
            return nil
        }
        let destination = Self.uniqueExportURL(for: item, in: folder,
                                               format: exportFormat)
        // Belt and braces: the unique-name logic already prevents this.
        guard destination.standardizedFileURL != item.url.standardizedFileURL else {
            statusLine = "Export original ko overwrite karta, sir — rok diya. Doosra folder chuniye."
            return nil
        }
        guard let dest = CGImageDestinationCreateWithURL(
            destination as CFURL, exportFormat.utType.identifier as CFString, 1, nil)
        else {
            statusLine = "\(exportFormat.label) encoder nahi mila, sir. JPEG/PNG try kijiye."
            return nil
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.92,
        ]
        CGImageDestinationAddImage(dest, cg, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            statusLine = "Export likh nahi paya, sir: \(destination.lastPathComponent). Folder permission check kijiye."
            return nil
        }
        return destination
    }

    /// name-jarvis-20261223-185500.jpg, then -2, -3, ... if taken.
    /// An existing file is never chosen, so nothing is ever overwritten.
    static func uniqueExportURL(for item: PhotoItem, in folder: URL,
                                format: PhotoExportFormat) -> URL {
        let stem = item.url.deletingPathExtension().lastPathComponent
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        var candidate = folder.appendingPathComponent(
            "\(stem)-jarvis-\(stamp).\(format.fileExtension)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(
                "\(stem)-jarvis-\(stamp)-\(counter).\(format.fileExtension)")
            counter += 1
        }
        return candidate
    }


    // MARK: App delegation handoff (Phase 5.1)

    /// Jarvis prepared the style/preset; Photos or Jay's external editor
    /// does the final edit/export. A written grade sheet travels with the
    /// photo so the exact adjustments can be applied there.
    @discardableResult
    func prepareAndOpenInEditor(explicitAppID: String? = nil) -> String {
        writeBackLiveState()
        guard let item = selectedItem else {
            statusLine = "Pehle photo select kijiye, sir — phir editor app me kholunga."
            return statusLine
        }
        let settings = SettingsStore.load()
        let router = AppDelegationRouter.shared
        guard let app = router.resolve(category: .photoEdit,
                                       explicitAppID: explicitAppID,
                                       settings: settings) else {
            statusLine = "Sir, Photos/Preview/editor app installed nahi mila."
            return statusLine
        }
        let sheet = writeGradeSheet(for: item)
        router.startExportWatch(settings: settings)
        _ = router.open(app: app, files: [item.url])
        statusLine = "\(item.name) \(app.name) me khol diya, sir. Grade sheet: \(sheet?.lastPathComponent ?? "HUD par values hain"). Final edit/export \(app.name) me hoga; main export watch kar raha hoon."
        AuditLog.append("DELEGATION: photo handoff -> \(app.name) file=\(item.name)")
        return statusLine
    }

    func writeGradeSheet(for item: PhotoItem) -> URL? {
        let adj = adjustments
        var lines = ["Jarvis photo grade sheet",
                     "Photo: \(item.name)",
                     "Crop: \(cropPreset.label)"]
        if let referenceStyle {
            lines.append("Reference style: \(referenceStyle.name) — \(referenceStyle.stats.summary)")
        }
        if let preset = selectedPreset {
            lines.append("Preset: \(preset.name)")
        }
        lines += [
            String(format: "Exposure EV: %+.2f", adj.exposureEV),
            String(format: "Contrast: %.2f (1 = neutral)", adj.contrast),
            String(format: "Saturation: %.2f (1 = neutral)", adj.saturation),
            String(format: "Temperature: %+.0f (-100 cool … +100 warm)", adj.temperature),
            String(format: "Tint: %+.0f", adj.tint),
            String(format: "Sharpness: %.2f · Noise reduction: %.2f", adj.sharpness, adj.noiseReduction),
            String(format: "Vignette: %.2f · Grain: %.2f · Fade: %.2f", adj.vignette, adj.grain, adj.fade),
            String(format: "Straighten: %+.1f° · Background blur: %.2f", adj.straightenDegrees, adj.backgroundBlur),
        ]
        if textOverlay.hasText {
            lines.append("Cover text: \(textOverlay.title) \(textOverlay.subtitle)")
        }
        lines.append("Apply in Photos/your editor and export there. Original untouched.")
        let folder = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("JarvisMac/handoffs", isDirectory: true)
            ?? FileManager.default.homeDirectoryForCurrentUser
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let url = folder.appendingPathComponent(
            "photo-grade-\(item.url.deletingPathExtension().lastPathComponent)-\(stamp).txt")
        do {
            try lines.joined(separator: "\n").write(
                to: url, atomically: true, encoding: .utf8)
            return url
        } catch { return nil }
    }

    // MARK: Open in external editors (detected, never assumed)

    /// Editors actually installed: known bundle IDs probed via
    /// NSWorkspace, merged with every app macOS says can open a JPEG.
    /// Photoshop/Lightroom appear only if they are really there.
    static func detectExternalEditors() -> [ExternalPhotoEditor] {
        let known: [(bundleID: String, name: String)] = [
            ("com.apple.Photos", "Photos"),
            ("com.apple.Preview", "Preview"),
            ("com.pixelmatorteam.pixelmator.x", "Pixelmator Pro"),
            ("com.seriflabs.affinityphoto2", "Affinity Photo 2"),
            ("com.seriflabs.affinityphoto", "Affinity Photo"),
            ("com.adobe.Photoshop", "Adobe Photoshop"),
            ("com.adobe.LightroomClassicCC7", "Lightroom Classic"),
            ("com.adobe.lightroomCC", "Lightroom"),
            ("org.gimp.gimp-2.10", "GIMP"),
        ]
        var editors: [ExternalPhotoEditor] = []
        var seenPaths = Set<String>()
        for entry in known {
            if let appURL = NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: entry.bundleID),
               !seenPaths.contains(appURL.path) {
                seenPaths.insert(appURL.path)
                editors.append(ExternalPhotoEditor(id: entry.bundleID,
                                                   name: entry.name,
                                                   bundleID: entry.bundleID,
                                                   appURL: appURL))
            }
        }
        for appURL in NSWorkspace.shared.urlsForApplications(toOpen: .jpeg) {
            guard !seenPaths.contains(appURL.path) else { continue }
            seenPaths.insert(appURL.path)
            let bundleID = Bundle(url: appURL)?.bundleIdentifier
            let name = FileManager.default.displayName(atPath: appURL.path)
                .replacingOccurrences(of: ".app", with: "")
            editors.append(ExternalPhotoEditor(id: bundleID ?? appURL.path,
                                               name: name,
                                               bundleID: bundleID,
                                               appURL: appURL))
        }
        // Photos + Preview first (always present on a Mac), rest A-Z.
        return editors.sorted { a, b in
            let rank: (ExternalPhotoEditor) -> Int = { editor in
                switch editor.bundleID {
                case "com.apple.Photos": return 0
                case "com.apple.Preview": return 1
                default: return 2
                }
            }
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    func refreshDetectedEditors() {
        detectedEditors = Self.detectExternalEditors()
    }

    /// Opens an exported copy in a detected editor. Photos shows its
    /// import sheet for loose files — that is macOS behaviour, noted
    /// honestly in the reply rather than hidden.
    func openExported(_ url: URL, in editor: ExternalPhotoEditor) {
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([url], withApplicationAt: editor.appURL,
                                configuration: configuration) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.statusLine = "\(editor.name) me khul nahi paya, sir: \(error.localizedDescription)"
                } else if editor.bundleID == "com.apple.Photos" {
                    self.statusLine = "Photos me bhej diya, sir — wahan import confirm karna pad sakta hai, macOS aise hi karta hai."
                } else {
                    self.statusLine = "\(url.lastPathComponent) \(editor.name) me khul gaya, sir."
                }
            }
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Rating feedback -> LearningCore

    /// Feeds Jay's verdict into LearningStore's public feedback API (the
    /// same store the edit engine uses) and keeps local preset counts.
    func recordRating(liked: Bool, note: String) {
        let subject = selectedPreset.map { "Photo preset: \($0.name)" }
            ?? referenceStyle.map { "Photo grade (reference: \($0.name))" }
            ?? "Photo Studio grade"
        LearningStore.shared.recordFeedback(
            topic: subject, liked: liked,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        if let preset = selectedPreset,
           let index = presets.firstIndex(where: { $0.id == preset.id }) {
            if liked { presets[index].likedCount += 1 }
            else { presets[index].dislikedCount += 1 }
            saveJSON(presets, to: Self.presetsFile)
        }
        statusLine = liked
            ? "Note kar liya, sir — ye grade pasand hai. Agli baar yahi direction rakhunga."
            : "Note kar liya, sir — ye grade pasand nahi. Sudharunga."
    }

    // MARK: Voice intents

    /// CommandRouter hook: returns the spoken reply when the transcript
    /// is a photo intent, nil otherwise (router keeps routing).
    /// Export by voice uses ~/Pictures/Jarvis Photo Exports — Jay can
    /// always re-export elsewhere from the UI; nothing is overwritten.
    func handleVoiceCommand(_ transcript: String) -> String? {
        guard let intent = PhotoVoiceIntent.match(transcript) else { return nil }
        let reply: String
        switch intent {
        case .editPhoto:
            if let item = selectedItem {
                applyAutoEnhance()
                reply = "Photo Studio khula hai, sir. \(item.name) par auto-enhance laga diya hai — sliders ya reference grade, jo bolenge kar dunga."
            } else {
                reply = "Photo Studio ready hai, sir. Photo drop kijiye ya import kijiye, phir edit shuru karte hain. Original kabhi overwrite nahi hoga."
            }
        case .reelCover:
            if selectedItem == nil {
                cropPreset = .reel9x16
                textOverlay.showSafeZoneGuides = true
                reply = "Reel cover frame set hai, sir — 9:16 aur safe-zone guides on. Pehle photo drop kijiye, phir title type kar dijiye."
            } else {
                setupReelCover()
                reply = statusLine
            }
        case .matchReference:
            if referenceStyle == nil {
                reply = "Sir, reference photo pehle seekhna padega. Jo photo jaisa grade chahiye, use reference me import karke 'Learn reference' dabaiye — phir main waisa grade laga dunga."
            } else if selectedItem == nil {
                reply = "Reference seekha hua hai, sir (\(referenceStyle?.name ?? "")). Apni photo import kijiye, grade laga dunga."
            } else {
                applyColourMatch()
                reply = statusLine
            }
        case .autoEnhance:
            applyAutoEnhance()
            reply = statusLine
        case .backgroundBlur:
            if selectedItem == nil {
                reply = "Pehle photo import kijiye, sir, phir background blur kar dunga."
            } else {
                adjustments.backgroundBlur = max(adjustments.backgroundBlur, 0.7)
                refreshPreview()
                reply = "Background blur laga diya, sir — person segmentation se. Kinare par halka halo aa sakta hai, preview me dekh lijiye."
            }
        case .exportPhoto:
            if selectedItem == nil {
                reply = "Export karne ke liye pehle photo import kijiye, sir."
            } else if SettingsStore.load().allowInJarvisPhotoExport {
                let folder = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Pictures/Jarvis Photo Exports",
                                            isDirectory: true)
                try? FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                if let url = exportSelected(to: folder) {
                    reply = "Fallback export ho gaya, sir: Pictures ke 'Jarvis Photo Exports' me \(url.lastPathComponent). Original untouched hai."
                } else {
                    reply = statusLine
                }
            } else {
                reply = prepareAndOpenInEditor()
            }
        case .ratePhoto(let liked):
            recordRating(liked: liked, note: "")
            reply = statusLine
        }
        statusLine = reply
        return reply
    }

    // MARK: Small helpers (mirrors EditEngine's clamp/rgbToHSV)

    static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(max(value, lower), upper)
    }

    static func rgbToHSV(r: Double, g: Double, b: Double)
        -> (h: Double, s: Double, v: Double) {
        let maxV = max(r, g, b)
        let minV = min(r, g, b)
        let delta = maxV - minV
        var hue = 0.0
        if delta > 0 {
            if maxV == r {
                hue = (g - b) / delta
                if hue < 0 { hue += 6 }
            } else if maxV == g {
                hue = (b - r) / delta + 2
            } else {
                hue = (r - g) / delta + 4
            }
            hue /= 6
        }
        let saturation = maxV > 0 ? delta / maxV : 0
        return (hue, saturation, maxV)
    }
}

// MARK: - Photo Studio view
//
// Dark holographic HUD styling, matching HUDView/EditStudioView and the
// active ThemeMode (Jarvis cyan / Ultron red). Original styling only.

struct PhotoStudioView: View {
    @ObservedObject var engine: PhotoStudioEngine
    let theme: ThemeMode

    init(engine: PhotoStudioEngine, theme: ThemeMode = .jarvis) {
        self._engine = ObservedObject(wrappedValue: engine)
        self.theme = theme
    }

    private enum ImporterMode { case photos, reference }
    @State private var importerMode: ImporterMode = .photos
    @State private var showImporter = false
    @State private var isDropTargeted = false
    @State private var presetName: String = ""
    @State private var referenceName: String = ""
    @State private var ratingNote: String = ""
    @State private var showFaceBoxes = true

    private var primary: Color { theme.primary }
    private var background: Color { theme.background }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                statusBar
                importSection
                previewSection
                quickActionsSection
                referenceSection
                adjustmentsSection
                cropAndCoverSection
                presetsSection
                exportSection
                honestLimitsSection
            }
            .padding(18)
        }
        .background(background)
        .foregroundStyle(.white)
        .frame(minWidth: 560, minHeight: 640)
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.image],
                      allowsMultipleSelection: importerMode == .photos) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            switch importerMode {
            case .photos:
                engine.importPhotos(urls)
            case .reference:
                if let url = urls.first {
                    engine.learnReference(url: url, name: referenceName)
                    referenceName = ""
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .onChange(of: engine.adjustments) { _, _ in engine.refreshPreview() }
        .onChange(of: engine.cropPreset) { _, _ in engine.refreshPreview() }
        .onChange(of: engine.textOverlay) { _, _ in engine.refreshPreview() }
    }

    // MARK: Header / status

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("PHOTO STUDIO")
                .font(.system(size: 22, weight: .bold, design: .monospaced))
                .foregroundStyle(primary)
            Text("Reference jaisa grade, reel cover, batch presets — sab local, sab free. Originals kabhi overwrite nahi hote; export hamesha nayi copy banti hai.")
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
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(10)
        .background(primary.opacity(0.08))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(primary.opacity(0.45), lineWidth: 1))
        .cornerRadius(8)
    }

    // MARK: 1 · Import

    private var importSection: some View {
        section("1 · PHOTOS (single ya batch)") {
            HStack(spacing: 10) {
                hudButton("Import photos…") {
                    importerMode = .photos
                    showImporter = true
                }
                Text(engine.items.isEmpty
                     ? "Koi photo nahi — yahan kahin bhi drag & drop kar dijiye."
                     : "\(engine.items.count) photo(s) studio me hain. Thumbnail par click = select.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
            }
            .padding(10)
            .background(isDropTargeted ? primary.opacity(0.16) : Color.white.opacity(0.03))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(primary.opacity(isDropTargeted ? 0.9 : 0.30),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .cornerRadius(8)

            if !engine.items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(engine.items) { item in
                            thumbnailCell(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if let item = engine.selectedItem, let stats = item.stats {
                reportLine("Selected", "\(item.name) · \(stats.summary)")
            }
        }
    }

    private func thumbnailCell(_ item: PhotoItem) -> some View {
        let isSelected = engine.selectedItem?.id == item.id
        return VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let thumb = item.thumbnail {
                        Image(nsImage: thumb)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "photo")
                            .foregroundStyle(primary)
                    }
                }
                .frame(width: 84, height: 84)
                .clipped()
                .cornerRadius(8)
                Button {
                    engine.removeItem(id: item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.85))
                        .background(Circle().fill(Color.black.opacity(0.55)))
                }
                .buttonStyle(.plain)
                .help("Studio se hatao (original file safe rahegi)")
                .padding(3)
            }
            Text(item.name)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(isSelected ? primary : .white.opacity(0.65))
                .lineLimit(1)
                .frame(width: 84)
        }
        .padding(5)
        .background(isSelected ? primary.opacity(0.14) : Color.white.opacity(0.03))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .stroke(isSelected ? primary : primary.opacity(0.25), lineWidth: 1))
        .cornerRadius(10)
        .onTapGesture { engine.select(id: item.id) }
    }

    // MARK: 2 · Preview (before/after + safe zones)

    private var previewSection: some View {
        section("2 · PREVIEW — before / after") {
            if let edited = engine.previewImage {
                GeometryReader { geo in
                    let rect = displayedRect(container: geo.size,
                                             imageSize: edited.size)
                    ZStack(alignment: .topLeading) {
                        Image(nsImage: edited)
                            .resizable()
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                        if let original = engine.originalPreviewImage {
                            Image(nsImage: original)
                                .resizable()
                                .frame(width: rect.width, height: rect.height)
                                .offset(x: rect.minX, y: rect.minY)
                                .mask(alignment: .leading) {
                                    Rectangle()
                                        .frame(width: rect.width * engine.comparisonFraction)
                                }
                        }
                        Rectangle()
                            .fill(primary)
                            .frame(width: 2, height: rect.height)
                            .offset(x: rect.minX + rect.width * engine.comparisonFraction - 1,
                                    y: rect.minY)
                        Text("BEFORE")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(Color.black.opacity(0.55))
                            .cornerRadius(4)
                            .offset(x: rect.minX + 8, y: rect.minY + 8)
                        Text("AFTER")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(primary)
                            .padding(4)
                            .background(Color.black.opacity(0.55))
                            .cornerRadius(4)
                            .offset(x: rect.maxX - 58, y: rect.minY + 8)
                        if engine.textOverlay.showSafeZoneGuides {
                            safeZoneOverlay(in: rect)
                        }
                        if showFaceBoxes, engine.cropPreset == .original {
                            faceBoxOverlay(in: rect)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height,
                           alignment: .topLeading)
                }
                .frame(height: 440)
                .background(Color.black.opacity(0.35))
                .cornerRadius(10)

                HStack(spacing: 10) {
                    Text("Before")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.7))
                    Slider(value: $engine.comparisonFraction, in: 0...1)
                        .tint(primary)
                    Text("After")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(primary)
                }
                HStack(spacing: 14) {
                    Toggle("Safe-zone guides (preview only, export me nahi)",
                           isOn: $engine.textOverlay.showSafeZoneGuides)
                    Toggle("Face boxes (original crop par)", isOn: $showFaceBoxes)
                    Spacer()
                }
                .font(.system(size: 11))
                .toggleStyle(.checkbox)
            } else {
                Text("Photo import karte hi preview yahan aayega, sir. Reel cover ke liye 9:16 crop + safe-zone guides milenge.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
    }

    /// Letterboxed rect the image actually occupies inside the container.
    private func displayedRect(container: CGSize, imageSize: NSSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / imageSize.width,
                        container.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale,
                          height: imageSize.height * scale)
        return CGRect(x: (container.width - size.width) / 2,
                      y: (container.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    /// Instagram reel UI danger areas: top bar, bottom caption/CTA zone,
    /// right action rail. Title/face inna areas me mat rakho.
    private func safeZoneOverlay(in rect: CGRect) -> some View {
        let danger = Color(red: 1.0, green: 0.45, blue: 0.1)
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(danger.opacity(0.16))
                .frame(width: rect.width, height: rect.height * 0.12)
                .offset(x: rect.minX, y: rect.minY)
            Rectangle()
                .fill(danger.opacity(0.16))
                .frame(width: rect.width, height: rect.height * 0.22)
                .offset(x: rect.minX, y: rect.minY + rect.height * 0.78)
            Rectangle()
                .fill(danger.opacity(0.16))
                .frame(width: rect.width * 0.14, height: rect.height * 0.42)
                .offset(x: rect.minX + rect.width * 0.86,
                        y: rect.minY + rect.height * 0.40)
            Rectangle()
                .stroke(primary.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                .frame(width: rect.width * 0.86, height: rect.height * 0.64)
                .offset(x: rect.minX + rect.width * 0.04,
                        y: rect.minY + rect.height * 0.13)
            Text("SAFE ZONE — title/face iske andar")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(danger)
                .offset(x: rect.minX + rect.width * 0.05,
                        y: rect.minY + rect.height * 0.125)
        }
    }

    private func faceBoxOverlay(in rect: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(engine.faceBoxes.enumerated()), id: \.offset) { _, box in
                Rectangle()
                    .stroke(primary, lineWidth: 1.5)
                    .frame(width: box.width * rect.width,
                           height: box.height * rect.height)
                    .offset(x: rect.minX + box.minX * rect.width,
                            y: rect.minY + box.minY * rect.height)
            }
        }
    }

    // MARK: 3 · Quick actions

    private var quickActionsSection: some View {
        section("3 · QUICK GRADE") {
            HStack(spacing: 10) {
                hudButton("Auto-enhance") { engine.applyAutoEnhance() }
                hudButton("Reference jaisa grade") { engine.applyColourMatch() }
                    .disabled(engine.referenceStyle == nil)
                hudButton("Reel cover setup") { engine.setupReelCover() }
                hudButton("Reset grade") { engine.resetAdjustments() }
                Spacer()
            }
            .disabled(engine.selectedItem == nil)
            Text("Bol kar bhi hoga, sir: “photo edit karo”, “reel cover banao”, “is photo jaisa grade lagao”.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.6))
        }
    }

    // MARK: 4 · Reference style

    private var referenceSection: some View {
        section("4 · REFERENCE PHOTO (style seekho, pixels copy nahi)") {
            HStack(spacing: 10) {
                TextField("Style name (e.g. Warm dost-bhabhi grade)", text: $referenceName)
                    .textFieldStyle(.roundedBorder)
                hudButton("Pick reference…") {
                    importerMode = .reference
                    showImporter = true
                }
                hudButton("Selected ko reference banao") {
                    engine.learnReferenceFromSelected(name: referenceName)
                    referenceName = ""
                }
                .disabled(engine.selectedItem == nil)
            }
            if let reference = engine.referenceStyle {
                reportLine("Reference", "\(reference.name) · \(reference.sourceFileName)")
                reportLine("Colour", reference.stats.summary)
            } else {
                Text("Abhi koi reference nahi seekha, sir. Ek achhi graded photo dijiye — warmth, saturation, contrast, fade, grain aur aspect note kar lunga.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(engine.referenceStyles) { style in
                Button {
                    engine.useReferenceStyle(style)
                } label: {
                    HStack {
                        Text(style.name)
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text(style.stats.summary)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                    .padding(7)
                    .background(engine.referenceStyle?.id == style.id
                                ? primary.opacity(0.16) : Color.white.opacity(0.04))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .stroke(engine.referenceStyle?.id == style.id
                                ? primary : primary.opacity(0.25), lineWidth: 1))
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 5 · Sliders

    private var adjustmentsSection: some View {
        section("5 · ADJUSTMENTS") {
            Toggle("Auto-enhance (CoreImage auto-adjustment) sliders ke neeche",
                   isOn: $engine.adjustments.autoEnhance)
                .font(.system(size: 12))
                .toggleStyle(.checkbox)
            sliderRow("Exposure", value: $engine.adjustments.exposureEV,
                      range: -2...2, format: "%+.2f EV")
            sliderRow("Contrast", value: $engine.adjustments.contrast,
                      range: 0.5...1.5, format: "%.2f")
            sliderRow("Saturation", value: $engine.adjustments.saturation,
                      range: 0...2, format: "%.2f")
            sliderRow("Temperature (warm +)", value: $engine.adjustments.temperature,
                      range: -100...100, format: "%+.0f")
            sliderRow("Tint (magenta +)", value: $engine.adjustments.tint,
                      range: -100...100, format: "%+.0f")
            sliderRow("Sharpness", value: $engine.adjustments.sharpness,
                      range: 0...1, format: "%.2f")
            sliderRow("Noise reduction", value: $engine.adjustments.noiseReduction,
                      range: 0...1, format: "%.2f")
            sliderRow("Vignette", value: $engine.adjustments.vignette,
                      range: 0...1, format: "%.2f")
            sliderRow("Grain (synthetic)", value: $engine.adjustments.grain,
                      range: 0...1, format: "%.2f")
            sliderRow("Fade (lifted blacks)", value: $engine.adjustments.fade,
                      range: 0...1, format: "%.2f")
            sliderRow("Straighten", value: $engine.adjustments.straightenDegrees,
                      range: -15...15, format: "%+.1f°")
            sliderRow("Background blur (person segmentation)",
                      value: $engine.adjustments.backgroundBlur,
                      range: 0...1, format: "%.2f")
            Text("Background blur asli hai, sir: Vision person segmentation se person sharp, background blurred. Person na mile to photo unchanged rahegi aur main bol dunga — fake blur nahi.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(engine.selectedItem == nil)
    }

    private func sliderRow(_ label: String, value: Binding<Double>,
                           range: ClosedRange<Double>, format: String) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 230, alignment: .leading)
            Slider(value: value, in: range)
                .tint(primary)
            Text(String(format: format, value.wrappedValue))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(primary)
                .frame(width: 70, alignment: .trailing)
        }
    }

    // MARK: 6 · Crop + reel-cover text

    private var cropAndCoverSection: some View {
        section("6 · CROP & REEL-COVER TEXT") {
            HStack(spacing: 8) {
                ForEach(PhotoCropPreset.allCases) { preset in
                    Button {
                        engine.cropPreset = preset
                        if preset != .original { engine.detectFaces() }
                    } label: {
                        Text(preset.label)
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(engine.cropPreset == preset
                                        ? primary.opacity(0.22) : Color.white.opacity(0.05))
                            .overlay(RoundedRectangle(cornerRadius: 7)
                                .stroke(engine.cropPreset == preset
                                        ? primary : primary.opacity(0.35), lineWidth: 1))
                            .cornerRadius(7)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                hudButton("Faces detect karo") {
                    engine.detectFaces()
                    engine.refreshPreview()
                }
            }
            Text(engine.faceBoxes.isEmpty
                 ? "Face-aware crop: chehra mile to crop use frame me rakhta hai (headroom ke saath), warna centre crop. Sirf face rectangle — pehchan kabhi nahi."
                 : "\(engine.faceBoxes.count) face mila, sir — crop chehre ko safe rakhega.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)

            TextField("Cover title (e.g. SALLO BATAKE TOH JAYA KARO)", text: $engine.textOverlay.title)
                .textFieldStyle(.roundedBorder)
            TextField("Subtitle (optional, e.g. Part 3)", text: $engine.textOverlay.subtitle)
                .textFieldStyle(.roundedBorder)
            sliderRow("Title size", value: $engine.textOverlay.fontSizeFraction,
                      range: 0.03...0.20, format: "%.3f")
            HStack(spacing: 12) {
                Picker("Position", selection: $engine.textOverlay.position) {
                    ForEach(PhotoTextPosition.allCases) { position in
                        Text(position.label).tag(position)
                    }
                }
                .frame(width: 220)
                Picker("Colour", selection: $engine.textOverlay.colour) {
                    ForEach(PhotoTextColour.allCases) { colour in
                        Text(colour.label).tag(colour)
                    }
                }
                .frame(width: 180)
                Toggle("Background box", isOn: $engine.textOverlay.backgroundBox)
                    .toggleStyle(.checkbox)
                Spacer()
            }
            .font(.system(size: 12))
            Text("Title export me burn hota hai; safe-zone guides sirf preview me hain. Bottom position caption zone se takra sakti hai — guides dekh kar chuniye, sir.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(engine.selectedItem == nil)
    }

    // MARK: 7 · Presets, batch, rating

    private var presetsSection: some View {
        section("7 · PRESETS, BATCH & RATING") {
            HStack(spacing: 10) {
                TextField("Preset name (e.g. Jay warm reel grade)", text: $presetName)
                    .textFieldStyle(.roundedBorder)
                hudButton("Save preset") {
                    if engine.savePreset(name: presetName) != nil { presetName = "" }
                }
                .disabled(engine.selectedItem == nil)
            }
            if engine.presets.isEmpty {
                Text("Koi preset nahi, sir. Grade bana kar save kijiye — Application Support/JarvisMac/photo-presets.json me rahega.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.7))
            }
            ForEach(engine.presets) { preset in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(preset.name)
                            .font(.system(size: 13, weight: .semibold))
                        Text("\(preset.crop.label)\(preset.referenceName.map { " · ref: \($0)" } ?? "") · 👍 \(preset.likedCount) 👎 \(preset.dislikedCount)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    Spacer()
                    hudButton("Apply") { engine.applyPreset(preset) }
                    hudButton("Batch apply (\(engine.items.count))") {
                        engine.batchApplyPreset(preset)
                    }
                    .disabled(engine.items.isEmpty)
                    Button {
                        engine.deletePreset(preset)
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                    .help("Preset delete karo")
                }
                .padding(8)
                .background(engine.selectedPresetID == preset.id
                            ? primary.opacity(0.14) : Color.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 7)
                    .stroke(engine.selectedPresetID == preset.id
                            ? primary : primary.opacity(0.25), lineWidth: 1))
                .cornerRadius(7)
            }
            HStack(spacing: 10) {
                hudButton("Batch colour-match sab par") { engine.batchColourMatch() }
                    .disabled(engine.items.isEmpty || engine.referenceStyle == nil)
                Text("Har photo apne stats se reference ki taraf match hoti hai — ek frozen grade sab par chipkana nahi padta.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            Divider().overlay(primary.opacity(0.25))
            TextField("Rating note — e.g. 'zyada warm', 'grain kam karo', 'perfect hai'", text: $ratingNote)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 10) {
                hudButton("Liked it") {
                    engine.recordRating(liked: true, note: ratingNote)
                    ratingNote = ""
                }
                hudButton("Not for me") {
                    engine.recordRating(liked: false, note: ratingNote)
                    ratingNote = ""
                }
                Text("Rating LearningCore me jati hai, sir — wahi memory jo edit style seekhti hai.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
            }
        }
    }

    // MARK: 8 · Export + open elsewhere

    private var exportSection: some View {
        section("8 · PREPARE & OPEN IN PHOTOS / EDITOR") {
            let photoSettings = SettingsStore.load()
            let editorName = AppDelegationRouter.shared.preferredLabel(
                category: .photoEdit, settings: photoSettings)
            HStack(spacing: 12) {
                hudButton("Prepare & open in \(editorName)") {
                    _ = engine.prepareAndOpenInEditor()
                }
                .disabled(engine.selectedItem == nil)
                hudButton("Photos me kholo") {
                    _ = engine.prepareAndOpenInEditor(explicitAppID: "photos")
                }
                .disabled(engine.selectedItem == nil)
                Spacer()
            }
            Text("Final edit/export \(editorName) me hoga, sir. Jarvis style/preset aur grade sheet taiyaar karke photo wahi kholega, export folder watch karega.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)
            if photoSettings.allowInJarvisPhotoExport {
            HStack(spacing: 12) {
                Picker("Fallback format", selection: $engine.exportFormat) {
                    ForEach(PhotoExportFormat.allCases) { format in
                        Text(format.label).tag(format)
                    }
                }
                .frame(width: 190)
                hudButton("Fallback: export selected in Jarvis…") {
                    if let folder = pickFolder(title: "Export folder chuniye (copy banegi, original safe)") {
                        engine.exportSelected(to: folder)
                    }
                }
                .disabled(engine.selectedItem == nil)
                hudButton("Fallback: export all (\(engine.items.count))…") {
                    if let folder = pickFolder(title: "Batch export folder chuniye") {
                        engine.exportAll(to: folder)
                    }
                }
                .disabled(engine.items.isEmpty)
                Spacer()
            }
            }
            Text("File name: photo-jarvis-YYYYMMDD-HHMMSS.\(engine.exportFormat.fileExtension) — naam takraye to -2, -3 lagta hai. Overwrite kabhi nahi, sir. Cover text batch me sirf selected photo par lagta hai.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)

            ForEach(engine.lastExports, id: \.path) { url in
                HStack(spacing: 8) {
                    Image(systemName: "photo.fill")
                        .foregroundStyle(primary)
                    Text(url.lastPathComponent)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                    Spacer()
                    Menu("Open in…") {
                        ForEach(engine.detectedEditors) { editor in
                            Button(editor.name) {
                                engine.openExported(url, in: editor)
                            }
                        }
                    }
                    .frame(width: 130)
                    hudButton("Finder") { engine.revealInFinder(url) }
                }
            }
            HStack(spacing: 10) {
                Text(engine.detectedEditors.isEmpty
                     ? "Koi external editor detect nahi hua, sir."
                     : "Detected editors: \(engine.detectedEditors.map(\.name).joined(separator: ", "))")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                hudButton("Editors refresh") { engine.refreshDetectedEditors() }
            }
            Text("Sirf wahi apps dikhte hain jo Mac par sach me installed hain (bundle ID + JPEG handlers se detect). Photoshop/Lightroom honge to dikhenge, nahi honge to jhooth nahi bolunga. Photos loose file par import sheet dikha sakta hai.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 9 · Honest limits

    private var honestLimitsSection: some View {
        section("9 · SACH BATAUN, SIR (honest limits)") {
            limitLine("Generative inpainting / object removal / sky replacement: NAHI hai. Local free model is app me nahi hai, to main pretend bhi nahi karunga.")
            limitLine("Background blur: hai — Vision person segmentation compositing se. Hair/glasses ke kinare halo aa sakta hai; person na mile to blur nahi lagta.")
            limitLine("Colour match statistical hai: sampled colour moments se grade approximation, reference ka exact LUT clone nahi. Reference ke pixels kabhi copy nahi hote.")
            limitLine("Fade/grain numbers estimate hain (downscaled sample se); busy texture grain estimate badha sakti hai.")
            limitLine("Face-aware crop sirf face rectangle use karta hai — pehchan, naam, kuch store nahi hota.")
            limitLine("HEIC export Mac ke encoder par nirbhar hai; fail ho to main bol dunga, chupke se format nahi badlunga.")
        }
    }

    private func limitLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(Color(red: 1.0, green: 0.8, blue: 0.25))
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
    }

    // MARK: View helpers (mirrors EditStudioView)

    @ViewBuilder
    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(primary)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.03))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(primary.opacity(0.30), lineWidth: 1))
        .cornerRadius(10)
    }

    private func hudButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(primary.opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(primary.opacity(0.65), lineWidth: 1))
                .cornerRadius(7)
        }
        .buttonStyle(.plain)
    }

    private func reportLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(primary)
                .frame(width: 78, alignment: .leading)
            Text(value)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
    }

    private func pickFolder(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !fileProviders.isEmpty else { return false }
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for provider in fileProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier,
                              options: nil) { item, _ in
                defer { group.leave() }
                let url: URL?
                if let itemURL = item as? URL {
                    url = itemURL
                } else if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = nil
                }
                if let url {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
            }
        }
        let engine = engine
        group.notify(queue: .main) {
            if !urls.isEmpty {
                Task { @MainActor in engine.importPhotos(urls) }
            }
        }
        return true
    }
}
