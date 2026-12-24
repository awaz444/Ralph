import Foundation
import AppKit
import AVFoundation
import RalphCore

/// Ralph's own dictation, replacing Handy: hold the quick-bar shortcut (⌥Space) and talk;
/// let go and the words are typed where you were. A quick tap still opens the quick bar.
/// The microphone runs only while the key is held (or until a hands-free session ends), and
/// whisper runs once on the clip, on the GPU, with silence skipped.
@MainActor final class Dictation: ObservableObject {
    enum State: Equatable { case idle, listening(handsFree: Bool), writing }
    @Published private(set) var state = State.idle
    weak var store: Store?
    /// A hold shorter than this starts nothing, so a tap never turns the mic on.
    static let holdDelay = 0.18
    /// Released before this, it still counts as a tap (the quick bar), not dictation.
    static let shortestHold = 0.45
    private var engine: AVAudioEngine?
    private var sink: PCMSink?
    private var folder: URL?
    private var pressedAt: Date?
    private var pendingTap: (() -> Void)?
    private var holdTimer: Task<Void,Never>?
    private var askedForAccess = false

    func keyDown(hold: Bool,tap: @escaping () -> Void) {
        guard pressedAt == nil else { return } // key repeat while held
        if case .listening(handsFree: true) = state { finish(); return } // the key ends hands-free dictation
        guard hold, state == .idle, store?.demo == false else { if state == .idle { tap() }; return }
        pressedAt = Date(); pendingTap = tap
        holdTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for:.seconds(Self.holdDelay))
            guard let self, !Task.isCancelled, self.pressedAt != nil else { return }
            self.begin(handsFree:false)
        }
    }
    func keyUp() {
        guard let pressed = pressedAt else { return }
        pressedAt = nil; holdTimer?.cancel()
        let tap = pendingTap; pendingTap = nil
        switch state {
        case .idle: tap?()
        case .listening(handsFree: false):
            if Date().timeIntervalSince(pressed) < Self.shortestHold { cancel(); tap?() } else { finish() }
        default: break
        }
    }
    func startHandsFree() { if state == .idle { begin(handsFree:true) } }

    private func begin(handsFree: Bool) {
        switch AVCaptureDevice.authorizationStatus(for:.audio) {
        case .authorized: break
        case .notDetermined: AVCaptureDevice.requestAccess(for:.audio) { _ in }; RecordingPill.shared.flash("Allow the microphone, then hold the key again"); return
        default: RecordingPill.shared.flash("The microphone is off for Ralph in System Settings"); return
        }
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ralph-dictation-" + UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let sink = try PCMSink(url:folder.appendingPathComponent("clip.raw"))
            self.folder = folder; self.sink = sink
            let engine = AVAudioEngine(), input = engine.inputNode, format = input.outputFormat(forBus:0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw AppError.message("No microphone is available.") }
            input.installTap(onBus:0,bufferSize:2048,format:format) { buffer,_ in sink.append(buffer,at:0) }
            try engine.start()
            self.engine = engine
            state = .listening(handsFree:handsFree)
        } catch { stopMicrophone(); cleanUp(); RecordingPill.shared.flash("Couldn't start the microphone") }
    }
    func finish() {
        guard case .listening = state, let sink, let folder, let store else { return }
        stopMicrophone(); state = .writing
        let samples = sink.count, preferences = store.state.preferences, vocabulary = store.vocabulary
        Task { @MainActor in
            defer { cleanUp(); state = .idle }
            guard Double(samples) / Double(PCMSink.rate) >= 0.3 else { RecordingPill.shared.flash("Too short. Hold the key while you talk."); return }
            do {
                let wav = folder.appendingPathComponent("clip.wav"), output = folder.appendingPathComponent("clip")
                try PCMSink.wav(sink.read(0..<samples)).write(to:wav)
                let text = try await Self.transcribe(wav:wav,output:output,preferences:preferences,vocabulary:vocabulary)
                guard !text.isEmpty else { RecordingPill.shared.flash("Didn't catch that"); return }
                if AXIsProcessTrusted() { store.shortcuts.paste(text,title:"Dictation") }
                else {
                    store.copy(text,message:"Dictation copied")
                    if !askedForAccess { askedForAccess = true; store.shortcuts.requestAccess() }
                    RecordingPill.shared.flash("Copied. Allow Accessibility so Ralph can type it for you.")
                }
            } catch { RecordingPill.shared.flash("Dictation failed: \(error.localizedDescription)") }
        }
    }
    func cancel() { stopMicrophone(); cleanUp(); state = .idle }

    private func stopMicrophone() { engine?.stop(); engine?.inputNode.removeTap(onBus:0); engine = nil; sink?.close() }
    private func cleanUp() { if let folder { try? FileManager.default.removeItem(at:folder) }; folder = nil; sink = nil }

    private static func transcribe(wav: URL,output: URL,preferences: Preferences,vocabulary: String) async throws -> String {
        guard FileManager.default.isExecutableFile(atPath:preferences.whisperExecutable), FileManager.default.fileExists(atPath:preferences.whisperModel) else {
            throw AppError.message("the speech model is missing")
        }
        var arguments = ["-m",preferences.whisperModel,"-f",wav.path,"-l",preferences.transcriptionLanguage,"-t","4","-nt","-otxt","-of",output.path]
        if !AudioController.useGPU { arguments.append("-ng") }
        if !vocabulary.isEmpty { arguments += ["--prompt",vocabulary] }
        let vad = URL(fileURLWithPath:preferences.whisperModel).deletingLastPathComponent().appendingPathComponent("ggml-silero-v5.1.2.bin")
        if FileManager.default.fileExists(atPath:vad.path) { arguments += ["--vad","-vm",vad.path] }
        let process = Process(); process.executableURL = URL(fileURLWithPath:preferences.whisperExecutable); process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice; process.qualityOfService = .userInteractive
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning:$0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing:error) }
        }
        guard status == 0 else { throw AppError.message("whisper stopped (exit \(status))") }
        return SpeakerTranscript.plain((try? String(contentsOf:output.appendingPathExtension("txt"),encoding:.utf8)) ?? "")
    }
}
