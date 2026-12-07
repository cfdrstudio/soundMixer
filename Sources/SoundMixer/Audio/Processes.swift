import AppKit
import CoreAudio

/// All the audio processes belonging to one user-facing app (browsers play from helpers).
struct AudioApp: Equatable {
    let bundleID: String
    let name: String
    var processIDs: [AudioID]
    var isPlaying: Bool
}

enum AudioProcesses {
    private typealias Responsible = @convention(c) (pid_t) -> pid_t

    /// Private but long-stable libsystem call that maps a helper to the app that owns it.
    private static let responsible: Responsible? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: Responsible.self)
    }()

    static func objectIDs() -> [AudioID] {
        AudioID.system.ids(AudioID.address(kAudioHardwarePropertyProcessObjectList))
    }

    static func snapshot() -> [String: AudioApp] {
        var apps: [String: AudioApp] = [:]
        for object in objectIDs() {
            let pid = object.value(AudioID.address(kAudioProcessPropertyPID), default: pid_t(-1))
            guard pid > 0, pid != getpid(), let owner = owningApp(of: pid), let bundleID = owner.bundleIdentifier,
                  bundleID != Bundle.main.bundleIdentifier else { continue }
            let playing = object.value(AudioID.address(kAudioProcessPropertyIsRunningOutput), default: UInt32(0)) != 0
            var app = apps[bundleID] ?? AudioApp(bundleID: bundleID, name: owner.localizedName ?? bundleID,
                                                 processIDs: [], isPlaying: false)
            app.processIDs.append(object)
            app.isPlaying = app.isPlaying || playing
            apps[bundleID] = app
        }
        for key in apps.keys { apps[key]?.processIDs.sort() }
        return apps
    }

    private static func owningApp(of pid: pid_t) -> NSRunningApplication? {
        for candidate in [responsible?(pid) ?? pid, pid] where candidate > 0 {
            if let app = NSRunningApplication(processIdentifier: candidate),
               app.bundleIdentifier != nil, app.activationPolicy != .prohibited {
                return app
            }
        }
        return nil
    }
}
