import AVFoundation
import CoreAudio
import os

/// Peak level of one input device. Runs only while the user is watching it.
final class InputMeter: ObservableObject {
    @Published private(set) var level: Float = 0
    @Published private(set) var deviceUID: String?
    @Published private(set) var denied = false

    private var deviceID = AudioID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var timer: Timer?
    private let peak = OSAllocatedUnfairLock(initialState: Float(0))
    private let queue = DispatchQueue(label: "au.cfdr.soundmixer.meter")

    func toggle(_ device: AudioDevice) {
        if deviceUID == device.uid { return stop() }
        stop()
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
                self.denied = !granted
                if granted { self.start(device) }
            }
        }
    }

    private func start(_ device: AudioDevice) {
        stop()
        let peak = peak
        let err = AudioDeviceCreateIOProcIDWithBlock(&ioProcID, device.id, queue) { _, input, _, _, _ in
            var m: Float = 0
            for b in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let d = b.mData else { continue }
                let p = d.assumingMemoryBound(to: Float.self)
                for i in 0..<Int(b.mDataByteSize) / MemoryLayout<Float>.size { m = max(m, abs(p[i])) }
            }
            let sampled = m
            peak.withLock { $0 = max($0, sampled) }
        }
        guard err == noErr, AudioDeviceStart(device.id, ioProcID) == noErr else { return stop() }
        deviceID = device.id
        deviceUID = device.uid
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 20, repeats: true) { [weak self] _ in
            guard let self else { return }
            let p = self.peak.withLock { v in defer { v = 0 }; return v }
            self.level = max(min(p, 1), self.level * 0.8)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let ioProcID, deviceID != kAudioObjectUnknown {
            AudioDeviceStop(deviceID, ioProcID)
            AudioDeviceDestroyIOProcID(deviceID, ioProcID)
        }
        ioProcID = nil
        deviceID = AudioID(kAudioObjectUnknown)
        deviceUID = nil
        level = 0
    }
}
