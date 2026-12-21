import AVFAudio
import CoreAudio
import Foundation

/// The sound the Mac plays, from a Core Audio process tap (plan 12): every app but TransPop, or one
/// app. Needs the "System Audio Recording Only" permission (`NSAudioCaptureUsageDescription`).
///
/// The tap feeds a private aggregate device; its I/O block runs on the tap's own queue and hands
/// each buffer, converted to `outputFormat`, to `onBuffer`. Core Audio's buffer is only valid
/// during the block, so the conversion happens there.
nonisolated final class SystemAudioTap: @unchecked Sendable {
    enum Source: Sendable, CustomStringConvertible {
        /// Every process except TransPop.
        case allSound
        /// The processes of the apps with these bundle IDs (matched by Core Audio, macOS 26).
        case apps(bundleIDs: [String])
        /// These process objects (found by `processObjects(matchingBundleIDPrefix:)`).
        case processes([AudioObjectID])

        var description: String {
            switch self {
            case .allSound: "all sound"
            case .apps(let ids): "apps \(ids.joined(separator: ", "))"
            case .processes(let ids): "process objects \(ids.map(String.init).joined(separator: ", "))"
            }
        }
    }

    struct TapError: Error, CustomStringConvertible {
        let step: String
        let status: OSStatus
        var description: String { "\(step) failed (\(status), '\(fourCC(status))')" }
    }

    private let queue = DispatchQueue(label: "TransPop.SystemAudioTap", qos: .userInitiated)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private(set) var tapFormat: AVAudioFormat?
    private(set) var tapUID = ""
    /// The aggregate device's I/O buffer size in frames, read back after starting.
    private(set) var ioBufferFrameSize: UInt32 = 0

    /// What the I/O block saw, for the self-test (written on the tap's queue, read after a run).
    final class Counters: @unchecked Sendable {
        var callbacks = 0
        var empty = 0
        var conversionFailures = 0
        var inputFrames = 0
        var outputFrames = 0
        var firstCallback: Date?
        var summary: String {
            let seconds = firstCallback.map { Date().timeIntervalSince($0) } ?? 0
            return "callbacks \(callbacks), empty \(empty), conversion failures \(conversionFailures), "
                + String(format: "input %d frames, output %d frames over %.1f s", inputFrames, outputFrames, seconds)
        }
    }
    let counters = Counters()

    deinit { stop() }

    /// `ioBufferFrames`: the aggregate device's I/O buffer size in frames at the tap's rate (nil keeps
    /// Core Audio's default, about 10 ms). Larger buffers mean fewer callbacks and conversions.
    func start(source: Source, muted: Bool = false, ioBufferFrames: UInt32? = nil, outputFormat: AVAudioFormat,
               onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        let description: CATapDescription
        switch source {
        case .allSound:
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
            if let own = Bundle.main.bundleIdentifier { description.bundleIDs = [own] }
        case .apps(let ids):
            description = CATapDescription(stereoMixdownOfProcesses: [])
            description.bundleIDs = ids
            description.isProcessRestoreEnabled = true
        case .processes(let ids):
            description = CATapDescription(stereoMixdownOfProcesses: ids)
        }
        description.name = "TransPop captions"
        description.isPrivate = true
        // Muted: the tapped sound reaches the tap but not the speakers (used by the self-test's own file).
        description.muteBehavior = muted ? .muted : .unmuted

        description.uuid = UUID()
        try check("AudioHardwareCreateProcessTap", AudioHardwareCreateProcessTap(description, &tapID))
        var tapUID: Unmanaged<CFString>?
        try check("reading the tap's UID", Self.read(kAudioTapPropertyUID, of: tapID, into: &tapUID))
        let tapUIDString = (tapUID?.takeRetainedValue() as String?) ?? description.uuid.uuidString
        self.tapUID = "\(tapUIDString) (description \(description.uuid.uuidString))"

        var streamDescription = AudioStreamBasicDescription()
        try check("reading the tap format", Self.read(kAudioTapPropertyFormat, of: tapID, into: &streamDescription))
        guard let inputFormat = AVAudioFormat(streamDescription: &streamDescription),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            stop()
            throw TapError(step: "creating the converter", status: -1)
        }
        tapFormat = inputFormat

        // No sub-device: the aggregate runs at the tap's own rate. With the output device as its main
        // sub-device it ran at that device's rate (44.1 kHz over Bluetooth) while the tap reported
        // 48 kHz, so the sound reached the recognizer 8% fast (M0, 2026-12-16).
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "TransPop captions",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: tapUIDString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        try check("AudioHardwareCreateAggregateDevice", AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID))
        if var frames = ioBufferFrames {
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            try check("setting the I/O buffer size",
                      AudioObjectSetPropertyData(aggregateID, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &frames))
        }
        var actualFrames: UInt32 = 0
        _ = Self.read(kAudioDevicePropertyBufferFrameSize, of: aggregateID, into: &actualFrames)
        ioBufferFrameSize = actualFrames

        let ratio = outputFormat.sampleRate / inputFormat.sampleRate
        let counters = counters
        try check("AudioDeviceCreateIOProcIDWithBlock", AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, queue) { _, input, _, _, _ in
            counters.callbacks += 1
            if counters.firstCallback == nil { counters.firstCallback = Date() }
            guard let source = AVAudioPCMBuffer(pcmFormat: inputFormat, bufferListNoCopy: input, deallocator: nil),
                  source.frameLength > 0 else {
                counters.empty += 1
                return
            }
            counters.inputFrames += Int(source.frameLength)
            let capacity = AVAudioFrameCount((Double(source.frameLength) * ratio).rounded(.up)) + 16
            guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }
            var consumed = false
            var error: NSError?
            let status = converter.convert(to: converted, error: &error) { _, inputStatus in
                if consumed {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                inputStatus.pointee = .haveData
                return source
            }
            guard status != .error, converted.frameLength > 0 else {
                counters.conversionFailures += 1
                return
            }
            counters.outputFrames += Int(converted.frameLength)
            onBuffer(converted)
        })
        try check("AudioDeviceStart", AudioDeviceStart(aggregateID, ioProcID))
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        ioProcID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    // MARK: - Processes

    struct Process: Sendable {
        let object: AudioObjectID
        let pid: pid_t
        let bundleID: String
        let playing: Bool
    }

    /// Every process Core Audio knows, with its bundle ID and whether it is playing sound now.
    static func processes() -> [Process] {
        var size: UInt32 = 0
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr else { return [] }
        return objects.map { object in
            var pid: pid_t = 0
            _ = read(kAudioProcessPropertyPID, of: object, into: &pid)
            var running: UInt32 = 0
            _ = read(kAudioProcessPropertyIsRunningOutput, of: object, into: &running)
            var bundleID: Unmanaged<CFString>?
            _ = read(kAudioProcessPropertyBundleID, of: object, into: &bundleID)
            return Process(object: object, pid: pid, bundleID: (bundleID?.takeRetainedValue() as String?) ?? "", playing: running != 0)
        }
    }

    // MARK: - Helpers

    private static func read<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, of object: AudioObjectID, into value: inout T) -> OSStatus {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
    }

    private func check(_ step: String, _ status: OSStatus) throws {
        guard status != noErr else { return }
        stop()
        throw TapError(step: step, status: status)
    }
}

nonisolated private func fourCC(_ status: OSStatus) -> String {
    let bytes = withUnsafeBytes(of: UInt32(bitPattern: status).bigEndian) { Array($0) }
    guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }) else { return "-" }
    return String(decoding: bytes, as: UTF8.self)
}
