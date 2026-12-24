import Foundation
import AVFoundation
import AppKit
import UniformTypeIdentifiers
import RalphCore

@MainActor final class AudioController: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published var recording = false
    @Published var starting = false
    @Published var transcribing = false
    @Published var finalizing = false
    private var systemCapture: MeetingAudioSource?
    private weak var recordingStore: Store?
    private var microphoneStart = CMTime.zero
    private var finalization: Task<Void,Never>?
    @Published var recordingMeetingID: String?
    @Published var transcribingMeetingID: String?
    @Published var elapsedLabel = "00:00"
    @Published var error: String?
    private var recorder: AVAudioRecorder?
    private var live: LiveTranscriber?
    private var micTap: AVAudioEngine?
    private var liveResults: [String:LiveTranscriber.Result] = [:]
    /// The transcript so far, while recording.
    @Published var liveText = ""
    private var timer: Timer?
    private var processes: [Process] = []
    private var queue: [String] = []
    private var cancelled = false
    /// Seconds the last transcription took, and the meeting it finished (for the recording pill).
    @Published var lastDuration: TimeInterval = 0
    @Published var finished: String?
    func startRecording(meetingID: String, store: Store, allowWhileLocked: Bool = false) async {
        guard !recording, !finalizing, !starting, allowWhileLocked || !store.locked, store.state.meetings.contains(where:{$0.id == meetingID}) else { return }
        starting = true; defer { starting = false }
        let allowed = await AVCaptureDevice.requestAccess(for:.audio)
        guard allowed else { error = "Microphone access is off. Enable Ralph in System Settings → Privacy & Security → Microphone."; return }
        var pendingLive: LiveTranscriber?
        do {
            try store.repository.prepare()
            let filename = UUID().uuidString + ".m4a"
            let url = store.repository.audioURL.appendingPathComponent(filename)
            let meetingAudio = store.state.preferences.captureMode == "Meeting audio + mic"
            let preferences = store.state.preferences, vocabulary = store.vocabulary
            // Live transcription is a bonus: if it can't start, the recording still works and
            // is transcribed after Stop.
            let live = try? LiveTranscriber(withOthers:meetingAudio) { [weak self] wav,output in
                guard let self else { throw CancellationError() }
                try await self.run(preferences.whisperExecutable,Self.whisperArguments(preferences,input:wav,output:output,words:true,vocabulary:vocabulary),log:output.appendingPathExtension("log"))
                return try TranscriptParser.segments(Data(contentsOf:output.appendingPathExtension("json")))
            }
            pendingLive = live
            var notice: String?
            if meetingAudio {
                let started = await startMeetingAudio(folder:store.repository.audioURL,sink:live?.others)
                systemCapture = started.source; notice = started.notice
            }
            let audio = try AVAudioRecorder(url:url,settings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:16000,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:32000])
            audio.delegate = self
            microphoneStart = CMClockGetTime(CMClockGetHostTimeClock())
            guard audio.record() else { throw AppError.message("The microphone could not start recording.") }
            guard let index = store.state.meetings.firstIndex(where:{$0.id == meetingID}) else { audio.stop(); return }
            store.state.meetings[index].audioFile = filename; store.state.meetings[index].audioRecordedAt = Date(); store.state.meetings[index].updatedAt = Date(); store.flush()
            recordingStore = store
            recorder = audio; recording = true; recordingMeetingID = meetingID; error = notice; liveText = ""
            if let live { startLive(live,store:store) }
            timer = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in Task { @MainActor in
                let seconds = Int(self?.recorder?.currentTime ?? 0)
                self?.elapsedLabel = String(format:"%02d:%02d",seconds/60,seconds%60)
            } }
        } catch {
            pendingLive?.discard()
            if let capture = systemCapture { _ = try? await capture.finish(); systemCapture = nil }
            self.error = "Could not start recording: \(error.localizedDescription) Mic-only is also available in Settings."
        }
    }
    /// Meeting audio through macOS's audio-only permission, which is asked once and has no monthly
    /// re-ask (macOS 14.2 and later). ScreenCaptureKit on 14.0–14.1, or if the tap can't start.
    /// Asked before recording starts, so the first recording isn't silent while macOS waits.
    /// Never fails the recording: if no meeting-audio source starts, it records the mic with a notice.
    private func startMeetingAudio(folder: URL,sink: PCMSink?) async -> (source: MeetingAudioSource?,notice: String?) {
        func file() -> URL { folder.appendingPathComponent(UUID().uuidString + ".m4a") }
        var tapError: String?
        if #available(macOS 14.2, *) {
            var status = AudioCapturePermission.status
            if status == .unknown, let granted = await AudioCapturePermission.request() { status = granted ? .authorized : .denied }
            if status == .denied {
                return (nil,"Meeting audio is off, so this recording has your mic only. To include the other side, turn on Ralph in System Settings → Privacy & Security → Screen & System Audio Recording → System Audio Recording Only.")
            }
            let tap = TapAudioCapture(url:file()); tap.sink = sink
            do { try await tap.start(); return (tap,nil) }
            catch { _ = try? await tap.finish(); tapError = error.localizedDescription; NSLog("Ralph: meeting audio tap failed, using screen capture instead: %@",error.localizedDescription) }
        }
        let capture = SystemAudioCapture(url:file()); capture.sink = sink
        do { try await capture.start(); return (capture,nil) } catch {
            _ = try? await capture.finish()
            let reasons = [tapError,error.localizedDescription].compactMap { $0 }.joined(separator:" Then: ")
            return (nil,"Meeting audio couldn't start (\(reasons)), so this recording has your mic only. Check Ralph under System Settings → Privacy & Security → Screen & System Audio Recording.")
        }
    }
    private func startLive(_ live: LiveTranscriber,store: Store) {
        let engine = AVAudioEngine(), input = engine.inputNode, sink = live.me, format = input.outputFormat(forBus:0)
        guard format.sampleRate > 0, format.channelCount > 0 else { live.discard(); return }
        input.installTap(onBus:0,bufferSize:4096,format:format) { buffer,when in
            sink.append(buffer,at:AVAudioTime.seconds(forHostTime:when.isHostTimeValid ? when.hostTime : mach_absolute_time()))
        }
        do { try engine.start() } catch { input.removeTap(onBus:0); live.discard(); return }
        live.onUpdate = { [weak self, weak live] in
            guard let self, let live else { return }
            let lines = SpeakerTranscript.merge(me:SpeakerTranscript.utterances(live.words[0],speaker:SpeakerTranscript.me),
                                                others:live.others == nil ? [] : SpeakerTranscript.utterances(live.words[1],speaker:SpeakerTranscript.others))
            self.liveText = live.others == nil ? lines.map(\.text).joined(separator:"\n") : SpeakerTranscript.text(lines,me:store.myTranscriptName,others:SpeakerTranscript.defaultOthers)
        }
        micTap = engine; self.live = live; live.start()
    }
    func stopRecording(transcribeWhenDone: Bool = true) {
        guard recording else { return }
        let id = recordingMeetingID, store = recordingStore, capture = systemCapture, micStart = microphoneStart, live = self.live
        recorder?.stop(); recorder = nil; timer?.invalidate(); timer = nil; recording = false; recordingMeetingID = nil; elapsedLabel = "00:00"; systemCapture = nil
        micTap?.stop(); micTap?.inputNode.removeTap(onBus:0); micTap = nil; self.live = nil
        finalizing = true
        finalization = Task { @MainActor in
            defer { self.finalizing = false }
            guard let store, let id, let micFile = store.state.meetings.first(where:{$0.id == id})?.audioFile else { return }
            var mayTranscribe = transcribeWhenDone
            var mixing: Task<Void,Never>?
            if let capture {
                var systemURL: URL?
                do {
                    systemURL = try await capture.finish()
                    if let systemURL {
                        let offset = capture.firstSampleTime.map { CMTimeGetSeconds(CMTimeSubtract($0,micStart)) } ?? 0
                        // Both tracks are kept: transcription starts on them right away, and the
                        // mix (only needed for playback) is built at the same time.
                        Self.update(store,id) { $0.voices = VoiceTracks(me:micFile,others:systemURL.lastPathComponent,othersOffset:offset) }
                        store.flush()
                        let mixed = store.repository.audioURL.appendingPathComponent(UUID().uuidString + ".m4a")
                        let micURL = store.repository.audioURL.appendingPathComponent(micFile)
                        mixing = Task { @MainActor in
                            do {
                                try await AudioMixer.mix(microphone:micURL,system:systemURL,offset:offset,output:mixed)
                                Self.update(store,id) { $0.audioFile = mixed.lastPathComponent }; store.flush()
                            } catch { self.error = "Playback mix failed: \(error.localizedDescription). Play uses your mic only; both tracks were kept." }
                        }
                    } else {
                        self.error = "Ralph got no audio from the other side of this call, so this recording has your mic only. If they were talking, check Ralph under System Settings → Privacy & Security → Screen & System Audio Recording."
                    }
                } catch {
                    self.error = "Audio mixing needs attention: \(error.localizedDescription). Your microphone recording was kept."
                    mayTranscribe = false
                    if let systemURL = systemURL ?? capture.recoveryURL {
                        var recovery = Meeting(title:(store.state.meetings.first { $0.id == id }?.title ?? "Meeting") + " — separate meeting audio")
                        recovery.audioFile = systemURL.lastPathComponent; recovery.audioRecordedAt = Date(); recovery.updatedAt = Date()
                        store.state.meetings.append(recovery)
                    }
                }
            }
            if let live {
                if mayTranscribe, let result = await live.finish() { self.liveResults[id] = result }
                live.discard()
            }
            Self.update(store,id) { $0.updatedAt = Date() }; store.flush()
            self.finalizing = false
            if mayTranscribe { await self.transcribe(meetingID:id,store:store) }
            await mixing?.value
        }
    }
    /// Meetings can move in the list while audio work is awaited (a new recording goes on top),
    /// so changes look the meeting up by id each time.
    private static func update(_ store: Store,_ id: String,_ change: (inout Meeting) -> Void) {
        if let index = store.state.meetings.firstIndex(where:{$0.id == id}) { change(&store.state.meetings[index]) }
    }
    func stopAndWait() async { stopRecording(); await finalization?.value }
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor in self.error = error?.localizedDescription ?? "The recording stopped because audio could not be written."; self.stopRecording(transcribeWhenDone:false) }
    }
    func importAudio(meetingID: String, store: Store) {
        guard !recording, !finalizing else { return }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.audio]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let filename = UUID().uuidString + "." + url.pathExtension
            try FileManager.default.copyItem(at:url,to:store.repository.audioURL.appendingPathComponent(filename))
            if let index = store.state.meetings.firstIndex(where:{$0.id == meetingID}) { store.state.meetings[index].audioFile = filename; store.state.meetings[index].audioRecordedAt = Date(); store.state.meetings[index].updatedAt = Date(); store.flush() }
        } catch { self.error = error.localizedDescription }
    }
    func cancelTranscription() { cancelled = true; queue.removeAll(); liveResults.removeAll(); processes.forEach { $0.terminate() } }
    /// Feeds two WAV files through live transcription as if they were a call (no capture,
    /// no window). Prints the transcript and how long Stop would have waited.
    static func liveSelfTest(me: URL,others: URL,whisper: String,model: String) async throws {
        var preferences = Preferences(); preferences.whisperExecutable = whisper; preferences.whisperModel = model
        let controller = AudioController()
        let live = try LiveTranscriber(withOthers:true) { wav,output in
            try await controller.run(whisper,whisperArguments(preferences,input:wav,output:output,words:true),log:output.appendingPathExtension("log"))
            return try TranscriptParser.segments(Data(contentsOf:output.appendingPathExtension("json")))
        }
        let files = try [AVAudioFile(forReading:me),AVAudioFile(forReading:others)]
        var fed = 0.0, pieces = 0
        while true {
            var more = false
            for (index,file) in files.enumerated() {
                guard file.framePosition < file.length, let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.processingFormat.sampleRate)) else { continue }
                try file.read(into:buffer)
                if buffer.frameLength > 0 { more = true; (index == 0 ? live.me : live.others!).append(buffer,at:1000 + fed) }
            }
            fed += 1
            if !more { break }
            if Int(fed) % 5 == 0 { let before = live.words.map(\.count).reduce(0,+); await live.step(); if live.words.map(\.count).reduce(0,+) != before { pieces += 1 } }
        }
        let stop = Date()
        guard let result = await live.finish() else { throw AppError.message("Live transcription failed") }
        let waited = Date().timeIntervalSince(stop)
        live.discard()
        let lines = SpeakerTranscript.merge(me:SpeakerTranscript.utterances(result.me,speaker:SpeakerTranscript.me,shift:max(0,-result.othersOffset)),
                                            others:SpeakerTranscript.utterances(result.others ?? [],speaker:SpeakerTranscript.others,shift:max(0,result.othersOffset)))
        print(SpeakerTranscript.text(lines,me:"Alex",others:"Jamie"))
        print("audio \(Int(fed)) s · pieces during the call \(pieces) · words \(result.me.count)+\(result.others?.count ?? 0) · wait after Stop \(String(format:"%.2f",waited)) s")
    }
    fileprivate func run(_ executable: String,_ arguments: [String],log: URL) async throws {
        if cancelled { throw CancellationError() }
        let process = Process(); process.executableURL = URL(fileURLWithPath:executable); process.arguments = arguments
        process.qualityOfService = .userInitiated
        FileManager.default.createFile(atPath:log.path,contents:nil)
        let handle = try FileHandle(forWritingTo:log)
        process.standardOutput = handle; process.standardError = handle
        processes.append(process)
        defer { processes.removeAll { $0 === process }; try? handle.close() }
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { p in continuation.resume(returning:p.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing:error) }
        }
        if cancelled { throw CancellationError() }
        guard status == 0 else { throw AppError.message("Local audio processing failed (exit \(status)). Check the audio format, model, and executable in Settings.") }
    }
    /// Transcribes now, or after the one already running. A new recording can start meanwhile.
    func transcribe(meetingID: String, store: Store) async {
        guard meetingID != recordingMeetingID, store.state.meetings.first(where:{$0.id == meetingID})?.audioFile != nil else { return }
        if transcribing { if transcribingMeetingID != meetingID && !queue.contains(meetingID) { queue.append(meetingID) }; return }
        cancelled = false
        var next: String? = meetingID
        while let id = next {
            await transcribeNow(meetingID:id,store:store)
            next = cancelled || queue.isEmpty ? nil : queue.removeFirst()
        }
    }
    private func transcribeNow(meetingID: String, store: Store) async {
        guard let meeting = store.state.meetings.first(where:{$0.id == meetingID}), let file = meeting.audioFile else { return }
        let preferences = store.state.preferences
        guard FileManager.default.isExecutableFile(atPath:preferences.whisperExecutable), FileManager.default.fileExists(atPath:preferences.whisperModel) else { error = "Choose an installed whisper-cli executable and a local model in Settings. Pasting a transcript works without either."; return }
        transcribing = true; transcribingMeetingID = meetingID; error = nil
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { transcribing = false; transcribingMeetingID = nil; try? FileManager.default.removeItem(at:temp) }
        let started = Date()
        do {
            try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let folder = store.repository.audioURL
            let text: String, segments: [TranscriptSegment]?
            var otherName: String?
            if let result = liveResults.removeValue(forKey:meetingID) {
                // Already transcribed during the call; only the last piece was left at Stop.
                if let theirs = result.others {
                    let lines = SpeakerTranscript.merge(me:SpeakerTranscript.utterances(result.me,speaker:SpeakerTranscript.me,shift:max(0,-result.othersOffset)),
                                                        others:SpeakerTranscript.utterances(theirs,speaker:SpeakerTranscript.others,shift:max(0,result.othersOffset)))
                    guard !lines.isEmpty else { throw AppError.message("No speech was detected in this recording.") }
                    let others = meeting.otherSpeaker.flatMap { $0.isEmpty ? nil : $0 } ?? SpeakerTranscript.defaultOthers
                    text = SpeakerTranscript.text(lines,me:store.myTranscriptName,others:others); segments = lines; otherName = others
                } else {
                    let lines = SpeakerTranscript.utterances(result.me,speaker:SpeakerTranscript.me).map { line in var line = line; line.speaker = nil; return line }
                    guard !lines.isEmpty else { throw AppError.message("No speech was detected in this recording.") }
                    text = lines.map(\.text).joined(separator:"\n"); segments = lines.enumerated().map { var line = $0.element; line.id = $0.offset; return line }
                }
            } else if let voices = meeting.voices, [voices.me,voices.others].allSatisfy({ FileManager.default.fileExists(atPath:folder.appendingPathComponent($0).path) }) {
                // Both sides at once: each whisper process works on one person's track.
                let vocabulary = store.vocabulary
                async let mine = words(folder.appendingPathComponent(voices.me),name:"me",temp:temp,preferences:preferences,vocabulary:vocabulary)
                async let theirs = words(folder.appendingPathComponent(voices.others),name:"others",temp:temp,preferences:preferences,vocabulary:vocabulary)
                let (meWords,otherWords) = try await (mine,theirs)
                let lines = SpeakerTranscript.merge(me:SpeakerTranscript.utterances(meWords,speaker:SpeakerTranscript.me,shift:max(0,-voices.othersOffset)),
                                                    others:SpeakerTranscript.utterances(otherWords,speaker:SpeakerTranscript.others,shift:max(0,voices.othersOffset)))
                guard !lines.isEmpty else { throw AppError.message("No speech was detected in this recording.") }
                let others = meeting.otherSpeaker.flatMap { $0.isEmpty ? nil : $0 } ?? SpeakerTranscript.defaultOthers
                text = SpeakerTranscript.text(lines,me:store.myTranscriptName,others:others); segments = lines; otherName = others
            } else {
                let wav = temp.appendingPathComponent("input.wav"), output = temp.appendingPathComponent("transcript")
                try await run("/usr/bin/afconvert",["-f","WAVE","-d","LEI16@16000","-c","1",folder.appendingPathComponent(file).path,wav.path],log:temp.appendingPathComponent("convert.log"))
                try await run(preferences.whisperExecutable,Self.whisperArguments(preferences,input:wav,output:output,vocabulary:store.vocabulary),log:temp.appendingPathComponent("whisper.log"))
                text = try String(contentsOf:output.appendingPathExtension("txt"),encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)
                guard !text.isEmpty else { throw AppError.message("No speech was detected in this recording.") }
                segments = (try? Data(contentsOf:output.appendingPathExtension("json"))).flatMap { try? TranscriptParser.segments($0) }
            }
            Self.update(store,meetingID) { meeting in
                let prefix = meeting.transcript.isEmpty ? "":"\n\n— Local audio transcription —\n"
                meeting.transcript += prefix + text
                meeting.transcriptUpdatedAt = Date(); meeting.updatedAt = Date()
                if let segments { meeting.segments = segments }
                if let otherName { meeting.otherSpeaker = otherName }
            }
            lastDuration = Date().timeIntervalSince(started)
            store.recordWorkDay(); store.flush(); store.notice = "Transcribed in \(Int(lastDuration.rounded())) s. Check names and technical terms."
            finished = meetingID
        } catch is CancellationError { store.notice = "Transcription cancelled; recording kept" }
        catch { self.error = error.localizedDescription }
    }
    /// One track, word by word, with the silence skipped.
    private func words(_ input: URL,name: String,temp: URL,preferences: Preferences,vocabulary: String) async throws -> [TranscriptSegment] {
        let wav = temp.appendingPathComponent(name + ".wav"), output = temp.appendingPathComponent(name)
        try await run("/usr/bin/afconvert",["-f","WAVE","-d","LEI16@16000","-c","1",input.path,wav.path],log:temp.appendingPathComponent(name + "-convert.log"))
        try await run(preferences.whisperExecutable,Self.whisperArguments(preferences,input:wav,output:output,words:true,vocabulary:vocabulary),log:temp.appendingPathComponent(name + "-whisper.log"))
        return try TranscriptParser.segments(Data(contentsOf:output.appendingPathExtension("json")))
    }
    static func whisperArguments(_ preferences: Preferences,input: URL,output: URL,words: Bool = false,vocabulary: String = "") -> [String] {
        var arguments = ["-m",preferences.whisperModel,"-f",input.path,"-l",preferences.transcriptionLanguage,"-t","4","-oj","-of",output.path]
        if !vocabulary.isEmpty { arguments += ["--prompt",vocabulary] }
        if !useGPU { arguments.append("-ng") }
        if words { arguments += ["-ml","1","-sow"] } else { arguments.append("-otxt") }
        // Voice activity detection skips silence: faster, and Whisper can't invent words in it.
        let vad = URL(fileURLWithPath:preferences.whisperModel).deletingLastPathComponent().appendingPathComponent("ggml-silero-v5.1.2.bin")
        if words, FileManager.default.fileExists(atPath:vad.path) { arguments += ["--vad","-vm",vad.path] }
        return arguments
    }
    /// The bundled whisper-cli is built with Metal; it uses the CPU when no GPU is usable.
    static let useGPU = true
}
