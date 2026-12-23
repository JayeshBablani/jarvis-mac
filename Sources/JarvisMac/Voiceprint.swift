// Jarvis for Mac
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Proprietary — personal use only. See LICENSE.
// Bundle ID: com.jayeshbablani.jarvis

import Foundation
import Combine
import AVFoundation
import LocalAuthentication

// MARK: - Voice tiers
//
// Jay's rule: Jarvis recognises HIS voice only. Trusted voices may be
// added with limited permissions. Unknown voices are refused.
//
// HONEST STATUS (Phase 0): enrolment below records and stores real voice
// samples, but NO speaker-verification model is wired yet, so Jarvis
// cannot yet tell one voice from another. Until the sherpa-onnx spike
// lands (see SherpaOnnxVerifier), `tier(forName:)` answers from the
// enrolment register by NAME only — it is bookkeeping, not identity
// proof. Interim safeguards for dangerous commands are a spoken
// confirmation phrase plus Touch ID / login-password step-up
// (StepUpAuth). Nothing in this file should be read as claiming voice
// verification works today.

enum VoiceTier: String, Codable {
    case owner     // Jay. May perform safe, moderate and dangerous commands.
    case trusted   // Family / close collaborators Jay enrols. Safe + moderate only.
    case unknown   // Not enrolled. Refused everything.
}

// MARK: - Speaker verification (model integration point)

/// A speaker-verification backend turns a WAV recording into a speaker
/// embedding (a fixed-length vector that captures voice identity), and
/// scores two embeddings for similarity (cosine, roughly -1...1; same
/// speaker scores high, different speakers score low).
protocol SpeakerVerifier {
    /// Returns the speaker embedding for a WAV file, or nil if the
    /// backend is unavailable or the audio cannot be processed.
    func embedding(forWAV url: URL) -> [Float]?
    /// Cosine similarity of two embeddings. 0 when either is empty or
    /// the dimensions do not match.
    func similarity(_ a: [Float], _ b: [Float]) -> Double
}

/// Phase-0 stub for sherpa-onnx speaker verification. It deliberately
/// returns nil from `embedding(forWAV:)` — it does NOT verify voices.
///
/// Exact integration steps to make this real (free / on-device only):
/// 1. Add sherpa-onnx (Apache-2.0, github.com/k2-fsa/sherpa-onnx):
///    download the prebuilt macOS arm64 release (xcframework / static
///    libs: sherpa-onnx-c-api + onnxruntime), vendor it under
///    `Vendor/sherpa-onnx/`, and declare it as a binary/system-library
///    target in Package.swift. No network at runtime.
/// 2. Download a speaker-embedding ONNX model from the sherpa-onnx
///    "speaker-recongition-models" release, e.g.
///    `wespeaker_en_voxceleb_CAM++.onnx` (English VoxCeleb) or a
///    3D-Speaker ECAPA/ERes2Net model. Check the model's own licence,
///    bundle it in Resources/Models/, and load it once with
///    SherpaOnnxSpeakerEmbeddingExtractor (numThreads 2, provider cpu).
/// 3. Decode each enrolment WAV, downmix + resample to 16 kHz mono
///    Float in [-1, 1] (AVAudioConverter), feed it to the extractor
///    stream (acceptWaveform, sampleRate 16000), compute the embedding,
///    L2-normalise it, average the 3 enrolment phrases, renormalise,
///    and store the result in profile.json's `embedding` field.
///    Backfill embeddings from the already-saved enrolment WAVs so Jay
///    does not have to re-enrol; afterwards the raw WAVs can be deleted
///    so only embeddings remain.
/// 4. At command time, embed the command utterance the same way and
///    take cosine similarity against each enrolled profile. Start with
///    a threshold around 0.5–0.6 and TUNE it with Jay's own samples:
///    genuine trials (Jay, different rooms, mic distances, tired/cold)
///    vs impostor trials (family/friends, with their consent, plus
///    TV/media voices). For dangerous commands, bias the threshold
///    toward false-reject (asking Jay to repeat / use Touch ID) over
///    false-accept (obeying the wrong person).
/// 5. Anti-replay: a recording of Jay must not pass. For dangerous
///    commands, prompt a random phrase (words picked per attempt),
///    require the transcript to match that phrase AND the embedding to
///    match Jay, then still require Touch ID. Voice matching is a
///    convenience gate, never the sole lock on dangerous actions.
/// 6. Only when 1–5 pass real tests: replace the nil below, update
///    `VoiceprintManager.modelNotWiredMessage` usage and docs/SECURITY.md,
///    and re-test false-accept / false-reject rates before trusting it.
struct SherpaOnnxVerifier: SpeakerVerifier {
    func embedding(forWAV url: URL) -> [Float]? {
        // Model not wired yet — see integration steps above.
        return nil
    }

    func similarity(_ a: [Float], _ b: [Float]) -> Double {
        // Real cosine similarity; useful as soon as embeddings exist.
        guard !a.isEmpty, a.count == b.count else { return 0 }
        var dot: Double = 0
        var normA: Double = 0
        var normB: Double = 0
        for i in a.indices {
            dot += Double(a[i]) * Double(b[i])
            normA += Double(a[i]) * Double(a[i])
            normB += Double(b[i]) * Double(b[i])
        }
        let denominator = (normA.squareRoot() * normB.squareRoot())
        guard denominator > 0 else { return 0 }
        return dot / denominator
    }
}

// MARK: - Touch ID / password step-up for dangerous commands

/// System authentication for dangerous commands. Jarvis never sees,
/// stores, or types Jay's password: macOS shows its own prompt and
/// reports only success/failure. This is also why Jarvis cannot unlock
/// the Mac before login — it runs inside Jay's logged-in session, and
/// the login window is Apple's, by design.
enum StepUpAuth {
    static func authenticate(reason: String, completion: @escaping (Bool) -> Void) {
        let context = LAContext()
        context.localizedFallbackTitle = "Use Password"
        var error: NSError?

        // Prefer biometrics (Touch ID on the MacBook / Magic Keyboard).
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                   localizedReason: reason) { success, _ in
                if success {
                    DispatchQueue.main.async { completion(true) }
                } else {
                    // Biometrics failed/cancelled: offer the system
                    // password prompt rather than silently refusing.
                    authenticateWithPassword(reason: reason, completion: completion)
                }
            }
            return
        }

        // No biometrics available/enrolled: system password prompt.
        authenticateWithPassword(reason: reason, completion: completion)
    }

    private static func authenticateWithPassword(reason: String,
                                                 completion: @escaping (Bool) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication,
                               localizedReason: reason) { success, _ in
            DispatchQueue.main.async { completion(success) }
        }
    }
}

// MARK: - Enrolment profile (profile.json)

struct VoiceprintProfile: Codable {
    var name: String
    var tier: VoiceTier
    var created: Date
    var sampleFileNames: [String]
    /// Speaker embedding, nil until the sherpa-onnx model is wired.
    var embedding: [Float]?
}

// MARK: - Voiceprint manager

@MainActor
final class VoiceprintManager: ObservableObject {
    /// Exact status wording shown until the verification model is wired.
    static let modelNotWiredMessage =
        "Voiceprint model not yet wired — enrolment samples saved; dangerous commands protected by confirmation + Touch ID."

    @Published var enrolledNames: [String] = []
    @Published var statusText: String = ""
    @Published var isEnrolling: Bool = false

    private weak var state: AppState?
    private let verifier: SpeakerVerifier = SherpaOnnxVerifier()
    private var profiles: [VoiceprintProfile] = []

    /// The three enrolment phrases: short, distinct, and easy to say
    /// naturally. Varied wording gives the future embedding model more
    /// phonetic coverage than repeating one sentence.
    static let enrolmentPhrases = [
        "Jarvis, it's me. Open my workspace and check my day.",
        "Good morning. Show me what needs my attention today.",
        "That's all for now, Jarvis. Lock everything down."
    ]
    static let secondsPerPhrase = 4

    init(state: AppState) {
        self.state = state
        refreshEnrolled()
        if enrolledNames.isEmpty {
            statusText = "No voice enrolled yet — enrol Jay first. " + Self.modelNotWiredMessage
        } else {
            statusText = Self.modelNotWiredMessage
        }
        state.voiceprintStatus = statusText
    }

    // MARK: Storage locations

    /// ~/Library/Application Support/JarvisMac/voiceprints/
    static var voiceprintsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let dir = base
            .appendingPathComponent("JarvisMac", isDirectory: true)
            .appendingPathComponent("voiceprints", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Filesystem-safe folder name for a person's display name.
    static func folderName(for name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let cleaned = name.unicodeScalars
            .map { allowed.contains($0) ? Character($0) : "-" }
        let result = String(cleaned).trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? "unknown" : result
    }

    private func profileDirectory(for name: String) -> URL {
        Self.voiceprintsDirectory.appendingPathComponent(Self.folderName(for: name),
                                                         isDirectory: true)
    }

    // MARK: Register lookups (name-based until the model is wired)

    func isEnrolled(_ name: String) -> Bool {
        profiles.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Tier from the enrolment register. NOTE: until speaker
    /// verification is wired this trusts the supplied name; it does not
    /// prove who is speaking. Dangerous commands must still go through
    /// confirmation + StepUpAuth.
    func tier(forName name: String) -> VoiceTier {
        profiles.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.tier
            ?? .unknown
    }

    /// Command permission matrix: owner may do everything, trusted
    /// voices safe + moderate only, unknown voices nothing.
    static func canPerform(tier: VoiceTier, risk: CommandRisk) -> Bool {
        switch tier {
        case .owner:
            return true
        case .trusted:
            return risk == .safe || risk == .moderate
        case .unknown:
            return false
        }
    }

    /// Voice-match check for a recorded utterance. Returns nil while
    /// the verification model is not wired — callers must treat nil as
    /// "not verified", never as a pass.
    func verify(wavURL: URL, asName name: String) -> Bool? {
        guard let profile = profiles.first(where: {
                  $0.name.caseInsensitiveCompare(name) == .orderedSame }),
              let enrolledEmbedding = profile.embedding,
              let candidate = verifier.embedding(forWAV: wavURL)
        else { return nil }
        return verifier.similarity(candidate, enrolledEmbedding) >= 0.55
    }

    // MARK: Enrolment

    /// Records the 3 enrolment phrases for `name`, one 4-second take at
    /// a time, guiding the speaker through `statusText`. The first
    /// person enrolled becomes the owner; everyone after that is
    /// trusted. Re-enrolling an existing name refreshes their samples
    /// and keeps their tier.
    func enrol(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            setStatus("Enter a name before enrolling a voice.")
            return
        }
        guard !isEnrolling else {
            setStatus("Enrolment already in progress — finish the current phrases first.")
            return
        }
        isEnrolling = true
        Task { @MainActor in
            await self.runEnrolment(name: trimmed)
            self.isEnrolling = false
        }
    }

    private func runEnrolment(name: String) async {
        // Microphone permission first, with an honest refusal message.
        let micGranted = await requestMicrophoneAccess()
        guard micGranted else {
            setStatus("Microphone access denied, so I cannot record enrolment samples. "
                      + "Allow Jarvis under System Settings → Privacy & Security → Microphone, then try again.")
            AuditLog.append("VOICEPRINT: enrolment for \(name) blocked — microphone denied")
            return
        }

        let fm = FileManager.default
        let staging = Self.voiceprintsDirectory
            .appendingPathComponent(".staging-\(Self.folderName(for: name))", isDirectory: true)
        try? fm.removeItem(at: staging)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            setStatus("Could not create the voiceprint folder: \(error.localizedDescription)")
            return
        }

        var sampleFileNames: [String] = []
        for (index, phrase) in Self.enrolmentPhrases.enumerated() {
            let fileName = "phrase\(index + 1).wav"
            let url = staging.appendingPathComponent(fileName)
            let ok = await recordPhrase(to: url,
                                        prompt: "Phrase \(index + 1) of \(Self.enrolmentPhrases.count) — \(name), please say: “\(phrase)”")
            guard ok else {
                try? fm.removeItem(at: staging)
                // statusText already explains the failure.
                AuditLog.append("VOICEPRINT: enrolment for \(name) aborted at phrase \(index + 1)")
                return
            }
            sampleFileNames.append(fileName)
            if index < Self.enrolmentPhrases.count - 1 {
                setStatus("Got it. Next phrase in a moment…")
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }

        // All phrases recorded: move samples into the person's folder
        // and write profile.json (embedding stays nil until the model
        // is wired).
        let destination = profileDirectory(for: name)
        do {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            for fileName in sampleFileNames {
                let target = destination.appendingPathComponent(fileName)
                try? fm.removeItem(at: target)
                try fm.moveItem(at: staging.appendingPathComponent(fileName), to: target)
            }
            try? fm.removeItem(at: staging)

            let existingTier = profiles.first {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
            }?.tier
            let hasOwner = profiles.contains { $0.tier == .owner }
            let tier = existingTier ?? (hasOwner ? .trusted : .owner)

            let profile = VoiceprintProfile(name: name,
                                            tier: tier,
                                            created: Date(),
                                            sampleFileNames: sampleFileNames,
                                            embedding: nil)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(profile)
            try data.write(to: destination.appendingPathComponent("profile.json"),
                           options: .atomic)
        } catch {
            try? fm.removeItem(at: staging)
            setStatus("Recording finished but saving failed: \(error.localizedDescription)")
            return
        }

        refreshEnrolled()
        syncTrustedNamesToSettings()
        setStatus(Self.modelNotWiredMessage)
        state?.addLog(speaker: "SYSTEM",
                      text: "Voice enrolled for \(name) (\(tier(forName: name).rawValue)). \(Self.modelNotWiredMessage)")
        AuditLog.append("VOICEPRINT: enrolled \(name) as \(tier(forName: name).rawValue) — samples saved, model not wired")
    }

    /// Records one fixed-length phrase to a WAV file, counting down in
    /// `statusText`. Returns false (with the reason in statusText) if
    /// the microphone/engine cannot record.
    private func recordPhrase(to url: URL, prompt: String) async -> Bool {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            setStatus("No microphone input available, so enrolment cannot record. "
                      + "Check the input device in System Settings → Sound.")
            return false
        }

        let fileBox = AudioFileBox()
        do {
            // WAV container (from the .wav extension) in the mic's
            // native format; the future verifier resamples to 16 kHz
            // mono when computing embeddings.
            fileBox.file = try AVAudioFile(forWriting: url, settings: format.settings)
        } catch {
            setStatus("Could not open the recording file: \(error.localizedDescription)")
            return false
        }

        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            fileBox.write(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            fileBox.close()
            setStatus("Microphone failed to start: \(error.localizedDescription)")
            return false
        }

        for remaining in stride(from: Self.secondsPerPhrase, through: 1, by: -1) {
            setStatus("\(prompt)  (\(remaining))")
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }

        engine.stop()
        input.removeTap(onBus: 0)
        fileBox.close()

        // A take with no audio written is a failure, not a sample.
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 4096 else {
            setStatus("That take recorded no audio. Check the microphone input and try enrolling again.")
            return false
        }
        return true
    }

    private func requestMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    // MARK: Removal

    /// Removes a person's enrolment. Samples are deleted outright, not
    /// moved to Trash — biometric recordings should not linger in the
    /// Trash after Jay revokes a voice. (Trash-only deletion applies
    /// to Jay's files, not to revoking voiceprint data.)
    func remove(name: String) {
        let dir = profileDirectory(for: name)
        do {
            try FileManager.default.removeItem(at: dir)
        } catch {
            setStatus("Could not remove \(name)'s voiceprint: \(error.localizedDescription)")
            return
        }
        refreshEnrolled()
        syncTrustedNamesToSettings()
        if enrolledNames.isEmpty {
            setStatus("Removed \(name). No voice enrolled now — enrol Jay first. "
                      + Self.modelNotWiredMessage)
        } else {
            setStatus("Removed \(name)'s voiceprint. " + Self.modelNotWiredMessage)
        }
        AuditLog.append("VOICEPRINT: removed enrolment for \(name)")
    }

    // MARK: Helpers

    private func refreshEnrolled() {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var found: [VoiceprintProfile] = []
        let entries = (try? fm.contentsOfDirectory(at: Self.voiceprintsDirectory,
                                                   includingPropertiesForKeys: nil)) ?? []
        for entry in entries where !entry.lastPathComponent.hasPrefix(".") {
            let profileURL = entry.appendingPathComponent("profile.json")
            if let data = try? Data(contentsOf: profileURL),
               let profile = try? decoder.decode(VoiceprintProfile.self, from: data) {
                found.append(profile)
            }
        }
        // Owner first, then trusted alphabetically — stable UI order.
        profiles = found.sorted {
            if $0.tier != $1.tier { return $0.tier == .owner }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        enrolledNames = profiles.map(\.name)
    }

    private func syncTrustedNamesToSettings() {
        guard let state else { return }
        state.settings.trustedVoiceNames = profiles
            .filter { $0.tier == .trusted }
            .map(\.name)
        state.saveSettings()
    }

    private func setStatus(_ text: String) {
        statusText = text
        state?.voiceprintStatus = text
    }
}

/// Thread-safe holder for the WAV file being written from the audio
/// tap callback (which runs off the main actor).
private final class AudioFileBox {
    private let lock = NSLock()
    var file: AVAudioFile?

    func write(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        try? file?.write(from: buffer)
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        file = nil   // releasing AVAudioFile finalises the WAV header
    }
}
