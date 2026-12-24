import Foundation
import AVFoundation
import CoreAudio
import AudioToolbox
import RalphCore

/// Where the other side of a meeting comes from. Both kinds write an m4a, feed live transcription,
/// and report the host-clock time of their first sample so the two tracks line up.
protocol MeetingAudioSource: AnyObject {
    var sink: PCMSink? { get set }
    var firstSampleTime: CMTime? { get }
    var recoveryURL: URL? { get }
    func start() async throws
    func finish() async throws -> URL?
}

extension SystemAudioCapture: MeetingAudioSource {}

/// The audio-only permission ("System Audio Recording Only"). macOS 15 re-asks apps that capture the
/// screen about once a month; this one is separate and has no such re-ask, so Ralph asks once.
/// macOS has no public call to read it, so this uses the private TCC functions (as Apple's own
/// sample-derived AudioCap does). If they ever go away, `status` says unknown and starting the tap
/// asks instead.
enum AudioCapturePermission {
    enum Status { case authorized, denied, unknown }
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private static let preflight: Preflight? = handle.flatMap { dlsym($0, "TCCAccessPreflight") }.map { unsafeBitCast($0, to: Preflight.self) }
    private static let requester: Request? = handle.flatMap { dlsym($0, "TCCAccessRequest") }.map { unsafeBitCast($0, to: Request.self) }

    static var status: Status {
        switch preflight?(service, nil) { case 0: .authorized; case 1: .denied; default: .unknown }
    }
    /// Shows macOS's prompt if it hasn't been answered. Nil when the private call isn't available.
    static func request() async -> Bool? {
        guard let requester else { return nil }
        return await withCheckedContinuation { continuation in requester(service, nil) { continuation.resume(returning: $0) } }
    }
}

/// Meeting audio from a Core Audio process tap: everything the Mac plays except Ralph itself, mixed to
/// mono. Needs only the audio-only permission, not Screen Recording. macOS 14.2 and later.
@available(macOS 14.2, *)
final class TapAudioCapture: NSObject, MeetingAudioSource, @unchecked Sendable {
    /// Core Audio calls the I/O block on this queue; every field below except `url` is only touched
    /// on it, or after `finish` has drained it.
    private let queue = DispatchQueue(label: "dev.localcompanion.meeting-tap", qos: .userInitiated)
    private let url: URL
    var sink: PCMSink?
    private(set) var firstSampleTime: CMTime?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var tapFormat: AVAudioFormat?
    private var writer: MeetingAudioWriter?
    private var written = false
    private var failure: Error?

    init(url: URL) { self.url = url }
    var recoveryURL: URL? { FileManager.default.fileExists(atPath: url.path) ? url : nil }

    func start() async throws {
        do { try open() } catch { close(); throw error }
    }

    private func open() throws {
        let own = try Self.read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyTranslatePIDToProcessObject,
                                AudioObjectID(kAudioObjectUnknown), qualifier: getpid())
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: own == kAudioObjectUnknown ? [] : [own])
        description.uuid = UUID(); description.isPrivate = true; description.muteBehavior = .unmuted
        try Self.check(AudioHardwareCreateProcessTap(description, &tapID), "create the meeting audio tap")

        var stream = try Self.read(tapID, kAudioTapPropertyFormat, AudioStreamBasicDescription())
        guard let format = AVAudioFormat(streamDescription: &stream), format.channelCount > 0 else {
            throw AppError.message("Meeting audio arrived in a format Ralph can't record.")
        }
        tapFormat = format

        let output = try Self.read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultSystemOutputDevice, AudioDeviceID(kAudioObjectUnknown))
        guard output != kAudioObjectUnknown else { throw AppError.message("This Mac has no sound output for meeting audio.") }
        let outputUID = try Self.readString(output, kAudioDevicePropertyDeviceUID)
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Ralph meeting audio",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        try Self.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID), "create the meeting audio device")

        writer = try MeetingAudioWriter(url: url)
        try Self.check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, input, inputTime, _, _ in
            self?.receive(input, at: inputTime.pointee)
        }, "start meeting audio")
        try Self.check(AudioDeviceStart(aggregateID, procID), "start meeting audio")
    }

    private func receive(_ list: UnsafePointer<AudioBufferList>, at time: AudioTimeStamp) {
        guard failure == nil, let tapFormat, let writer, let input = MeetingAudioWriter.tapBuffer(list, format: tapFormat) else { return }
        let host = time.mFlags.contains(.hostTimeValid) ? time.mHostTime : mach_absolute_time()
        if firstSampleTime == nil { firstSampleTime = CMClockMakeHostTimeFromSystemUnits(host) }
        do {
            guard let converted = try writer.append(input) else { return }
            written = true
            sink?.append(converted, at: AVAudioTime.seconds(forHostTime: host))
        } catch { failure = error }
    }

    func finish() async throws -> URL? {
        close()
        // Drain the queue, then release the file, which finishes the m4a.
        let (wrote, error) = await withCheckedContinuation { continuation in
            queue.async { self.writer?.close(); self.writer = nil; continuation.resume(returning: (self.written, self.failure)) }
        }
        guard wrote else { try? FileManager.default.removeItem(at: url); if let error { throw error }; return nil }
        if let error { throw error }
        return url
    }

    /// Stops and removes everything Core Audio was given, in reverse order; safe to call twice.
    private func close() {
        if aggregateID != kAudioObjectUnknown {
            if let procID { AudioDeviceStop(aggregateID, procID); AudioDeviceDestroyIOProcID(aggregateID, procID); self.procID = nil }
            AudioHardwareDestroyAggregateDevice(aggregateID); aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID); tapID = AudioObjectID(kAudioObjectUnknown) }
    }

    private static func check(_ status: OSStatus, _ what: String) throws {
        guard status == noErr else { throw AppError.message("Couldn't \(what) (Core Audio error \(status)).") }
    }
    private static func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) throws -> T {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = initial, size = UInt32(MemoryLayout<T>.size)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value), "read meeting audio settings")
        return value
    }
    private static func read<T: BitwiseCopyable, Q: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T, qualifier: Q) throws -> T {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = initial, size = UInt32(MemoryLayout<T>.size), qualifier = qualifier
        try check(AudioObjectGetPropertyData(object, &address, UInt32(MemoryLayout<Q>.size), &qualifier, &size, &value), "read meeting audio settings")
        return value
    }
    private static func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value), "read meeting audio settings")
        guard let value else { throw AppError.message("This Mac's sound output has no identifier.") }
        return value.takeRetainedValue() as String
    }
}
