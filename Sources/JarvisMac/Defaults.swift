// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation

// MARK: - JarvisDefaults (v0.5.0 built-in defaults)
//
// First-launch seed so Edit Studio, Photo Studio and Creative Studio are
// useful before Jay teaches Jarvis anything from a reference.
//
// INTEGRATOR API:
//   JarvisDefaults.seedIfNeeded() -> SeedReport
//     Call once at launch, ideally before the studios are first opened.
//     Idempotent and versioned (UserDefaults "JarvisDefaults.seededVersion"):
//     a second call at the same version is a no-op, and defaults Jay deletes
//     are NOT resurrected until the seed version rises. Merging is by name,
//     so Jay's own profiles/presets are never overwritten.
//   JarvisDefaults.editProfiles        -> [EditStyleProfile]  (4 built-ins)
//   JarvisDefaults.photoPresets        -> [PhotoPreset]       (4 built-ins)
//   JarvisDefaults.sfxCategories       -> [SFXCategory]       (starter list)
//   JarvisDefaults.creativeLibrary     -> CreativeIngredientLibrary
//   JarvisDefaults.workflowTemplates   -> [WorkflowTemplate]  (shoot/post day)
//   JarvisDefaults.rememberedIntensity -> CreativeStyleIntensity (get/set;
//     same UserDefaults key CreativeStudio already persists, default .mild)
//
// Where seeding lands:
//   * Edit profiles  -> EditEngine.shared.profiles + edit-profiles/profiles.json
//   * Photo presets  -> PhotoStudioEngine.shared.presets + photo-presets.json
//   * SFX categories -> folders under EditEngine.defaultSFXDirectory with a
//     README.txt starter list (no audio is fabricated; Jay drops his own
//     files in, named with the category keyword so EditEngine finds them)
//   * Creative library + workflow templates -> JSON under
//     Application Support/JarvisMac/defaults/ (also readable statically)
//   * Style intensity -> seeded to .mild only if Jay never chose one.
//   * Settings.lastEditProfileName -> dost-family profile, only if empty.
//
// All built-ins are original parameter sets tuned for Jay's formats —
// nothing is copied from any reference video or photo.

struct SFXCategory: Identifiable, Codable, Equatable {
    var id: String { folderName }
    let name: String
    let folderName: String
    /// Filename keywords EditEngine's SFX suggestion matches on.
    let keywords: [String]
    let useWhen: String
    /// Sounds worth hunting/recording first. Names only — no audio ships.
    let starterSounds: [String]
}

struct CreativeIngredient: Identifiable, Codable, Equatable {
    var id: String { "\(category):\(name)" }
    let category: String    // character | world | format | hook | location | prop
    let name: String
    let detail: String
}

struct CreativeIngredientLibrary: Codable, Equatable {
    var characters: [CreativeIngredient]
    var worlds: [CreativeIngredient]
    var formats: [CreativeIngredient]
    var hooks: [CreativeIngredient]
    var locations: [CreativeIngredient]
    var props: [CreativeIngredient]
    var all: [CreativeIngredient] {
        characters + worlds + formats + hooks + locations + props
    }
}

struct WorkflowTemplateStep: Codable, Equatable {
    let title: String
    let minutes: Int
    let detail: String
}

struct WorkflowTemplate: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let purpose: String
    let steps: [WorkflowTemplateStep]
    var totalMinutes: Int { steps.reduce(0) { $0 + $1.minutes } }
}

struct JarvisDefaultsSeedReport: Equatable {
    var didSeed: Bool = false
    var editProfilesAdded: Int = 0
    var photoPresetsAdded: Int = 0
    var sfxFoldersCreated: Int = 0
    var summary: String {
        didSeed
            ? "Defaults seeded: \(editProfilesAdded) edit profiles, "
                + "\(photoPresetsAdded) photo presets, "
                + "\(sfxFoldersCreated) SFX folders."
            : "Defaults already seeded (no-op)."
    }
}

@MainActor
enum JarvisDefaults {
    static let currentSeedVersion = 1
    private static let versionKey = "JarvisDefaults.seededVersion"
    /// Same key CreativeStudioEngine persists its intensity dial under.
    private static let intensityKey = "CreativeStudio.intensity.v1"
    /// Fixed creation date so seeded JSON is deterministic across installs.
    private static let seedDate = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 UTC

    // MARK: Style intensity (remembered default)

    static var rememberedIntensity: CreativeStyleIntensity {
        get {
            if let raw = UserDefaults.standard.string(forKey: intensityKey),
               let saved = CreativeStyleIntensity(rawValue: raw) {
                return saved
            }
            return .mild
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: intensityKey)
        }
    }

    // MARK: Edit style profiles (real EditStyleProfile values)

    static var editProfiles: [EditStyleProfile] {
        [
            profile(
                id: "D0000000-0000-4000-8000-000000000001",
                name: "Dost-Family Skit — Fast Cut",
                duration: 75, shotCount: 34,
                shotLengths: [1.2, 1.8, 2.4, 1.5, 2.0, 2.8, 1.6, 2.2, 3.0, 1.4],
                loudness: -14, peak: -1.5,
                caption: CaptionStyle(present: true, position: "bottom",
                                      approxSizeClass: "large",
                                      colourHex: "#FFFFFF",
                                      hasBackgroundBox: true,
                                      wordsPerCaption: 3),
                colour: ColourStats(meanHue: 0.08, meanSaturation: 0.42,
                                    meanBrightness: 0.55, contrast: 0.55,
                                    warmth: 0.25),
                trim: 0.85, grade: 0.6,
                notes: [
                    "Hook frame pehle 1.5s me: phasne wala moment, phir context.",
                    "Reaction cut har punchline par; dead air 0.3s se zyada nahi.",
                    "SFX: pop slap/reaction par, whoosh entry-exit par.",
                    "Ending callback + Part 2 follow prompt, last 3s."
                ]),
            profile(
                id: "D0000000-0000-4000-8000-000000000002",
                name: "Marvel Rant — Talking Head",
                duration: 60, shotCount: 16,
                shotLengths: [3.5, 2.8, 4.2, 3.0, 2.5, 5.0, 3.2, 2.2],
                loudness: -13, peak: -1.0,
                caption: CaptionStyle(present: true, position: "middle",
                                      approxSizeClass: "large",
                                      colourHex: "#33D9FF",
                                      hasBackgroundBox: false,
                                      wordsPerCaption: 4),
                colour: ColourStats(meanHue: 0.55, meanSaturation: 0.38,
                                    meanBrightness: 0.48, contrast: 0.62,
                                    warmth: -0.20),
                trim: 0.7, grade: 0.75,
                notes: [
                    "Punch-in zoom har naye point par (110% -> 125%).",
                    "Title card opening frame par, subtitles optional.",
                    "Search packaging: title me character + sawaal (Thor/Loki/Thanos).",
                    "Rant crescendo: cuts tez hote jayein, final line hold."
                ]),
            profile(
                id: "D0000000-0000-4000-8000-000000000003",
                name: "Wholesome — Soft Hold",
                duration: 70, shotCount: 14,
                shotLengths: [4.5, 5.0, 3.8, 6.0, 4.2, 5.5, 3.5],
                loudness: -16, peak: -2.0,
                caption: CaptionStyle(present: true, position: "bottom",
                                      approxSizeClass: "medium",
                                      colourHex: "#FFF3D6",
                                      hasBackgroundBox: true,
                                      wordsPerCaption: 5),
                colour: ColourStats(meanHue: 0.09, meanSaturation: 0.34,
                                    meanBrightness: 0.58, contrast: 0.42,
                                    warmth: 0.45),
                trim: 0.35, grade: 0.5,
                notes: [
                    "Lambi saans: smile/laugh beat ko katna mat, wahi share hota hai.",
                    "Halki warm grade, skin tones natural.",
                    "SFX minimal: soft ding emotional beat par hi.",
                    "Ending 2s hold — heartwarming payoff ko land hone do."
                ]),
            profile(
                id: "D0000000-0000-4000-8000-000000000004",
                name: "Trending Reel — Retention Pacing",
                duration: 45, shotCount: 30,
                shotLengths: [0.9, 1.2, 1.5, 1.0, 1.8, 1.3, 2.0, 0.8],
                loudness: -12, peak: -1.0,
                caption: CaptionStyle(present: true, position: "middle",
                                      approxSizeClass: "large",
                                      colourHex: "#FFFFFF",
                                      hasBackgroundBox: true,
                                      wordsPerCaption: 2),
                colour: ColourStats(meanHue: 0.07, meanSaturation: 0.50,
                                    meanBrightness: 0.56, contrast: 0.60,
                                    warmth: 0.15),
                trim: 0.95, grade: 0.7,
                notes: [
                    "Pattern interrupt har 3-4s: zoom, angle, SFX ya text pop.",
                    "Caption 2 shabd ek baar me, beat par badle.",
                    "Loop-friendly ending: last frame pehle frame se mile.",
                    "Hook text frame 1 par — bina awaaz ke bhi samajh aaye."
                ])
        ]
    }

    private static func profile(
        id: String, name: String, duration: Double, shotCount: Int,
        shotLengths: [Double], loudness: Double, peak: Double,
        caption: CaptionStyle, colour: ColourStats,
        trim: Double, grade: Double, notes: [String]
    ) -> EditStyleProfile {
        let sorted = shotLengths.sorted()
        let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        // Transient (SFX punch) points spread across the reference duration.
        let transients = stride(from: 4.0, to: duration, by: 9.0).map { $0 }
        return EditStyleProfile(
            id: UUID(uuidString: id) ?? UUID(),
            name: name,
            createdAt: seedDate,
            sourceFileName: "Jarvis built-in default (no reference media)",
            durationSeconds: duration,
            aspectRatio: 0.5625,
            fps: 30,
            shotCount: shotCount,
            averageShotSeconds: duration / Double(max(1, shotCount)),
            medianShotSeconds: median,
            cutsPerMinute: Double(shotCount) / (duration / 60),
            shotLengths: shotLengths,
            integratedLoudnessLUFS: loudness,
            truePeakDB: peak,
            transientTimes: transients,
            captionStyle: caption,
            colour: colour,
            trimTightness: trim,
            gradeStrength: grade,
            notes: notes)
    }

    // MARK: Photo presets (real PhotoPreset values)

    static var photoPresets: [PhotoPreset] {
        [
            preset(id: "D0000000-0000-4000-8000-000000000011",
                   name: "Reel Cover Punch", crop: .reel9x16) { a in
                a.exposureEV = 0.15; a.contrast = 1.18; a.saturation = 1.25
                a.temperature = 8; a.sharpness = 0.55; a.vignette = 0.25
            },
            preset(id: "D0000000-0000-4000-8000-000000000012",
                   name: "Warm Cinematic", crop: .portrait4x5) { a in
                a.exposureEV = -0.05; a.contrast = 1.10; a.saturation = 1.05
                a.temperature = 32; a.tint = 4; a.vignette = 0.45
                a.grain = 0.18; a.fade = 0.12
            },
            preset(id: "D0000000-0000-4000-8000-000000000013",
                   name: "Clean Bright", crop: .portrait4x5) { a in
                a.autoEnhance = true; a.exposureEV = 0.25; a.contrast = 1.04
                a.saturation = 1.08; a.temperature = -4; a.sharpness = 0.30
                a.noiseReduction = 0.20
            },
            preset(id: "D0000000-0000-4000-8000-000000000014",
                   name: "Moody Night", crop: .reel9x16) { a in
                a.exposureEV = -0.30; a.contrast = 1.22; a.saturation = 0.88
                a.temperature = -22; a.tint = 6; a.vignette = 0.65
                a.grain = 0.25; a.fade = 0.08
            }
        ]
    }

    private static func preset(id: String, name: String, crop: PhotoCropPreset,
                               tune: (inout PhotoAdjustments) -> Void) -> PhotoPreset {
        var adjustments = PhotoAdjustments()
        tune(&adjustments)
        return PhotoPreset(id: UUID(uuidString: id) ?? UUID(),
                           name: name,
                           createdAt: seedDate,
                           adjustments: adjustments,
                           crop: crop,
                           referenceStats: nil,
                           referenceName: "Jarvis built-in default",
                           likedCount: 0, dislikedCount: 0)
    }

    // MARK: SFX starter categories

    static var sfxCategories: [SFXCategory] {
        [
            SFXCategory(name: "Whoosh", folderName: "whoosh",
                        keywords: ["whoosh", "swoosh", "swipe"],
                        useWhen: "Entry/exit, camera whip, text pop-in, transition.",
                        starterSounds: ["whoosh-fast", "whoosh-soft", "swipe-text"]),
            SFXCategory(name: "Pop", folderName: "pop",
                        keywords: ["pop", "click", "boop"],
                        useWhen: "Reaction beat, caption word, sticker/emoji land.",
                        starterSounds: ["pop-mouth", "pop-bubble", "click-ui"]),
            SFXCategory(name: "Ding", folderName: "ding",
                        keywords: ["ding", "bell", "sparkle", "chime"],
                        useWhen: "Idea bulb, sahi jawab, wholesome payoff.",
                        starterSounds: ["ding-idea", "bell-soft", "sparkle-magic"]),
            SFXCategory(name: "Hit / Thud", folderName: "hit",
                        keywords: ["hit", "thud", "slap", "bonk", "punch"],
                        useWhen: "Slap, girna, collar pakadna, punchline impact.",
                        starterSounds: ["slap-comedy", "thud-fall", "bonk-cartoon"]),
            SFXCategory(name: "Riser / Tension", folderName: "riser",
                        keywords: ["riser", "tension", "suspense", "drumroll"],
                        useWhen: "Interrogation build-up, sach khulne se pehle.",
                        starterSounds: ["riser-short", "tension-string", "drumroll-reveal"]),
            SFXCategory(name: "Record Scratch", folderName: "scratch",
                        keywords: ["scratch", "rewind", "stop", "freeze"],
                        useWhen: "Freeze frame, 'ruk ruk ruk', flashback shuru.",
                        starterSounds: ["record-scratch", "rewind-fast", "freeze-stop"]),
            SFXCategory(name: "Comedy Sting", folderName: "sting",
                        keywords: ["sting", "fail", "sad-trombone", "vine-boom"],
                        useWhen: "Phas gaya moment, fail, awkward silence ke baad.",
                        starterSounds: ["fail-sting", "awkward-cricket", "boom-deep"]),
            SFXCategory(name: "Ambience", folderName: "ambience",
                        keywords: ["ambience", "room", "street", "rain", "cafe"],
                        useWhen: "Flat/room tone, Ulhasnagar gali, baarish mood.",
                        starterSounds: ["room-tone-flat", "street-india", "rain-soft"])
        ]
    }

    // MARK: Creative ingredient library (Jay's world)

    static var creativeLibrary: CreativeIngredientLibrary {
        func ing(_ category: String, _ name: String, _ detail: String)
            -> CreativeIngredient {
            CreativeIngredient(category: category, name: name, detail: detail)
        }
        return CreativeIngredientLibrary(
            characters: [
                ing("character", "Jay", "Khud: phasne wala dost, narrator energy, Hinglish one-liners."),
                ing("character", "Ankit", "Best friend/roommate; jhooth bolkar Jay ko phasata hai, hero mime gag."),
                ing("character", "Sia", "Bhabhi; shaant interrogator, sab pakad leti hai, collar-grab finale."),
                ing("character", "Papa", "Aggressive desi papa; entry hi dhamaka, cake-delivery type jhooth test hota hai."),
                ing("character", "Mummy", "Emotional blackmail + khana; 'beta khaya?' se scene palat deti hai."),
                ing("character", "Bhai", "Chhota bhai; sibling nok-jhok, secret leak karne wala."),
                ing("character", "Bhabhi", "Ghar ki judge; doston ke jhooth ki post-mortem expert."),
                ing("character", "Thor (voice)", "Solo tripod voice-call gag; homework/madad maangne wala devta."),
                ing("character", "Loki (voice)", "Chalaak uncle energy; wholesome ya sharaarti, dono chalega."),
                ing("character", "UT / Ishika / Jatin / Dimple / Deesha",
                    "Collab cast; har ek ke saath alag chemistry — dating, dance, trip, brand reel.")
            ],
            worlds: [
                ing("world", "Ankit ka flat", "Sofa interrogation, darwaza, seedhiyan — dost-family ka HQ."),
                ing("world", "Jay ka ghar (Ulhasnagar)", "Grandparents, ghar ka khana, mohalla nazar."),
                ing("world", "Mumbai local / station", "Ulhasnagar se Mumbai commute; bheed, late hona, audition daud."),
                ing("world", "Superhero HQ (parody)", "Original HQ set/props; Marvel baatein, koi Marvel asset nahi."),
                ing("world", "Multiverse portal", "Ek darwaza, kai Jay — sequel/Part 2-3 ke liye perfect."),
                ing("world", "Villain lair (comedy)", "Ultron-mode monologue, par ghar ke kaam bhi karne hain."),
                ing("world", "Audition room", "Actor struggle; casting wala, waiting room, 'kal bata denge'."),
                ing("world", "Cafe / dhaba", "Dost ki planning, bill par ladai, waiter witness.")
            ],
            formats: [
                ing("format", "Dost-family skit", "Ek flat, ek jhooth, teesra phas gaya. 60-80s, Part 2 hook."),
                ing("format", "Signs / red-flags list", "Har sign ek chhota scene; aakhir me twist jo sab palat de."),
                ing("format", "Marvel rant", "Talking head, punch-in zooms, search-wala title."),
                ing("format", "Solo tripod call", "Phone call par dusra character sirf awaaz; Ulhasnagar se shootable."),
                ing("format", "Sequel / Part 2-3", "Pichhle part ka callback, hoodie/hickey jaisa latka sawaal."),
                ing("format", "Wholesome uncle", "Dil garam karne wali hasi; share ke liye banaya gaya."),
                ing("format", "Struggle rap", "Dense Hinglish wordplay, Ulhasnagar se Mumbai safar."),
                ing("format", "Movie review (long-form)", "YouTube ke liye; pehle 30s me verdict, phir tod-phod.")
            ],
            hooks: [
                ing("hook", "Darwaze par ghutne", "Pehla frame: maafi maangta dost — kyun, ye baad me."),
                ing("hook", "Sallo, batake toh jaya karo", "Breakout formula: ilzaam pehle, safai baad me."),
                ing("hook", "Phone ulta rakha hai", "Ek suspicious detail, poora scene usi par."),
                ing("hook", "Papa aa gaye", "Entry ki awaaz hi hook hai; sab freeze."),
                ing("hook", "Ye wala sach mat batana", "Kaunsa sach — wahi sawaal retention hai."),
                ing("hook", "Thor ne call kiya", "Naam hi scroll rokta hai; packaging search-friendly.")
            ],
            locations: [
                ing("location", "Ulhasnagar gali/ghar", "Asli texture; solo tripod ke liye ready."),
                ing("location", "Mumbai flat (Ankit/Sia)", "Weekend shoot block; ek din me 2-3 skit."),
                ing("location", "Local train / platform", "Commute comedy, bheed ke reactions."),
                ing("location", "Cafe / villa (brand)", "Brand reel: comedy pehle, product baad me."),
                ing("location", "Chhat / balcony", "Golden hour, rap/wholesome ke liye.")
            ],
            props: [
                ing("prop", "PS5 controller", "Jhooth ka saboot ya bahana — hamesha kahani me kaam kare."),
                ing("prop", "Hoodie", "Latki hui cheez jo Part 3 tak kheenchti hai."),
                ing("prop", "Cake box", "Delivery jhooth ka physical saboot."),
                ing("prop", "Phone (ulta / silent)", "Suspicion ka sabse sasta aur tez prop."),
                ing("prop", "Chai ka cup", "Interrogation ko ghar jaisa banata hai."),
                ing("prop", "Collar", "Finale gag; pakda gaya matlab scene khatm.")
            ])
    }

    // MARK: Workflow templates

    static var workflowTemplates: [WorkflowTemplate] {
        [
            WorkflowTemplate(
                id: "shoot-day", name: "Shoot Day",
                purpose: "Ek din me 2-3 skit shoot karke khatm — Mumbai block ya solo tripod.",
                steps: [
                    WorkflowTemplateStep(title: "Script lock", minutes: 20,
                        detail: "Skeleton approve, dialogues timed (60-80s), continuity check: kaun kya jaanta hai."),
                    WorkflowTemplateStep(title: "Cast + location confirm", minutes: 10,
                        detail: "Ankit/Sia timing, flat khali, props list (hoodie, phone, cake box)."),
                    WorkflowTemplateStep(title: "Setup", minutes: 15,
                        detail: "Tripod 9:16, light, mic test, ek rehearsal take bina record."),
                    WorkflowTemplateStep(title: "Shoot Part-wise", minutes: 90,
                        detail: "Har scene 3 take: safe, bada, ek improv. Hook frame alag se."),
                    WorkflowTemplateStep(title: "Cover + thumbnail shots", minutes: 10,
                        detail: "Reaction close-ups, cover pose, title ke liye khali jagah chhodo."),
                    WorkflowTemplateStep(title: "Backup", minutes: 10,
                        detail: "Takes Mac + ek aur copy; folder naam: date_format_part.")
                ]),
            WorkflowTemplate(
                id: "post-day", name: "Post Day",
                purpose: "Edit se publish tak, 6-9pm window pakad kar; IG + YouTube dono.",
                steps: [
                    WorkflowTemplateStep(title: "Rough cut", minutes: 30,
                        detail: "Dost-family fast-cut profile; dead air kata, reaction cuts lage."),
                    WorkflowTemplateStep(title: "Captions + SFX", minutes: 20,
                        detail: "2-3 shabd caption, pop/whoosh punchline par, loudness -14 LUFS."),
                    WorkflowTemplateStep(title: "Cover + title", minutes: 10,
                        detail: "Reel Cover Punch preset; YouTube title search-wala, IG caption Hinglish."),
                    WorkflowTemplateStep(title: "Simulator check", minutes: 10,
                        detail: "Hook, caption variants, post time 6-9pm; IG + YT dono ka call dekho."),
                    WorkflowTemplateStep(title: "Publish", minutes: 5,
                        detail: "IG reel + YT Short; ek #JayeshBablani hashtag, ek name keyword."),
                    WorkflowTemplateStep(title: "Pinned comment", minutes: 2,
                        detail: "Chhota, koi date/plot reveal nahi: 'Part 3 aa raha hai — follow kar lo.'"),
                    WorkflowTemplateStep(title: "1-hour check", minutes: 5,
                        detail: "Shares/saves dekho, comments ka jawab do; number par ghuro mat.")
                ]),
            WorkflowTemplate(
                id: "solo-tripod", name: "Solo Tripod (Ulhasnagar)",
                purpose: "Akele ghar par, bina cast ke — voice-call ya rant format.",
                steps: [
                    WorkflowTemplateStep(title: "Format chuno", minutes: 10,
                        detail: "Thor/Loki call, Marvel rant, ya wholesome uncle."),
                    WorkflowTemplateStep(title: "Packaging pehle", minutes: 10,
                        detail: "Opening text + YouTube title pehle likho, phir shoot."),
                    WorkflowTemplateStep(title: "Shoot", minutes: 30,
                        detail: "Tripod, khidki ki roshni, har line 2 take."),
                    WorkflowTemplateStep(title: "Edit + post", minutes: 30,
                        detail: "Marvel rant profile, 6-9pm post, IG + YT dono.")
                ])
        ]
    }

    // MARK: Seeding

    @discardableResult
    static func seedIfNeeded() -> JarvisDefaultsSeedReport {
        var report = JarvisDefaultsSeedReport()
        let seededVersion = UserDefaults.standard.integer(forKey: versionKey)
        guard seededVersion < currentSeedVersion else { return report }
        report.didSeed = true

        // Edit profiles: merge by name into the live engine + its JSON file.
        let editEngine = EditEngine.shared
        let existingProfileNames = Set(editEngine.profiles.map { $0.name })
        let newProfiles = editProfiles.filter { !existingProfileNames.contains($0.name) }
        if !newProfiles.isEmpty {
            editEngine.profiles.append(contentsOf: newProfiles)
            writeJSON(editEngine.profiles,
                      to: EditEngine.profilesDirectory
                        .appendingPathComponent("profiles.json"))
            report.editProfilesAdded = newProfiles.count
        }

        // Photo presets: same merge-by-name into engine + JSON file.
        let photoEngine = PhotoStudioEngine.shared
        let existingPresetNames = Set(photoEngine.presets.map { $0.name })
        let newPresets = photoPresets.filter { !existingPresetNames.contains($0.name) }
        if !newPresets.isEmpty {
            photoEngine.presets.append(contentsOf: newPresets)
            writeJSON(photoEngine.presets,
                      to: PhotoStudioEngine.supportDirectory
                        .appendingPathComponent("photo-presets.json"))
            report.photoPresetsAdded = newPresets.count
        }

        // SFX starter folders + README (never overwrites Jay's files).
        report.sfxFoldersCreated = seedSFXFolders()

        // Creative library + workflow templates as JSON for other modules.
        let defaultsDir = EditEngine.supportDirectory
            .appendingPathComponent("defaults", isDirectory: true)
        try? FileManager.default.createDirectory(at: defaultsDir,
                                                 withIntermediateDirectories: true)
        writeJSON(creativeLibrary,
                  to: defaultsDir.appendingPathComponent("creative-library.json"))
        writeJSON(workflowTemplates,
                  to: defaultsDir.appendingPathComponent("workflow-templates.json"))
        writeJSON(sfxCategories,
                  to: defaultsDir.appendingPathComponent("sfx-categories.json"))

        // Remembered intensity: seed .mild only if Jay never chose.
        if UserDefaults.standard.string(forKey: intensityKey) == nil {
            rememberedIntensity = .mild
        }

        // First edit profile ready to pick, only if none was ever chosen.
        var settings = SettingsStore.load()
        if settings.lastEditProfileName.isEmpty, let first = editProfiles.first {
            settings.lastEditProfileName = first.name
            SettingsStore.save(settings)
        }

        UserDefaults.standard.set(currentSeedVersion, forKey: versionKey)
        AuditLog.append("JarvisDefaults seeded v\(currentSeedVersion): \(report.summary)")
        return report
    }

    private static func seedSFXFolders() -> Int {
        var created = 0
        let root = EditEngine.defaultSFXDirectory
        for category in sfxCategories {
            let dir = root.appendingPathComponent(category.folderName,
                                                  isDirectory: true)
            if !FileManager.default.fileExists(atPath: dir.path) {
                try? FileManager.default.createDirectory(
                    at: dir, withIntermediateDirectories: true)
                created += 1
            }
            let readme = dir.appendingPathComponent("README.txt")
            if !FileManager.default.fileExists(atPath: readme.path) {
                let text = """
                \(category.name) — Jarvis SFX starter folder
                Use when: \(category.useWhen)
                Name files with one of these keywords so EditEngine finds them: \
                \(category.keywords.joined(separator: ", "))
                Worth adding first: \(category.starterSounds.joined(separator: ", "))
                Drop your own .wav/.mp3 files here. Jarvis ships no audio.
                """
                try? text.write(to: readme, atomically: true, encoding: .utf8)
            }
        }
        return created
    }

    private static func writeJSON<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
