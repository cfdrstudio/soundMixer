import CoreAudio
import Foundation
import os

let log = Logger(subsystem: "au.cfdr.soundmixer", category: "audio")

/// UID prefix of the private aggregate devices this app creates.
let aggregatePrefix = "au.cfdr.soundmixer.agg."

typealias AudioID = AudioObjectID

extension AudioID {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    func has(_ a: AudioObjectPropertyAddress) -> Bool {
        var a = a
        return AudioObjectHasProperty(self, &a)
    }

    func isSettable(_ a: AudioObjectPropertyAddress) -> Bool {
        var a = a
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(self, &a)
            && AudioObjectIsPropertySettable(self, &a, &settable) == noErr && settable.boolValue
    }

    func value<T>(_ a: AudioObjectPropertyAddress, default def: T) -> T {
        var a = a
        var out = def
        var size = UInt32(MemoryLayout<T>.size)
        let err = withUnsafeMutablePointer(to: &out) {
            AudioObjectGetPropertyData(self, &a, 0, nil, &size, $0)
        }
        return err == noErr ? out : def
    }

    @discardableResult
    func set<T>(_ a: AudioObjectPropertyAddress, to value: T) -> Bool {
        var a = a
        var value = value
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectSetPropertyData(self, &a, 0, nil, UInt32(MemoryLayout<T>.size), $0)
        } == noErr
    }

    func string(_ a: AudioObjectPropertyAddress) -> String? {
        var a = a
        var out: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(self, &a, 0, nil, &size, &out) == noErr else { return nil }
        return out?.takeRetainedValue() as String?
    }

    func ids(_ a: AudioObjectPropertyAddress) -> [AudioID] {
        var a = a
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var out = [AudioID](repeating: 0, count: Int(size) / MemoryLayout<AudioID>.size)
        guard AudioObjectGetPropertyData(self, &a, 0, nil, &size, &out) == noErr else { return [] }
        return Array(out.prefix(Int(size) / MemoryLayout<AudioID>.size))
    }

    /// Channel count of each stream in the given scope.
    func streamChannels(_ scope: AudioObjectPropertyScope) -> [Int] {
        var a = Self.address(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(self, &a, 0, nil, &size, raw) == noErr else { return [] }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.map { Int($0.mNumberChannels) }.filter { $0 > 0 }
    }
}

/// A property listener that is removed when released. Fires on the main queue.
final class PropertyListener {
    private let object: AudioID
    private var address: AudioObjectPropertyAddress
    private let block: AudioObjectPropertyListenerBlock

    init(_ object: AudioID, _ address: AudioObjectPropertyAddress, _ handler: @escaping () -> Void) {
        self.object = object
        self.address = address
        self.block = { _, _ in handler() }
        AudioObjectAddPropertyListenerBlock(object, &self.address, .main, block)
    }

    deinit {
        AudioObjectRemovePropertyListenerBlock(object, &address, .main, block)
    }
}
