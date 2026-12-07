import CoreAudio
import Foundation

enum Direction {
    case output, input
    var scope: AudioObjectPropertyScope {
        self == .output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput
    }
}

struct AudioDevice: Identifiable, Equatable {
    let id: AudioID
    let uid: String
    let name: String
    let transport: UInt32
    let hasInput: Bool
    let hasOutput: Bool

    static func all() -> [AudioDevice] {
        AudioID.system.ids(AudioID.address(kAudioHardwarePropertyDevices)).compactMap { id in
            guard let uid = id.string(AudioID.address(kAudioDevicePropertyDeviceUID)),
                  !uid.hasPrefix(aggregatePrefix),
                  id.value(AudioID.address(kAudioDevicePropertyIsHidden), default: UInt32(0)) == 0
            else { return nil }
            return AudioDevice(
                id: id, uid: uid,
                name: id.string(AudioID.address(kAudioObjectPropertyName)) ?? uid,
                transport: id.value(AudioID.address(kAudioDevicePropertyTransportType), default: UInt32(0)),
                hasInput: !id.streamChannels(kAudioObjectPropertyScopeInput).isEmpty,
                hasOutput: !id.streamChannels(kAudioObjectPropertyScopeOutput).isEmpty)
        }
    }

    static func defaultID(_ direction: Direction) -> AudioID {
        let selector = direction == .output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
        return AudioID.system.value(AudioID.address(selector), default: AudioID(0))
    }

    func makeDefault(_ direction: Direction) {
        let selector = direction == .output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
        AudioID.system.set(AudioID.address(selector), to: id)
    }

    var sampleRate: Double {
        id.value(AudioID.address(kAudioDevicePropertyNominalSampleRate), default: 48_000.0)
    }

    /// The main element if the device has a master control, otherwise the individual channels.
    private func elements(_ selector: AudioObjectPropertySelector, _ direction: Direction) -> [AudioObjectPropertyElement] {
        if id.has(AudioID.address(selector, direction.scope)) { return [kAudioObjectPropertyElementMain] }
        return [1, 2].filter { id.has(AudioID.address(selector, direction.scope, $0)) }
    }

    func volumeAddresses(_ direction: Direction) -> [AudioObjectPropertyAddress] {
        elements(kAudioDevicePropertyVolumeScalar, direction)
            .map { AudioID.address(kAudioDevicePropertyVolumeScalar, direction.scope, $0) }
    }

    func muteAddresses(_ direction: Direction) -> [AudioObjectPropertyAddress] {
        elements(kAudioDevicePropertyMute, direction)
            .map { AudioID.address(kAudioDevicePropertyMute, direction.scope, $0) }
    }

    /// nil when the device has no software volume (typical for HDMI/DisplayPort).
    func volume(_ direction: Direction) -> Double? {
        let a = volumeAddresses(direction)
        guard !a.isEmpty, a.contains(where: id.isSettable) else { return nil }
        // The louder channel, so a balance offset doesn't read as quieter than it is.
        return Double(a.map { id.value($0, default: Float32(0)) }.max() ?? 0)
    }

    func setVolume(_ v: Double, _ direction: Direction) {
        for a in volumeAddresses(direction) { id.set(a, to: Float32(min(max(v, 0), 1))) }
    }

    func isMuted(_ direction: Direction) -> Bool? {
        let a = muteAddresses(direction)
        guard let first = a.first, id.isSettable(first) else { return nil }
        return id.value(first, default: UInt32(0)) != 0
    }

    func setMuted(_ muted: Bool, _ direction: Direction) {
        for a in muteAddresses(direction) { id.set(a, to: UInt32(muted ? 1 : 0)) }
    }
}
