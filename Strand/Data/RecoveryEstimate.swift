import Foundation
import StrandAnalytics
import WhoopStore

/// A recovery figure for the days the engine can't score yet: before its baseline has enough nights, or
/// when no sleep was recorded. It is only ever shown marked as an estimate, and it is never stored,
/// exported or used in averages, so it can't be mistaken for a measured score later.
struct RecoveryEstimate: Equatable {
    /// What the figure rests on, from strongest to weakest.
    enum Basis: Equatable {
        /// Last night's vitals, judged mostly against typical values.
        case lastNight
        /// No night, but the strap has read today's heart rate.
        case heartRateToday
        /// Nothing new, but the engine has scored other days recently.
        case recentDays
        /// Nothing at all: the score most nights land near.
        case typical
    }

    let score: Double
    let basis: Basis

    /// Rough adult values, only used until personal ones exist. Not a validated norm.
    static let typicalHrv = 50.0
    static let typicalRestingHr = 60.0
    private static let hrvSigma = 22.0
    private static let heartSigma = 8.0
    /// How many nights the typical values count for beside the wearer's own.
    private static let typicalNights = 2.0
    /// Thin evidence is pulled towards the starting score instead of reaching for the extremes.
    private static let trust = 0.7
    /// The most a heart rate alone may move the score.
    private static let heartSwing = 12.0

    /// - Parameters:
    ///   - days: all daily rows, in any order.
    ///   - day: the day to estimate, `yyyy-MM-dd`.
    ///   - isToday: past days only get an estimate from a night that was recorded.
    ///   - heartRateToday: average heart rates of the day's ten-minute stretches so far.
    /// - Returns: nil when the engine has its own score, or a past day has nothing to go by.
    static func make(days: [DailyMetric], day: String, isToday: Bool, heartRateToday: [Double] = []) -> RecoveryEstimate? {
        let row = days.last { $0.day == day }
        guard row?.recovery == nil else { return nil }
        let earlier = days.filter { $0.day < day }.sorted { $0.day < $1.day }
        let scored = earlier.suffix(7).compactMap(\.recovery)
        let start = scored.isEmpty ? RecoveryScorer.populationMean : scored.reduce(0, +) / Double(scored.count)
        let restingBaseline = blend(typicalRestingHr, earlier.suffix(14).compactMap { $0.restingHr.map(Double.init) })

        if let hrv = row?.avgHrv, let resting = row?.restingHr {
            let raw = RecoveryScorer.recovery(
                hrv: hrv, rhr: Double(resting), resp: nil,
                hrvBaseline: .init(mean: blend(typicalHrv, earlier.suffix(14).compactMap(\.avgHrv)), spread: hrvSigma / 1.253),
                rhrBaseline: .init(mean: restingBaseline, spread: heartSigma / 1.253),
                respBaseline: nil,
                sleepPerf: row?.totalSleepMin.map { min(1, $0 / 480) })
            if let raw { return .init(score: start + trust * (raw - start), basis: .lastNight) }
        }
        if let resting = row?.restingHr {
            return .init(score: shifted(start, by: restingBaseline - Double(resting)), basis: .lastNight)
        }
        guard isToday else { return nil }
        // The quietest stretches come closest to rest. Half an hour is the least that says anything.
        if heartRateToday.count >= 3 {
            let quiet = heartRateToday.sorted()[heartRateToday.count / 10]
            return .init(score: shifted(start, by: restingBaseline - quiet), basis: .heartRateToday)
        }
        return .init(score: start, basis: scored.isEmpty ? .typical : .recentDays)
    }

    private static func blend(_ typical: Double, _ own: [Double]) -> Double {
        (typical * typicalNights + own.reduce(0, +)) / (typicalNights + Double(own.count))
    }

    private static func shifted(_ start: Double, by beatsBelowUsual: Double) -> Double {
        let move = max(-heartSwing, min(heartSwing, beatsBelowUsual / heartSigma * 10))
        return max(0, min(100, start + move))
    }
}
