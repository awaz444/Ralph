import Testing
import Foundation
import AVFoundation
@testable import RalphCore

@Suite struct MeetingAudioWriterTests {
    private func temp() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ralph-meeting-\(UUID().uuidString).m4a")
    }
    /// Half a second of a 440 Hz tone at `rate`, in `channels` separate (non-interleaved) channels,
    /// delivered in 512-frame callbacks like a Core Audio device.
    private func tone(rate: Double, channels: AVAudioChannelCount) -> [AVAudioPCMBuffer] {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false)!
        let total = Int(rate / 2)
        return stride(from: 0, to: total, by: 512).map { start in
            let frames = min(512, total - start)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
            buffer.frameLength = AVAudioFrameCount(frames)
            for channel in 0..<Int(channels) {
                for frame in 0..<frames { buffer.floatChannelData![channel][frame] = 0.5 * sin(2 * .pi * 440 * Double(start + frame) / rate).float }
            }
            return buffer
        }
    }

    /// Bluetooth headsets in a call run at 8 or 16 kHz, audio interfaces at 96 kHz. Apple's AAC
    /// encoder rejects those rates, so Ralph must convert, not write at the device's rate.
    @Test(arguments: [(8_000.0, 1), (16_000.0, 1), (44_100.0, 2), (96_000.0, 2)] as [(Double, AVAudioChannelCount)])
    func writesAtAnyDeviceRate(rate: Double, channels: AVAudioChannelCount) throws {
        let url = temp(); defer { try? FileManager.default.removeItem(at: url) }
        let writer = try MeetingAudioWriter(url: url)
        var fed = 0
        for buffer in tone(rate: rate, channels: channels) {
            if let written = try writer.append(buffer) { fed += Int(written.frameLength); #expect(written.format.sampleRate == 48_000) }
        }
        writer.close()
        let file = try AVAudioFile(forReading: url)
        #expect(file.fileFormat.sampleRate == 48_000)
        #expect(file.fileFormat.channelCount == 1)
        // Half a second at 48 kHz, allowing for the converter and encoder holding back a few ms.
        #expect(file.length > 20_000 && file.length < 26_000)
        #expect(fed > 20_000)
    }

    /// When the speaker device also has a mic (AirPods, a USB headset), the aggregate device lists its
    /// input first; the tap's audio is the last buffer.
    @Test func takesTheTapBufferLast() {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
        var mic = [Float](repeating: 0.9, count: 64), tap = [Float](repeating: 0.25, count: 64)
        let list = AudioBufferList.allocate(maximumBuffers: 2); defer { free(list.unsafeMutablePointer) }
        mic.withUnsafeMutableBytes { micBytes in tap.withUnsafeMutableBytes { tapBytes in
            list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(micBytes.count), mData: micBytes.baseAddress)
            list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(tapBytes.count), mData: tapBytes.baseAddress)
            let buffer = MeetingAudioWriter.tapBuffer(list.unsafePointer, format: format)
            #expect(buffer?.frameLength == 64)
            #expect(buffer?.floatChannelData?[0][0] == 0.25)
            #expect(buffer?.floatChannelData?[0][63] == 0.25)
        } }
    }

    @Test func singleBufferPassesThrough() {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
        var tap = [Float](repeating: 0.5, count: 32)
        let list = AudioBufferList.allocate(maximumBuffers: 1); defer { free(list.unsafeMutablePointer) }
        tap.withUnsafeMutableBytes { bytes in
            list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
            let buffer = MeetingAudioWriter.tapBuffer(list.unsafePointer, format: format)
            #expect(buffer?.frameLength == 32)
            #expect(buffer?.floatChannelData?[0][5] == 0.5)
        }
    }
}

private extension Double { var float: Float { Float(self) } }
