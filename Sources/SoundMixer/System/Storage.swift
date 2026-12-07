import Foundation
import SoundMixerCore

enum Storage {
    static let directory: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SoundMixer", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static var settingsURL: URL { directory.appendingPathComponent("settings.json") }

    static func load() -> Settings {
        guard let data = try? Data(contentsOf: settingsURL) else { return Settings() }
        do { return try JSONDecoder().decode(Settings.self, from: data) }
        catch {
            // Keep the unreadable file rather than overwriting it with defaults.
            let backup = directory.appendingPathComponent("settings.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: settingsURL, to: backup)
            log.error("Settings unreadable, moved to \(backup.path, privacy: .public)")
            return Settings()
        }
    }

    static func save(_ settings: Settings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try encoder.encode(settings).write(to: settingsURL, options: .atomic) }
        catch { log.error("Saving settings failed: \(error.localizedDescription, privacy: .public)") }
    }
}
