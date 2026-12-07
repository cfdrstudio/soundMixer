import Foundation

/// `soundmixer://<action>?key=value`. Volumes are percentages.
public enum URLCommand: Equatable, Sendable {
    case setVolume(app: String, percent: Double)
    case stepVolume(app: String, delta: Double)
    case mute(app: String, MuteAction)
    case setEQ(app: String?, preset: String)
    case route(app: String, devices: [String])
    case reset(app: String)
    case setOutput(device: String)
    case setDeviceVolume(device: String?, percent: Double)
    case setInput(device: String)
    case setInputGain(device: String?, percent: Double)
    case setDisplayVolume(percent: Double)

    public enum MuteAction: Equatable, Sendable { case mute, unmute, toggle }

    public static let scheme = "soundmixer"

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let action = parts.host?.lowercased() else { return nil }
        let items = parts.queryItems ?? []
        func all(_ key: String) -> [String] {
            items.filter { $0.name == key }.compactMap(\.value).filter { !$0.isEmpty }
        }
        func one(_ key: String) -> String? { all(key).first }
        func number(_ key: String, _ range: ClosedRange<Double>) -> Double? {
            guard let s = one(key), let v = Double(s), v.isFinite else { return nil }
            return min(max(v, range.lowerBound), range.upperBound)
        }

        switch action {
        case "set-volume":
            guard let a = one("app"), let v = number("volume", 0...400) else { return nil }
            self = .setVolume(app: a, percent: v)
        case "step-volume":
            guard let a = one("app"), let v = number("delta", -400...400) else { return nil }
            self = .stepVolume(app: a, delta: v)
        case "mute", "unmute", "toggle-mute":
            guard let a = one("app") else { return nil }
            self = .mute(app: a, action == "mute" ? .mute : action == "unmute" ? .unmute : .toggle)
        case "set-eq":
            guard let p = one("preset") else { return nil }
            self = .setEQ(app: one("app"), preset: p)
        case "route":
            guard let a = one("app") else { return nil }
            self = .route(app: a, devices: all("device"))
        case "reset":
            guard let a = one("app") else { return nil }
            self = .reset(app: a)
        case "set-output":
            guard let d = one("device") else { return nil }
            self = .setOutput(device: d)
        case "set-device-volume":
            guard let v = number("volume", 0...100) else { return nil }
            self = .setDeviceVolume(device: one("device"), percent: v)
        case "set-input":
            guard let d = one("device") else { return nil }
            self = .setInput(device: d)
        case "set-input-gain":
            guard let v = number("gain", 0...100) else { return nil }
            self = .setInputGain(device: one("device"), percent: v)
        case "set-display-volume":
            guard let v = number("volume", 0...100) else { return nil }
            self = .setDisplayVolume(percent: v)
        default:
            return nil
        }
    }
}
