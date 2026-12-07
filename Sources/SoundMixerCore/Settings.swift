import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public static let maxVolume = 4.0

    public var name: String
    public var volume: Double = 1
    public var muted = false
    public var eq = EQ.flat
    /// Output device UIDs. Empty means "follow the system default".
    public var outputUIDs: [String] = []
    public var pinned = false

    public init(name: String) { self.name = name }

    /// True when the app's audio can be left completely alone.
    public var isPassthrough: Bool {
        volume == 1 && !muted && EQ.isFlat(eq) && outputUIDs.isEmpty
    }
}

public struct DeviceSettings: Codable, Equatable, Sendable {
    public var name: String
    public var volume: Double?
    public var muted: Bool?
    public var correction: CorrectionProfile?
    public var correctionEnabled = true

    public init(name: String) { self.name = name }

    public var activeCorrection: CorrectionProfile? { correctionEnabled ? correction : nil }
}

public struct Settings: Codable, Equatable, Sendable {
    public var apps: [String: AppSettings] = [:]      // keyed by bundle identifier
    public var devices: [String: DeviceSettings] = [:]  // keyed by device UID
    public var systemEQ = EQ.flat
    /// Output device UIDs, most preferred first.
    public var outputPriority: [String] = []
    public var autoSwitchOutput = false
    public var allowAutomation = true

    public init() {}

    /// Tolerates missing keys so that adding a setting never discards the user's file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apps = try c.decodeIfPresent([String: AppSettings].self, forKey: .apps) ?? [:]
        devices = try c.decodeIfPresent([String: DeviceSettings].self, forKey: .devices) ?? [:]
        systemEQ = try c.decodeIfPresent([Double].self, forKey: .systemEQ) ?? EQ.flat
        outputPriority = try c.decodeIfPresent([String].self, forKey: .outputPriority) ?? []
        autoSwitchOutput = try c.decodeIfPresent(Bool.self, forKey: .autoSwitchOutput) ?? false
        allowAutomation = try c.decodeIfPresent(Bool.self, forKey: .allowAutomation) ?? true
    }
}

public enum Routing {
    /// The devices an app should play on: its connected choices, else the default.
    public static func targets(chosen: [String], connected: Set<String>, defaultUID: String?) -> [String] {
        let live = chosen.filter(connected.contains)
        if !live.isEmpty { return live }
        return defaultUID.map { [$0] } ?? []
    }

    public static func preferredOutput(priority: [String], connected: Set<String>) -> String? {
        priority.first(where: connected.contains)
    }
}
