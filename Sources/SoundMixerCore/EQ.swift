import Foundation

public enum EQ {
    public static let frequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let flat = [Double](repeating: 0, count: 10)
    public static let gainRange: ClosedRange<Double> = -12...12
    /// One-octave bandwidth.
    public static let q = 1.41

    public static func filters(for gains: [Double]) -> [Filter] {
        zip(frequencies, gains).compactMap { f, g in
            g == 0 ? nil : Filter(type: .peaking, frequency: f, gainDB: min(max(g, gainRange.lowerBound), gainRange.upperBound), q: q)
        }
    }

    public static func isFlat(_ gains: [Double]) -> Bool { gains.allSatisfy { $0 == 0 } }
}

public struct EQPreset: Identifiable, Equatable, Sendable {
    public let name: String
    public let category: String
    public let gains: [Double]
    public var id: String { name }
}

public enum EQPresets {
    public static let categories = ["General", "Music", "Voice", "Media", "Listening"]

    private static func p(_ category: String, _ name: String, _ gains: [Double]) -> EQPreset {
        EQPreset(name: name, category: category, gains: gains)
    }

    public static let all: [EQPreset] = [
        //                          32   64  125  250  500   1k   2k   4k   8k  16k
        p("General", "Flat",          EQ.flat),
        p("General", "Bass Boost",    [ 6,  5,  4,  2,  0,  0,  0,  0,  0,  0]),
        p("General", "Treble Boost",  [ 0,  0,  0,  0,  0,  1,  2,  4,  5,  6]),
        p("General", "Bass Reducer",  [-6, -5, -4, -2,  0,  0,  0,  0,  0,  0]),

        p("Music", "Rock",            [ 5,  4,  2,  0, -1, -1,  1,  3,  4,  4]),
        p("Music", "Pop",             [-1,  0,  2,  4,  4,  3,  1,  0, -1, -1]),
        p("Music", "Jazz",            [ 3,  2,  1,  2, -1, -1,  0,  1,  2,  3]),
        p("Music", "Classical",       [ 4,  3,  2,  1,  0,  0,  0,  1,  2,  3]),
        p("Music", "Electronic",      [ 5,  4,  1,  0, -2,  1,  0,  1,  4,  5]),

        p("Voice", "Vocal Boost",     [-2, -2, -1,  1,  3,  4,  4,  2,  1,  0]),
        p("Voice", "Podcast",         [-5, -3,  0,  2,  3,  3,  3,  2,  0, -2]),
        p("Voice", "Calls",           [-8, -6, -3,  0,  2,  3,  4,  3, -1, -4]),
        p("Voice", "De-ess",          [ 0,  0,  0,  0,  0,  0,  0, -2, -5, -2]),

        p("Media", "Movie",           [ 4,  4,  2,  0,  0,  1,  2,  2,  2,  2]),
        p("Media", "Gaming",          [ 2,  2,  0, -1,  0,  1,  3,  4,  3,  2]),
        p("Media", "Dialogue Clarity",[-4, -3, -2, -1,  1,  3,  4,  3,  1,  0]),

        p("Listening", "Late Night",  [-6, -4, -2,  0,  1,  2,  2,  1,  0, -1]),
        p("Listening", "Loudness",    [ 6,  4,  0,  0, -2,  0, -1, -4,  4,  1]),
        p("Listening", "Small Speakers", [-4, 0,  4,  3,  1,  0,  1,  2,  3,  2]),
        p("Listening", "Warm",        [ 2,  3,  3,  2,  0,  0, -1, -2, -3, -3]),
    ]

    public static func named(_ name: String) -> EQPreset? {
        all.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public static func matching(_ gains: [Double]) -> EQPreset? {
        all.first { $0.gains == gains }
    }
}
