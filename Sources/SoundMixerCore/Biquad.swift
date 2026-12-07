import Foundation

public enum FilterType: String, Codable, Sendable {
    case peaking, lowShelf, highShelf
}

public struct Filter: Codable, Equatable, Sendable {
    public var type: FilterType
    public var frequency: Double
    public var gainDB: Double
    public var q: Double

    public init(type: FilterType, frequency: Double, gainDB: Double, q: Double) {
        self.type = type
        self.frequency = frequency
        self.gainDB = gainDB
        self.q = q
    }
}

/// Normalised biquad coefficients (a0 == 1), from the RBJ Audio EQ Cookbook.
public struct Biquad: Equatable, Sendable {
    public var b0, b1, b2, a1, a2: Float

    public static let identity = Biquad(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)

    public init(b0: Float, b1: Float, b2: Float, a1: Float, a2: Float) {
        self.b0 = b0; self.b1 = b1; self.b2 = b2; self.a1 = a1; self.a2 = a2
    }

    public init(_ f: Filter, sampleRate: Double) {
        // A filter at or above Nyquist is unstable or meaningless at this sample rate.
        guard sampleRate > 0, f.frequency > 0, f.frequency < sampleRate * 0.49, f.q > 0, f.gainDB != 0 else {
            self = .identity
            return
        }
        let A = pow(10, f.gainDB / 40)
        let w0 = 2 * Double.pi * f.frequency / sampleRate
        let cw = cos(w0)
        let alpha = sin(w0) / (2 * f.q)
        let b0, b1, b2, a0, a1, a2: Double
        switch f.type {
        case .peaking:
            b0 = 1 + alpha * A
            b1 = -2 * cw
            b2 = 1 - alpha * A
            a0 = 1 + alpha / A
            a1 = -2 * cw
            a2 = 1 - alpha / A
        case .lowShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) - (A - 1) * cw + s)
            b1 = 2 * A * ((A - 1) - (A + 1) * cw)
            b2 = A * ((A + 1) - (A - 1) * cw - s)
            a0 = (A + 1) + (A - 1) * cw + s
            a1 = -2 * ((A - 1) + (A + 1) * cw)
            a2 = (A + 1) + (A - 1) * cw - s
        case .highShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) + (A - 1) * cw + s)
            b1 = -2 * A * ((A - 1) + (A + 1) * cw)
            b2 = A * ((A + 1) + (A - 1) * cw - s)
            a0 = (A + 1) - (A - 1) * cw + s
            a1 = 2 * ((A - 1) - (A + 1) * cw)
            a2 = (A + 1) - (A - 1) * cw - s
        }
        self.init(b0: Float(b0 / a0), b1: Float(b1 / a0), b2: Float(b2 / a0),
                  a1: Float(a1 / a0), a2: Float(a2 / a0))
    }

    /// Magnitude response in dB at `frequency`.
    public func magnitudeDB(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        func power(_ c0: Double, _ c1: Double, _ c2: Double) -> Double {
            let re = c0 + c1 * cos(w) + c2 * cos(2 * w)
            let im = -(c1 * sin(w) + c2 * sin(2 * w))
            return re * re + im * im
        }
        return 10 * log10(power(Double(b0), Double(b1), Double(b2)) / power(1, Double(a1), Double(a2)))
    }
}
