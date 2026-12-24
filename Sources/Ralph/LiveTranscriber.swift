import Foundation
import AVFoundation
import RalphCore

/// Raw 16 kHz mono 16-bit audio, appended as it arrives. Unlike the compressed recording,
/// it can be read while it grows, so finished stretches can be transcribed mid-call.
final class PCMSink: @unchecked Sendable {
    static let rate = 16_000
    static let format = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:Double(rate),channels:1,interleaved:true)!
    let url: URL
    private let lock = NSLock()
    private let handle: FileHandle
    private var converter: AVAudioConverter?
    private var samples = 0
    private var first: Double?
    init(url: URL) throws {
        FileManager.default.createFile(atPath:url.path,contents:nil,attributes:[.posixPermissions:0o600])
        handle = try FileHandle(forWritingTo:url); self.url = url
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return samples }
    /// Host-clock seconds of the first sample, used to line the two sides up.
    var firstSeconds: Double? { lock.lock(); defer { lock.unlock() }; return first }

    func append(_ buffer: AVAudioPCMBuffer,at seconds: Double) {
        lock.lock(); defer { lock.unlock() }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from:buffer.format,to:Self.format); converter?.downmix = true
        }
        guard let converter, buffer.frameLength > 0 else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Double(Self.rate) / buffer.format.sampleRate) + 256
        guard let output = AVAudioPCMBuffer(pcmFormat:Self.format,frameCapacity:capacity) else { return }
        var given = false, error: NSError?
        _ = converter.convert(to:output,error:&error) { _,status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return buffer
        }
        guard error == nil, output.frameLength > 0, let data = output.int16ChannelData else { return }
        if first == nil { first = seconds }
        handle.write(Data(bytes:data[0],count:Int(output.frameLength) * 2))
        samples += Int(output.frameLength)
    }
    func read(_ range: Range<Int>) -> Data {
        guard let reader = try? FileHandle(forReadingFrom:url) else { return Data() }
        defer { try? reader.close() }
        try? reader.seek(toOffset:UInt64(range.lowerBound * 2))
        return (try? reader.read(upToCount:range.count * 2)) ?? Data()
    }
    func close() { lock.lock(); try? handle.close(); lock.unlock() }

    /// A playable WAV of raw samples, for whisper.
    static func wav(_ pcm: Data) -> Data {
        var header = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of:value.littleEndian) { header.append(contentsOf:$0) } }
        header.append(contentsOf:Array("RIFF".utf8)); put(UInt32(36 + pcm.count)); header.append(contentsOf:Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        header.append(contentsOf:Array("data".utf8)); put(UInt32(pcm.count))
        return header + pcm
    }
}

/// Transcribes each side in ~20-second pieces while the call goes on, cutting at quiet moments
/// so words aren't split. When you press Stop only the last piece is left, so the transcript is
/// ready in a second or two. If any piece fails, the full recordings are transcribed instead.
@MainActor final class LiveTranscriber {
    struct Result { var me: [TranscriptSegment]; var others: [TranscriptSegment]?; var othersOffset: Double }
    static let piece = 20.0, check = 4.0, shortestTail = 0.4
    let folder: URL
    let me: PCMSink
    let others: PCMSink?
    private(set) var words: [[TranscriptSegment]] = [[],[]]
    private(set) var failed = false
    private var done = [0,0]
    private var running = false
    private var loop: Task<Void,Never>?
    private let transcribe: (URL,URL) async throws -> [TranscriptSegment]
    var onUpdate: (() -> Void)?

    init(withOthers: Bool,transcribe: @escaping (URL,URL) async throws -> [TranscriptSegment]) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ralph-live-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        me = try PCMSink(url:folder.appendingPathComponent("me.raw"))
        others = withOthers ? try PCMSink(url:folder.appendingPathComponent("others.raw")) : nil
        self.transcribe = transcribe
    }
    func start() {
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for:.seconds(Self.check))
                guard !Task.isCancelled else { return }
                await self?.pass(final:false)
            }
        }
    }
    /// Transcribes whatever is left and returns both sides, or nil if live transcription failed.
    func finish() async -> Result? {
        loop?.cancel(); await loop?.value
        me.close(); others?.close()
        await pass(final:true)
        guard !failed else { return nil }
        let offset = (others?.firstSeconds).flatMap { theirs in me.firstSeconds.map { theirs - $0 } } ?? 0
        return Result(me:words[0],others:others == nil ? nil : words[1],othersOffset:offset)
    }
    func discard() { loop?.cancel(); me.close(); others?.close(); try? FileManager.default.removeItem(at:folder) }

    /// One scheduling pass, for the live self-test.
    func step() async { await pass(final:false) }
    private func pass(final: Bool) async {
        guard !failed, !running else { return }
        running = true; defer { running = false }
        for (track,sink) in [me,others].enumerated() {
            guard let sink else { continue }
            let available = sink.count, start = done[track], rate = Double(PCMSink.rate)
            let end: Int
            if final { guard Double(available - start) >= Self.shortestTail * rate else { continue }; end = available }
            else { guard Double(available - start) >= Self.piece * rate else { continue }; end = quietPoint(sink,start:start,available:available) }
            let wav = folder.appendingPathComponent("piece-\(track)-\(start).wav"), output = folder.appendingPathComponent("piece-\(track)-\(start)")
            do {
                try PCMSink.wav(sink.read(start..<end)).write(to:wav)
                let shift = Double(start) / rate
                words[track] += try await transcribe(wav,output).map { word in var word = word; word.start += shift; word.end = word.end.map { $0 + shift }; return word }
                done[track] = end
                try? FileManager.default.removeItem(at:wav); try? FileManager.default.removeItem(at:output.appendingPathExtension("json"))
                onUpdate?()
            } catch { failed = true; return }
        }
    }
    /// The quietest 100 ms in the last two seconds, so a cut lands between words.
    private func quietPoint(_ sink: PCMSink,start: Int,available: Int) -> Int {
        let window = PCMSink.rate / 10, lowest = max(start + PCMSink.rate * 10, available - PCMSink.rate * 2)
        guard available - lowest > window else { return available }
        let data = sink.read(lowest..<available)
        var best = available, quietest = Double.infinity
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to:Int16.self)
            var index = 0
            while index + window <= samples.count {
                var energy = 0.0
                for sample in samples[index..<(index + window)] { energy += Double(sample) * Double(sample) }
                if energy < quietest { quietest = energy; best = lowest + index + window / 2 }
                index += window / 2
            }
        }
        return best
    }
}
