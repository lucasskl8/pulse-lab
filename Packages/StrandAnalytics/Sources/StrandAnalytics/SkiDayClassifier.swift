import Foundation

// SkiDayClassifier.swift — Pulse Lab: split a ski day into runs, chairlifts, stops and breaks.
//
// Pure / headless: no I/O, no clock. All timestamps are unix SECONDS. NOT medical advice.
//
// Strap-only method (validated on one real WHOOP 5.0 ski day, 13 Dec 2026: 29 runs, 17 lifts,
// lunch break found):
//   1. Cut the day into fixed windows (default 30 s) and average the strap's dynamic acceleration
//      (gravity removed, in g) in each one. A window is MOVING when that mean is above
//      `movingThresholdG` (default 0.35 g), otherwise STILL.
//   2. Smooth the labels with a centred majority vote over `smoothingWindows` windows (default 5),
//      so one quiet window in the middle of a run doesn't split it.
//   3. Join consecutive windows with the same label into segments and name them:
//        MOVING  >= minRunSeconds (90 s)                       -> run
//        MOVING  shorter                                       -> run (kept, but `isShort`)
//        STILL   liftMinSeconds...liftMaxSeconds (3-15 min), fewer than `liftMaxSteps` steps -> lift
//        STILL   longer than liftMaxSeconds, or with many steps -> breakTime (lunch, queue + walk)
//        STILL   shorter than liftMinSeconds                   -> stop
//
// Optional GPS refinement (phone): when altitude samples cover a STILL segment and it climbed at
// least `liftMinClimbMeters` (default 30 m), it is a lift whatever its length. When a MOVING segment
// climbed that much it is relabelled `walkOrDragLift` (skating uphill, a T-bar, walking up).
// Speed comes only from GPS, so `maxSpeedMps` is nil without it.

public struct SkiMotionSample: Equatable, Sendable {
    public let ts: Int
    /// Dynamic (gravity-removed) acceleration magnitude in g, as the strap reports it. nil when the
    /// strap or row has none (WHOOP 4.0); such seconds simply don't count toward a window's mean.
    public let dynAccelG: Double?
    public init(ts: Int, dynAccelG: Double?) { self.ts = ts; self.dynAccelG = dynAccelG }
}

public struct SkiHRSample: Equatable, Sendable {
    public let ts: Int
    public let bpm: Int
    public init(ts: Int, bpm: Int) { self.ts = ts; self.bpm = bpm }
}

public struct SkiStepSample: Equatable, Sendable {
    public let ts: Int
    /// Cumulative step counter, as stored by the strap (it only goes up within a day).
    public let counter: Int
    public init(ts: Int, counter: Int) { self.ts = ts; self.counter = counter }
}

public struct SkiGPSSample: Equatable, Sendable {
    public let ts: Int
    public let altitudeM: Double?
    /// GPS Doppler speed in m/s; nil or negative means invalid.
    public let speedMps: Double?
    public init(ts: Int, altitudeM: Double?, speedMps: Double?) {
        self.ts = ts; self.altitudeM = altitudeM; self.speedMps = speedMps
    }
}

public enum SkiState: String, Equatable, Sendable, CaseIterable {
    case run, lift, walkOrDragLift, stop, breakTime
}

public struct SkiSegment: Equatable, Sendable {
    public let state: SkiState
    public let startSec: Int
    public let endSec: Int
    public let avgBpm: Int?
    public let maxBpm: Int?
    public let steps: Int
    /// Net altitude change over the segment (m), when GPS covered it.
    public let climbMeters: Double?
    /// Highest believable GPS speed held for at least 2 s (m/s), when GPS covered it.
    public let maxSpeedMps: Double?
    public var durationSec: Int { endSec - startSec }
    /// A run shorter than the configured minimum (a skate across a flat, a few turns).
    public let isShort: Bool
}

public struct SkiDaySummary: Equatable, Sendable {
    public let runs: Int
    public let lifts: Int
    public let runSeconds: Int
    public let liftSeconds: Int
    public let breakSeconds: Int
    public let avgRunBpm: Int?
    public let avgLiftBpm: Int?
    public let maxBpm: Int?
    public let maxSpeedMps: Double?
    public let verticalDownMeters: Double?
}

public struct SkiDayClassifier: Sendable {
    public var windowSeconds = 30
    public var movingThresholdG = 0.35
    public var smoothingWindows = 5
    public var minRunSeconds = 90
    public var liftMinSeconds = 180
    public var liftMaxSeconds = 900
    public var liftMaxSteps = 60
    public var liftMinClimbMeters = 30.0
    /// GPS speeds above this (m/s) are thrown out as glitches. 41.7 m/s = 150 km/h.
    public var maxBelievableSpeedMps = 41.7

    public init() {}

    public func classify(start: Int, end: Int,
                         motion: [SkiMotionSample],
                         heartRate: [SkiHRSample],
                         steps: [SkiStepSample] = [],
                         gps: [SkiGPSSample] = []) -> [SkiSegment] {
        guard end > start, windowSeconds > 0 else { return [] }
        let n = (end - start + windowSeconds - 1) / windowSeconds

        // 1. Mean dynamic acceleration per window.
        var sum = [Double](repeating: 0, count: n)
        var cnt = [Int](repeating: 0, count: n)
        for s in motion where s.ts >= start && s.ts < end {
            guard let g = s.dynAccelG, g.isFinite else { continue }
            let i = (s.ts - start) / windowSeconds
            sum[i] += g; cnt[i] += 1
        }
        let raw: [Bool] = (0..<n).map { cnt[$0] > 0 && sum[$0] / Double(cnt[$0]) > movingThresholdG }

        // 2. Centred majority smoothing.
        let half = max(0, smoothingWindows / 2)
        let smoothed: [Bool] = (0..<n).map { i in
            let lo = max(0, i - half), hi = min(n - 1, i + half)
            let moving = (lo...hi).reduce(0) { $0 + (raw[$1] ? 1 : 0) }
            return moving * 2 > (hi - lo + 1)
        }

        // 3. Segments.
        var spans: [(moving: Bool, a: Int, b: Int)] = []
        var i = 0
        while i < n {
            var j = i
            while j + 1 < n && smoothed[j + 1] == smoothed[i] { j += 1 }
            let a = start + i * windowSeconds
            let b = min(end, start + (j + 1) * windowSeconds)
            spans.append((smoothed[i], a, b))
            i = j + 1
        }

        let hrSorted = heartRate.sorted { $0.ts < $1.ts }
        let stepSorted = steps.sorted { $0.ts < $1.ts }
        let gpsSorted = gps.sorted { $0.ts < $1.ts }

        return spans.map { span in
            let hrs = hrSorted.filter { $0.ts >= span.a && $0.ts < span.b }.map { $0.bpm }
            let avg = hrs.isEmpty ? nil : Int((Double(hrs.reduce(0, +)) / Double(hrs.count)).rounded())
            let stepCount = Self.stepsBetween(stepSorted, span.a, span.b)
            let climb = Self.climb(gpsSorted, span.a, span.b)
            let speed = Self.maxHeldSpeed(gpsSorted, span.a, span.b, cap: maxBelievableSpeedMps)
            let dur = span.b - span.a
            var state: SkiState
            var short = false
            if span.moving {
                state = .run
                short = dur < minRunSeconds
                if let c = climb, c >= liftMinClimbMeters { state = .walkOrDragLift; short = false }
            } else if let c = climb, c >= liftMinClimbMeters {
                state = .lift
            } else if dur >= liftMinSeconds && dur <= liftMaxSeconds && stepCount < liftMaxSteps {
                state = .lift
            } else if dur > liftMaxSeconds || stepCount >= liftMaxSteps {
                state = .breakTime
            } else {
                state = .stop
            }
            return SkiSegment(state: state, startSec: span.a, endSec: span.b, avgBpm: avg,
                              maxBpm: hrs.max(), steps: stepCount, climbMeters: climb,
                              maxSpeedMps: speed, isShort: short)
        }
    }

    public func summarize(_ segments: [SkiSegment]) -> SkiDaySummary {
        let runs = segments.filter { $0.state == .run && !$0.isShort }
        let lifts = segments.filter { $0.state == .lift }
        func weighted(_ s: [SkiSegment]) -> Int? {
            let w = s.compactMap { seg in seg.avgBpm.map { (Double($0) * Double(seg.durationSec), Double(seg.durationSec)) } }
            let total = w.reduce(0) { $0 + $1.1 }
            return total > 0 ? Int((w.reduce(0) { $0 + $1.0 } / total).rounded()) : nil
        }
        let downs = runs.compactMap { $0.climbMeters }.filter { $0 < 0 }
        return SkiDaySummary(
            runs: runs.count,
            lifts: lifts.count,
            runSeconds: runs.reduce(0) { $0 + $1.durationSec },
            liftSeconds: lifts.reduce(0) { $0 + $1.durationSec },
            breakSeconds: segments.filter { $0.state == .breakTime }.reduce(0) { $0 + $1.durationSec },
            avgRunBpm: weighted(runs),
            avgLiftBpm: weighted(lifts),
            maxBpm: segments.compactMap { $0.maxBpm }.max(),
            maxSpeedMps: segments.compactMap { $0.maxSpeedMps }.max(),
            verticalDownMeters: downs.isEmpty ? nil : -downs.reduce(0, +))
    }

    // MARK: helpers

    static func stepsBetween(_ s: [SkiStepSample], _ a: Int, _ b: Int) -> Int {
        let inside = s.filter { $0.ts >= a && $0.ts < b }
        guard let first = inside.first, let last = inside.last else { return 0 }
        return max(0, last.counter - first.counter)
    }

    static func climb(_ g: [SkiGPSSample], _ a: Int, _ b: Int) -> Double? {
        let alts = g.filter { $0.ts >= a && $0.ts < b }.compactMap { $0.altitudeM }.filter { $0.isFinite }
        guard alts.count >= 2, let first = alts.first, let last = alts.last else { return nil }
        return last - first
    }

    /// Highest speed that at least two consecutive believable fixes (>= 2 s apart in total) agree on.
    static func maxHeldSpeed(_ g: [SkiGPSSample], _ a: Int, _ b: Int, cap: Double) -> Double? {
        let fixes = g.filter { $0.ts >= a && $0.ts < b }
            .compactMap { f -> (Int, Double)? in
                guard let v = f.speedMps, v.isFinite, v >= 0, v <= cap else { return nil }
                return (f.ts, v)
            }
        guard fixes.count >= 2 else { return nil }
        var best: Double? = nil
        for k in 1..<fixes.count where fixes[k].0 - fixes[k - 1].0 <= 2 {
            let held = min(fixes[k].1, fixes[k - 1].1)
            if best == nil || held > best! { best = held }
        }
        return best
    }
}
