import Foundation
import WhoopProtocol

// AwakeStress.swift — the hour-by-hour stress read, scored against how this person usually runs while
// AWAKE, for people whose day does not fit a fixed 06:00–22:00 window.
//
// `DaytimeStress` treats 06:00–22:00 as waking and centres each hour on the calmest quarter of those
// hours. Someone asleep until 11:00 therefore has their SLEEP used as the calm reference, and every
// ordinary awake hour reads "high". Replayed over 21 days of one real WHOOP 5.0 wearer (asleep for 108 of
// those window hours), it called 80 % of scored awake hours HIGH.
//
// This read uses the recorded sleep instead of the clock, and the "additional heart rate" idea: heart
// rate beyond what the wrist's movement explains. Per 5-minute epoch:
//
//   expected = awake level + slope × (share of the epoch spent moving)
//   z        = (heart rate − expected) / usual spread
//
// The awake level, slope and spread are a least-squares line fitted to the PREVIOUS days' awake epochs.
// An hour's level is the shared 0–3 squash of its mean z, so 1.5 is this person's usual awake level.
//
// HEART RATE ONLY, on purpose. On the same recording the R-R cleaner rejected 19 % of beats while awake
// against 2 % asleep, so awake RMSSD mostly measures wrist movement.
//
// EVIDENCE AND LIMITS: tuned on that single recording, where it scored 19/60/20 % of awake hours
// low/medium/high. There are no stress labels to check it against. It measures
// unexplained heart-rate elevation, which excitement, caffeine, heat or illness raise too. Not clinical.

public enum AwakeStress {

    // MARK: - Tunables

    public static let epochSeconds: Int = 300
    /// Minimum heart-rate samples for an epoch to count (half of it at 1 Hz).
    public static let minEpochHRSamples: Int = 150
    /// An epoch moving for at least this share is exertion and is never scored.
    public static let movingFraction: Double = 0.30
    /// Past days used for the personal baseline, and how many must hold enough data.
    public static let baselineDays: Int = 14
    public static let minBaselineDays: Int = 4
    /// Usable epochs a past day needs before it counts toward the baseline (one hour).
    public static let minDayEpochs: Int = 12
    /// Usable epochs an hour needs before it is scored (20 minutes).
    public static let minHourEpochs: Int = 4
    /// Floor on the usual spread (bpm), so a very flat history cannot turn 2 bpm into HIGH.
    public static let minSpreadBPM: Double = 4.0

    // MARK: - Types

    /// A stretch of time to leave out: a sleep or a logged workout. Unix seconds, end exclusive.
    public struct Span: Equatable, Sendable {
        public let start: Int
        public let end: Int
        public init(start: Int, end: Int) { self.start = start; self.end = end }
    }

    /// One day reduced to the sums a line fit needs, so past days can be cached without raw samples.
    /// `x` is the epoch's moving share, `y` its mean heart rate.
    public struct DayStats: Codable, Equatable, Sendable {
        public let n: Int
        public let sumX: Double
        public let sumY: Double
        public let sumXX: Double
        public let sumXY: Double
        public let sumYY: Double
    }

    /// How this person's heart rate usually behaves while awake.
    public struct Baseline: Equatable, Sendable {
        /// Usual awake heart rate with no movement (bpm).
        public let stillHR: Double
        /// Extra bpm for a fully moving epoch.
        public let movementSlope: Double
        /// Usual spread around that line (bpm).
        public let spread: Double
    }

    private struct Epoch {
        let start: Int
        let hr: Double
        let moving: Double
        let asleep: Bool
        let usable: Bool
    }

    // MARK: - Epochs

    private static func overlaps(_ start: Int, _ spans: [Span]) -> Bool {
        spans.contains { start + epochSeconds > $0.start && start < $0.end }
    }

    /// Epochs with enough heart rate, in time order. `usable` drops sleep, workouts, exertion, epochs
    /// with no motion data, and the one epoch after exertion while the heart rate settles.
    private static func epochs(hr: [HRSample], gravity: [GravitySample],
                               sleep: [Span], workouts: [Span]) -> [Epoch] {
        var heart: [Int: (sum: Double, n: Int)] = [:]
        for s in hr {
            var e = heart[DaytimeStress.floorDiv(s.ts, epochSeconds)] ?? (0, 0)
            e.sum += Double(s.bpm)
            e.n += 1
            heart[DaytimeStress.floorDiv(s.ts, epochSeconds)] = e
        }
        var motion: [Int: (moving: Int, n: Int)] = [:]
        for p in WorkoutDetector.activitySeries(gravity) {
            var e = motion[DaytimeStress.floorDiv(p.ts, epochSeconds)] ?? (0, 0)
            if p.intensity > WorkoutDetector.motionThreshold { e.moving += 1 }
            e.n += 1
            motion[DaytimeStress.floorDiv(p.ts, epochSeconds)] = e
        }
        func share(_ key: Int) -> Double? {
            motion[key].map { Double($0.moving) / Double($0.n) }
        }
        func exertion(_ key: Int) -> Bool {
            (share(key) ?? 0) >= movingFraction || overlaps(key * epochSeconds, workouts)
        }
        return heart.keys.sorted().compactMap { key in
            guard let h = heart[key], h.n >= minEpochHRSamples else { return nil }
            let start = key * epochSeconds
            let asleep = overlaps(start, sleep)
            let moving = share(key)
            return Epoch(start: start, hr: h.sum / Double(h.n), moving: moving ?? 0, asleep: asleep,
                         usable: moving != nil && !asleep && !exertion(key) && !exertion(key - 1))
        }
    }

    // MARK: - Baseline

    /// Reduce one past day. Pass the sleeps and workouts that touch it.
    public static func dayStats(hr: [HRSample], gravity: [GravitySample],
                                sleep: [Span], workouts: [Span]) -> DayStats {
        let used = epochs(hr: hr, gravity: gravity, sleep: sleep, workouts: workouts).filter(\.usable)
        return DayStats(n: used.count,
                        sumX: used.reduce(0) { $0 + $1.moving },
                        sumY: used.reduce(0) { $0 + $1.hr },
                        sumXX: used.reduce(0) { $0 + $1.moving * $1.moving },
                        sumXY: used.reduce(0) { $0 + $1.moving * $1.hr },
                        sumYY: used.reduce(0) { $0 + $1.hr * $1.hr })
    }

    /// Fit the personal line over past days (today excluded by the caller). Nil until
    /// `minBaselineDays` days hold enough awake data.
    public static func baseline(from days: [DayStats]) -> Baseline? {
        let good = days.filter { $0.n >= minDayEpochs }
        guard good.count >= minBaselineDays else { return nil }
        let n = Double(good.reduce(0) { $0 + $1.n })
        let meanX = good.reduce(0) { $0 + $1.sumX } / n
        let meanY = good.reduce(0) { $0 + $1.sumY } / n
        let varX = good.reduce(0) { $0 + $1.sumXX } / n - meanX * meanX
        let cov = good.reduce(0) { $0 + $1.sumXY } / n - meanX * meanY
        let varY = good.reduce(0) { $0 + $1.sumYY } / n - meanY * meanY
        // Movement never lowers heart rate; a negative fit is noise.
        let slope = varX > 1e-6 ? max(0, cov / varX) : 0
        let residual = varY - 2 * slope * cov + slope * slope * varX
        return Baseline(stillHR: meanY - slope * meanX, movementSlope: slope,
                        spread: max(minSpreadBPM, max(0, residual).squareRoot()))
    }

    // MARK: - Scoring

    /// Score a day. Returns the same `Result` the other lenses do, so every surface draws it unchanged.
    /// Hours follow recorded sleep rather than the clock, so a 01:00 hour awake is scored.
    public static func analyze(hr: [HRSample], gravity: [GravitySample],
                               sleep: [Span], workouts: [Span],
                               tzOffsetSeconds: Int, baseline: Baseline) -> DaytimeStress.Result {
        let all = epochs(hr: hr, gravity: gravity, sleep: sleep, workouts: workouts)
        guard let first = all.first, let last = all.last else { return .empty }
        let hour = DaytimeStress.bucketSeconds
        let step = DaytimeStress.timelineStepSeconds

        func point(_ localStart: Int) -> DaytimeStress.HourPoint {
            let start = localStart - tzOffsetSeconds
            let inHour = all.filter { $0.start >= start && $0.start < start + hour }
            let used = inHour.filter(\.usable)
            let awake = inHour.filter { !$0.asleep }
            var level: Double?
            if used.count >= minHourEpochs {
                let z = used.reduce(0) {
                    $0 + ($1.hr - baseline.stillHR - baseline.movementSlope * $1.moving) / baseline.spread
                } / Double(used.count)
                level = DaytimeStress.squash(z)
            }
            let shown = level != nil ? used : awake
            return DaytimeStress.HourPoint(
                hour: DaytimeStress.floorDiv(localStart, hour) % 24, startTs: start, level: level,
                meanHR: DaytimeStress.mean(shown.map(\.hr)), rmssd: nil,
                maskedForActivity: level == nil && awake.count * epochSeconds * 2 >= hour)
        }

        let lo = DaytimeStress.floorDiv(first.start + tzOffsetSeconds, hour) * hour
        let hi = DaytimeStress.floorDiv(last.start + tzOffsetSeconds, hour) * hour
        // Sleep at either end is trimmed; sleep in the middle stays as an unscored gap in the line.
        func trimmed(_ points: [DaytimeStress.HourPoint]) -> [DaytimeStress.HourPoint] {
            func keep(_ p: DaytimeStress.HourPoint) -> Bool { p.level != nil || p.maskedForActivity }
            guard let a = points.firstIndex(where: keep), let b = points.lastIndex(where: keep) else { return [] }
            return Array(points[a...b])
        }
        let hours = trimmed(stride(from: lo, through: hi, by: hour).map(point))
        let timeline = trimmed(stride(from: lo, through: hi, by: step).map(point))

        let scored = hours.compactMap(\.level)
        let highRun = scored.reversed().prefix { $0 >= DaytimeStress.highBandFloor }.count
        return DaytimeStress.Result(
            hours: hours,
            sustainedHigh: highRun >= DaytimeStress.sustainedHours,
            sustainedRun: highRun,
            dayMean: DaytimeStress.mean(scored),
            peak: hours.filter { $0.level != nil }.max { ($0.level ?? 0) < ($1.level ?? 0) },
            activityMaskedHours: hours.filter(\.maskedForActivity).count,
            highStressMinutes: scored.filter { $0 >= DaytimeStress.highBandFloor }.count * hour / 60,
            hrOnlyFallback: false,
            timeline: timeline)
    }
}
