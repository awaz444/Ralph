import Foundation
import AVFoundation

/// Writes the other side of a meeting as a 48 kHz mono AAC file, whatever the speaker device runs at.
///
/// Apple's AAC encoder rejects 8 and 16 kHz (a Bluetooth headset in a call) and fails on every write
/// above 48 kHz (audio interfaces), so the audio is converted here rather than written at the device's
/// rate. The 48 kHz mono copy is also what live transcription gets.
public final class MeetingAudioWriter {
    public static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?

    public init(url: URL) throws {
        file = try AVAudioFile(forWriting: url,
                               settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.format.sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000],
                               commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    /// Converts `input` to 48 kHz mono and writes it. Returns what was written, or nil while the
    /// converter is still filling (its first call or two produce nothing).
    @discardableResult public func append(_ input: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        guard let file, input.frameLength > 0 else { return nil }
        if converter == nil || converter?.inputFormat != input.format {
            converter = AVAudioConverter(from: input.format, to: Self.format); converter?.downmix = true
        }
        guard let converter else { throw AppError.message("Meeting audio arrived in a format Ralph can't convert.") }
        let capacity = AVAudioFrameCount(Double(input.frameLength) * Self.format.sampleRate / input.format.sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return nil }
        var given = false, error: NSError?
        // Hand over this one buffer, then say "no data for now" (not "end of stream"), so the converter
        // keeps its resampling state for the next callback.
        let status = converter.convert(to: output, error: &error) { _, state in
            if given { state.pointee = .noDataNow; return nil }
            given = true; state.pointee = .haveData; return input
        }
        if status == .error { throw error ?? AppError.message("Meeting audio could not be converted.") }
        guard output.frameLength > 0 else { return nil }
        try file.write(from: output)
        return output
    }

    /// Finishes the file.
    public func close() { file = nil; converter = nil }

    /// A copy of the tap's own audio from an aggregate device's input. If the speaker device also has
    /// inputs (a headset mic), the aggregate lists those first; the tap's buffers are the last ones.
    /// Nil if the list doesn't hold buffers of `format`'s shape.
    public static func tapBuffer(_ list: UnsafePointer<AudioBufferList>, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        let needed = format.isInterleaved ? 1 : Int(format.channelCount)
        let channelsEach = format.isInterleaved ? format.channelCount : 1
        let bytesPerFrame = format.streamDescription.pointee.mBytesPerFrame
        guard needed > 0, buffers.count >= needed, bytesPerFrame > 0 else { return nil }
        let tail = Array(buffers.suffix(needed))
        guard tail.allSatisfy({ $0.mNumberChannels == channelsEach && $0.mData != nil }) else { return nil }
        let frames = tail[0].mDataByteSize / bytesPerFrame
        guard frames > 0, let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        copy.frameLength = frames
        let targets = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (index, source) in tail.enumerated() {
            guard let destination = targets[index].mData else { return nil }
            memcpy(destination, source.mData!, Int(min(source.mDataByteSize, frames * bytesPerFrame)))
        }
        return copy
    }
}
