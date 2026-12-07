import Foundation
import os

/// Stereo gain + biquad cascade + soft limiter.
/// `update` is called from the main thread, `process` from the audio IO thread.
/// The IO thread never blocks or allocates: it only try-locks to pick up new parameters.
public final class DSPProcessor: @unchecked Sendable {
    public static let maxFilters = 32

    private struct Params {
        var gain: Float = 1
        var count: Int = 0
    }

    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private let pendingCoefficients: UnsafeMutablePointer<Biquad>
    private let activeCoefficients: UnsafeMutablePointer<Biquad>
    private let state: UnsafeMutablePointer<Float>  // 4 per filter: z1L z2L z1R z2R
    private var pending = Params()
    private var active = Params()
    private var dirty = false
    private var rampGain: Float = 1
    private var primed = false

    public init() {
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        pendingCoefficients = .allocate(capacity: Self.maxFilters)
        pendingCoefficients.initialize(repeating: .identity, count: Self.maxFilters)
        activeCoefficients = .allocate(capacity: Self.maxFilters)
        activeCoefficients.initialize(repeating: .identity, count: Self.maxFilters)
        state = .allocate(capacity: Self.maxFilters * 4)
        state.initialize(repeating: 0, count: Self.maxFilters * 4)
    }

    deinit {
        lock.deallocate()
        pendingCoefficients.deallocate()
        activeCoefficients.deallocate()
        state.deallocate()
    }

    public func update(gain: Float, filters: [Biquad]) {
        let used = filters.filter { $0 != .identity }.prefix(Self.maxFilters)
        os_unfair_lock_lock(lock)
        for (i, f) in used.enumerated() { pendingCoefficients[i] = f }
        pending = Params(gain: gain, count: used.count)
        dirty = true
        os_unfair_lock_unlock(lock)
    }

    private func pickUpParameters() {
        guard os_unfair_lock_trylock(lock) else { return }
        if dirty {
            if pending.count != active.count {
                state.update(repeating: 0, count: Self.maxFilters * 4)
            }
            activeCoefficients.update(from: pendingCoefficients, count: pending.count)
            active = pending
            dirty = false
            if !primed { rampGain = active.gain; primed = true }
        }
        os_unfair_lock_unlock(lock)
    }

    /// Processes `frames` frames. Strides are in samples (2 for interleaved stereo).
    /// Pass `outR == nil` for a mono destination; the two channels are averaged.
    public func process(inL: UnsafePointer<Float>, inR: UnsafePointer<Float>, inStride: Int,
                        outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>?, outStride: Int,
                        frames: Int) {
        pickUpParameters()
        guard frames > 0 else { return }
        let target = active.gain
        let step = (target - rampGain) / Float(frames)
        var gain = rampGain
        let count = active.count
        // Untouched or merely attenuated audio must stay bit-exact, so limit only when it can clip.
        let limit = count > 0 || max(target, rampGain) > 1

        for n in 0..<frames {
            gain += step
            var l = inL[n * inStride] * gain
            var r = inR[n * inStride] * gain
            for i in 0..<count {
                let c = activeCoefficients[i]
                let s = state + i * 4
                let yl = c.b0 * l + s[0]
                s[0] = c.b1 * l - c.a1 * yl + s[1]
                s[1] = c.b2 * l - c.a2 * yl
                let yr = c.b0 * r + s[2]
                s[2] = c.b1 * r - c.a1 * yr + s[3]
                s[3] = c.b2 * r - c.a2 * yr
                l = yl
                r = yr
            }
            if limit {
                l = Self.softLimit(l)
                r = Self.softLimit(r)
            }
            if let outR {
                outL[n * outStride] = l
                outR[n * outStride] = r
            } else {
                outL[n * outStride] = (l + r) * 0.5
            }
        }
        rampGain = target
        // A NaN would otherwise stay in the filter memory forever.
        for i in 0..<(count * 4) where !state[i].isFinite {
            state.update(repeating: 0, count: Self.maxFilters * 4)
            break
        }
    }

    @inline(__always)
    public static func softLimit(_ x: Float) -> Float {
        let knee: Float = 0.9
        let a = abs(x)
        if a <= knee { return x }
        let y = knee + (1 - knee) * tanhf((a - knee) / (1 - knee))
        return x < 0 ? -y : y
    }
}
