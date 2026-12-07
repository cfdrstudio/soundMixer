import Foundation
import IOKit
import SoundMixerCore

/// Speaker volume of external displays over DDC/CI (Apple silicon).
/// Uses the private IOAVService I2C calls; there is no public equivalent.
final class DisplaySpeakers: ObservableObject {
    struct Display: Identifiable {
        let id: Int
        let name: String
        var volume: Double  // 0...1
        var maximum: UInt16
        /// false when the display never answered a read, so the slider position is a guess.
        var readable: Bool
        fileprivate let service: CFTypeRef
    }

    @Published private(set) var displays: [Display] = []

    private typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }
    }
    private static let create = symbol("IOAVServiceCreateWithService", Create.self)
    private static let write = symbol("IOAVServiceWriteI2C", Transfer.self)
    private static let read = symbol("IOAVServiceReadI2C", Transfer.self)

    /// DDC is slow and must not overlap.
    private let queue = DispatchQueue(label: "au.cfdr.soundmixer.ddc")
    private var latest: [Int: Double] = [:]  // main thread only

    func refresh() {
        queue.async {
            let found = Self.scan()
            DispatchQueue.main.async { self.displays = found }
        }
    }

    func setVolume(_ volume: Double, display id: Int) {
        guard let i = displays.firstIndex(where: { $0.id == id }) else { return }
        let v = min(max(volume, 0), 1)
        displays[i].volume = v
        let display = displays[i]
        let pending = latest[id] != nil
        latest[id] = v
        if pending { return }  // the queued write will pick up this value
        queue.async {
            let value = DispatchQueue.main.sync { self.latest.removeValue(forKey: id) ?? v }
            Self.send(DDC.setPacket(code: DDC.volumeCode, value: UInt16(value * Double(display.maximum))), to: display.service)
        }
    }

    @discardableResult
    private static func send(_ packet: [UInt8], to service: CFTypeRef) -> Bool {
        guard let write else { return false }
        var data = packet
        var ok = false
        for _ in 0..<2 {  // displays often drop the first message
            usleep(10_000)
            ok = write(service, 0x37, 0x51, &data, UInt32(data.count)) == KERN_SUCCESS || ok
        }
        return ok
    }

    private static func readVolume(_ service: CFTypeRef) -> (current: UInt16, maximum: UInt16)? {
        guard let read else { return nil }
        for _ in 0..<3 {
            guard send(DDC.getPacket(code: DDC.volumeCode), to: service) else { continue }
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 11)
            if read(service, 0x37, 0, &reply, 11) == KERN_SUCCESS,
               let v = DDC.parseReply(reply, code: DDC.volumeCode) {
                return v
            }
        }
        return nil
    }

    private static func scan() -> [Display] {
        guard let create else { return [] }
        var iterator = io_iterator_t()
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        guard IORegistryEntryCreateIterator(root, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        func property(_ entry: io_service_t, _ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }

        var out: [Display] = []
        var lastName: String?  // the framebuffer node naming a display precedes its AV service
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            if let attributes = property(entry, "DisplayAttributes") as? [String: Any],
               let product = attributes["ProductAttributes"] as? [String: Any],
               let name = product["ProductName"] as? String {
                lastName = name
            }
            var buffer = [CChar](repeating: 0, count: 128)
            IOObjectGetClass(entry, &buffer)
            guard String(cString: buffer) == "DCPAVServiceProxy",
                  property(entry, "Location") as? String == "External",
                  let service = create(kCFAllocatorDefault, entry)?.takeRetainedValue() else { continue }
            let value = readVolume(service)
            out.append(Display(id: out.count,
                               name: lastName ?? "External display \(out.count + 1)",
                               volume: value.map { Double($0.current) / Double($0.maximum) } ?? 0.5,
                               maximum: value?.maximum ?? 100,
                               readable: value != nil,
                               service: service))
            lastName = nil
        }
        return out
    }
}
