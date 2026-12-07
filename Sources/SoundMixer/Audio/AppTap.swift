import CoreAudio
import Foundation
import SoundMixerCore

/// Captures one app's audio with a process tap (muting its normal playback), processes it,
/// and plays it on one or more devices through a private aggregate device.
final class AppTap {
    struct Signature: Equatable {
        var processIDs: [AudioID]
        var outputUIDs: [String]
        var sampleRates: [Double]
    }

    struct Failure: LocalizedError {
        let step: String
        let status: OSStatus
        var errorDescription: String? { "\(step) failed (\(status))" }
    }

    /// Where one output device's channels sit in the aggregate's output buffer list.
    private struct Destination {
        let buffer: Int
        let dsp: DSPProcessor
    }

    let signature: Signature
    private(set) var sampleRate: Double = 48_000
    private(set) var processors: [String: DSPProcessor] = [:]  // by output device UID

    private var tapID = AudioID(kAudioObjectUnknown)
    private var aggregateID = AudioID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "au.cfdr.soundmixer.io", qos: .userInteractive)

    init(name: String, signature: Signature, outputs: [AudioDevice]) throws {
        self.signature = signature
        do { try start(name: name, outputs: outputs) }
        catch { stop(); throw error }
    }

    deinit { stop() }

    private func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw Failure(step: step, status: status) }
    }

    private func start(name: String, outputs: [AudioDevice]) throws {
        let description = CATapDescription(stereoMixdownOfProcesses: signature.processIDs)
        description.uuid = UUID()
        description.name = "SoundMixer: \(name)"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(description, &tapID), "Creating the audio tap")

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceUIDKey: aggregatePrefix + description.uuid.uuidString,
            kAudioAggregateDeviceNameKey: "SoundMixer \(name)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: outputs[0].uid,
            kAudioAggregateDeviceSubDeviceListKey: outputs.enumerated().map { i, device in
                [kAudioSubDeviceUIDKey: device.uid, kAudioSubDeviceDriftCompensationKey: i == 0 ? 0 : 1] as [String: Any]
            },
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: 1] as [String: Any]
            ],
        ]
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID), "Creating the output device")
        sampleRate = aggregateID.value(AudioID.address(kAudioDevicePropertyNominalSampleRate), default: outputs[0].sampleRate)

        // Output buffers appear in sub-device order, one per stream.
        var destinations: [Destination] = []
        var buffer = 0
        for device in outputs {
            let streams = device.id.streamChannels(kAudioObjectPropertyScopeOutput)
            let dsp = DSPProcessor()
            processors[device.uid] = dsp
            if !streams.isEmpty { destinations.append(Destination(buffer: buffer, dsp: dsp)) }
            buffer += streams.count
        }

        let format = tapID.value(AudioID.address(kAudioTapPropertyFormat), default: AudioStreamBasicDescription())
        let planar = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0

        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, queue) { _, input, _, output, _ in
            Self.render(input: input, output: output, planar: planar, destinations: destinations)
        }, "Creating the IO callback")
    }

    private static func render(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>,
                               planar: Bool, destinations: [Destination]) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        for b in outputs { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }

        // Any inputs of the sub-devices come first; the tap's buffers are last.
        let inL, inR: UnsafePointer<Float>
        let inStride, inFrames: Int
        let sample = MemoryLayout<Float>.size
        if planar {
            guard inputs.count >= 2, let l = inputs[inputs.count - 2].mData, let r = inputs[inputs.count - 1].mData else { return }
            inL = UnsafePointer(l.assumingMemoryBound(to: Float.self))
            inR = UnsafePointer(r.assumingMemoryBound(to: Float.self))
            inStride = 1
            inFrames = Int(inputs[inputs.count - 1].mDataByteSize) / sample
        } else {
            guard inputs.count >= 1, let data = inputs[inputs.count - 1].mData else { return }
            let channels = Int(inputs[inputs.count - 1].mNumberChannels)
            guard channels > 0 else { return }
            let p = data.assumingMemoryBound(to: Float.self)
            inL = UnsafePointer(p)
            inR = UnsafePointer(channels > 1 ? p + 1 : p)
            inStride = channels
            inFrames = Int(inputs[inputs.count - 1].mDataByteSize) / (sample * channels)
        }

        for destination in destinations where destination.buffer < outputs.count {
            let b = outputs[destination.buffer]
            let channels = Int(b.mNumberChannels)
            guard channels > 0, let data = b.mData else { continue }
            let out = data.assumingMemoryBound(to: Float.self)
            let frames = min(inFrames, Int(b.mDataByteSize) / (sample * channels))
            // A device with one stream per channel puts the right channel in the next buffer.
            var right: UnsafeMutablePointer<Float>? = channels > 1 ? out + 1 : nil
            var stride = channels
            if channels == 1, destination.buffer + 1 < outputs.count,
               !destinations.contains(where: { $0.buffer == destination.buffer + 1 }),
               outputs[destination.buffer + 1].mNumberChannels == 1,
               let next = outputs[destination.buffer + 1].mData {
                right = next.assumingMemoryBound(to: Float.self)
                stride = 1
            }
            destination.dsp.process(inL: inL, inR: inR, inStride: inStride,
                                    outL: out, outR: right, outStride: stride, frames: frames)
        }
    }

    /// Call once the processors hold their parameters, so no unprocessed audio escapes.
    func run() throws {
        try check(AudioDeviceStart(aggregateID, ioProcID), "Starting playback")
    }

    func stop() {
        if let ioProcID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioID(kAudioObjectUnknown)
        }
    }
}
