import Foundation

/// A headphone correction in the "ParametricEQ.txt" format used by jaakkopasanen/AutoEq
/// (and Equalizer APO).
public struct CorrectionProfile: Codable, Equatable, Sendable {
    public var name: String
    public var preampDB: Double
    public var filters: [Filter]

    public init(name: String, preampDB: Double, filters: [Filter]) {
        self.name = name
        self.preampDB = preampDB
        self.filters = filters
    }

    /// Returns nil if the text holds no usable filter.
    public static func parse(_ text: String, name: String) -> CorrectionProfile? {
        var preamp = 0.0
        var filters: [Filter] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let t = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let head = t.first?.lowercased() else { continue }
            if head == "preamp:", t.count > 1, let v = Double(t[1]), v.isFinite {
                preamp = min(max(v, -60), 12)
            } else if head == "filter", t.contains("ON") {
                func value(after key: String) -> Double? {
                    guard let i = t.firstIndex(of: key), i + 1 < t.count,
                          let v = Double(t[i + 1]), v.isFinite else { return nil }
                    return v
                }
                let type: FilterType
                if t.contains("PK") { type = .peaking }
                else if t.contains("LSC") || t.contains("LS") { type = .lowShelf }
                else if t.contains("HSC") || t.contains("HS") { type = .highShelf }
                else { continue }
                guard let fc = value(after: "Fc"), let gain = value(after: "Gain"),
                      fc > 0, abs(gain) <= 40 else { continue }
                let q = value(after: "Q") ?? 0.707
                guard q > 0 else { continue }
                filters.append(Filter(type: type, frequency: fc, gainDB: gain, q: q))
            }
        }
        guard !filters.isEmpty else { return nil }
        return CorrectionProfile(name: name, preampDB: preamp, filters: Array(filters.prefix(20)))
    }
}

public struct HeadphoneEntry: Identifiable, Equatable, Sendable {
    public let name: String
    /// Percent-encoded folder path relative to AutoEq's `results/`.
    public let path: String
    /// Who measured it and on which rig.
    public let source: String
    public var id: String { path }
}

public enum AutoEQIndex {
    public static let baseURL = "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/"

    /// Parses lines like `- [Name](./source/rig/Name) by source on rig`.
    public static func parse(_ markdown: String) -> [HeadphoneEntry] {
        markdown.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix("- ["),
                  let split = line.range(of: "](./"),
                  // Paths contain unencoded parentheses, so anchor on the last ") by ".
                  let end = line.range(of: ") by ", options: .backwards),
                  split.upperBound < end.lowerBound else { return nil }
            let name = String(line[line.index(line.startIndex, offsetBy: 3)..<split.lowerBound])
            return HeadphoneEntry(name: name,
                                  path: String(line[split.upperBound..<end.lowerBound]),
                                  source: String(line[end.upperBound...]))
        }
    }

    public static func profileURL(for entry: HeadphoneEntry) -> URL? {
        guard let decoded = entry.path.removingPercentEncoding,
              let folder = decoded.split(separator: "/").last,
              !decoded.split(separator: "/").contains("..") else { return nil }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: ";?#")
        let full = "\(decoded)/\(folder) ParametricEQ.txt"
        guard let encoded = full.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: baseURL + encoded)
    }

    /// Every word of the query must appear in the name.
    public static func search(_ entries: [HeadphoneEntry], query: String, limit: Int = 40) -> [HeadphoneEntry] {
        let words = query.split(separator: " ")
        guard !words.isEmpty else { return [] }
        var out: [HeadphoneEntry] = []
        for e in entries where words.allSatisfy({ e.name.localizedCaseInsensitiveContains($0) }) {
            out.append(e)
            if out.count == limit { break }
        }
        return out
    }
}
