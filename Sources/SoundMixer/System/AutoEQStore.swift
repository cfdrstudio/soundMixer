import Foundation
import SoundMixerCore

/// Downloads the AutoEq headphone list and individual profiles on demand.
/// Nothing about the user is sent: these are plain GETs of public files.
@MainActor
final class AutoEQStore: ObservableObject {
    @Published private(set) var entries: [HeadphoneEntry] = []
    @Published private(set) var loading = false
    @Published var error: String?

    private var cacheURL: URL { Storage.directory.appendingPathComponent("autoeq-index.md") }

    func load(refresh: Bool = false) async {
        guard !loading, refresh || entries.isEmpty else { return }
        loading = true
        defer { loading = false }
        error = nil
        if !refresh, let cached = try? String(contentsOf: cacheURL, encoding: .utf8) {
            entries = AutoEQIndex.parse(cached)
            if !entries.isEmpty { return }
        }
        do {
            let text = try await fetch(URL(string: AutoEQIndex.baseURL + "INDEX.md")!)
            let parsed = AutoEQIndex.parse(text)
            guard !parsed.isEmpty else { throw URLError(.cannotParseResponse) }
            entries = parsed
            try? text.write(to: cacheURL, atomically: true, encoding: .utf8)
        } catch {
            self.error = "Couldn't download the headphone list: \(error.localizedDescription)"
        }
    }

    func profile(for entry: HeadphoneEntry) async -> CorrectionProfile? {
        error = nil
        do {
            guard let url = AutoEQIndex.profileURL(for: entry) else { throw URLError(.badURL) }
            guard let p = CorrectionProfile.parse(try await fetch(url), name: entry.name) else {
                throw URLError(.cannotParseResponse)
            }
            return p
        } catch {
            self.error = "Couldn't download that profile: \(error.localizedDescription)"
            return nil
        }
    }

    private func fetch(_ url: URL) async throws -> String {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 5_000_000,
              let text = String(data: data, encoding: .utf8) else { throw URLError(.badServerResponse) }
        return text
    }
}
