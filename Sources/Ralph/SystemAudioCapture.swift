import Foundation
import ScreenCaptureKit
import AVFoundation
import RalphCore

/// Captures audio buffers only. No screen frames are written to disk.
final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private let queue = DispatchQueue(label:"dev.localcompanion.system-audio")
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var started = false
    private var failure: Error?
    private(set) var firstSampleTime: CMTime?
    /// Also receives the audio as raw samples, for live transcription.
    var sink: PCMSink?
    private let url: URL
    init(url: URL) { self.url = url }
    var recoveryURL: URL? { FileManager.default.fileExists(atPath:url.path) ? url:nil }
    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false)
        guard let display = content.displays.first else { throw AppError.message("No display available for meeting audio capture.") }
        let configuration = SCStreamConfiguration()
        configuration.width = 2; configuration.height = 2
        configuration.minimumFrameInterval = CMTime(seconds:1,preferredTimescale:600)
        configuration.capturesAudio = true; configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48000; configuration.channelCount = 1
        let filter = SCContentFilter(display:display,excludingApplications:[],exceptingWindows:[])
        let writer = try AVAssetWriter(outputURL:url,fileType:.m4a)
        let input = AVAssetWriterInput(mediaType:.audio,outputSettings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:48000,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:64000])
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw AppError.message("Meeting audio encoder could not initialize.") }
        writer.add(input); self.writer = writer; self.input = input
        let stream = SCStream(filter:filter,configuration:configuration,delegate:self)
        try stream.addStreamOutput(self,type:.audio,sampleHandlerQueue:queue)
        self.stream = stream
        try await stream.startCapture()
    }
    func stream(_ stream: SCStream,didOutputSampleBuffer buffer: CMSampleBuffer,of type: SCStreamOutputType) {
        guard type == .audio, buffer.isValid, CMSampleBufferDataIsReady(buffer), CMSampleBufferGetNumSamples(buffer) > 0,
              let writer,let input, failure == nil else { return }
        if !started {
            guard writer.startWriting() else { failure = writer.error; return }
            let time = CMSampleBufferGetPresentationTimeStamp(buffer)
            firstSampleTime = time; writer.startSession(atSourceTime:time); started = true
        }
        guard input.isReadyForMoreMediaData else { failure = AppError.message("The disk could not keep up with meeting audio. Available audio was kept."); return }
        if !input.append(buffer) { failure = writer.error ?? AppError.message("Meeting audio could not be written.") }
        if let sink, let pcm = Self.pcm(buffer) { sink.append(pcm,at:CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))) }
    }
    private static func pcm(_ sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sample),
              let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription:basic) else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:frames) else { return nil }
        buffer.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample,at:0,frameCount:Int32(frames),into:buffer.mutableAudioBufferList) == noErr else { return nil }
        return buffer
    }
    func stream(_ stream: SCStream,didStopWithError error: Error) { queue.async { self.failure = error } }
    func finish() async throws -> URL? {
        var stopError: Error?
        do { try await stream?.stopCapture() } catch { stopError = error }
        stream = nil
        // Drain the serial callback queue before finishing the writer.
        await withCheckedContinuation { continuation in queue.async { continuation.resume() } }
        guard started, let writer, let input else { try? FileManager.default.removeItem(at:url); if let error = failure ?? stopError { throw error }; return nil }
        input.markAsFinished(); await writer.finishWriting()
        if let error = failure ?? stopError { throw error }
        guard writer.status == .completed else { throw writer.error ?? AppError.message("Could not finish meeting audio.") }
        return url
    }
}

@MainActor enum AudioMixer {
    static func mix(microphone: URL, system: URL, offset: Double, output: URL) async throws {
        let composition = AVMutableComposition()
        let micAsset = AVURLAsset(url:microphone), systemAsset = AVURLAsset(url:system)
        let micTracks = try await micAsset.loadTracks(withMediaType:.audio)
        let systemTracks = try await systemAsset.loadTracks(withMediaType:.audio)
        guard let mic = micTracks.first, let remote = systemTracks.first,
              let micTrack = composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid),
              let remoteTrack = composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else { throw AppError.message("One of the recording tracks is missing.") }
        let micDuration = try await micAsset.load(.duration), remoteDuration = try await systemAsset.load(.duration)
        try micTrack.insertTimeRange(CMTimeRange(start:.zero,duration:micDuration),of:mic,at:CMTime(seconds:max(0,-offset),preferredTimescale:48000))
        try remoteTrack.insertTimeRange(CMTimeRange(start:.zero,duration:remoteDuration),of:remote,at:CMTime(seconds:max(0,offset),preferredTimescale:48000))
        let mix = AVMutableAudioMix()
        mix.inputParameters = [micTrack,remoteTrack].map { track in let p = AVMutableAudioMixInputParameters(track:track); p.setVolume(0.7,at:.zero); return p }
        guard let export = AVAssetExportSession(asset:composition,presetName:AVAssetExportPresetAppleM4A) else { throw AppError.message("Audio mixer is unavailable.") }
        export.outputURL = output; export.outputFileType = .m4a; export.audioMix = mix
        await export.export()
        guard export.status == .completed else { throw export.error ?? AppError.message("Audio mixing did not finish.") }
    }
}
