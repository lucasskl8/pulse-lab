import Foundation
import WhoopProtocol

/// Looks for short daytime naps the sleep detection leaves out: it only keeps daytime sleep of 90 minutes
/// or more, because sitting still looks much like sleeping. What this finds is offered as a question and
/// counts for nothing until the wearer says yes.
///
/// The limits come from 21 days of one person's strap data, where a minute of sleep moved a median of
/// 0.0016 g per second and a waking minute 0.14 g. They have not been checked against naps someone wrote down.
enum NapFinder {
    /// One minute the strap was worn. `motion` is the mean change of the gravity vector per second, in g.
    struct Minute: Equatable {
        let ts: Int
        let motion: Double
        let bpm: Double
    }

    static let stillMotion = 0.02
    /// Minutes of movement, or of no data, a nap may contain in a row.
    static let maxStir = 2
    static let minMinutes = 20
    /// A nap's heart rate against the median of the waking day.
    static let heartRateShare = 0.85
    /// Lying still just before or after recorded sleep belongs to that sleep.
    static let sleepMargin = 1800
    /// Hours of the day worth searching.
    static let hours = 10..<21

    /// Pairs each minute's movement with its heart rate. Minutes with under 20 seconds of motion are left out.
    static func minutes(gravity: [GravitySample], bpm: [Int: Double]) -> [Minute] {
        var sums: [Int: (total: Double, count: Int)] = [:]
        for (a, b) in zip(gravity, gravity.dropFirst()) where b.ts > a.ts && b.ts - a.ts <= 2 {
            let step = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y) + (b.z - a.z) * (b.z - a.z)).squareRoot()
            let minute = b.ts / 60 * 60
            sums[minute, default: (0, 0)].total += step
            sums[minute, default: (0, 0)].count += 1
        }
        return sums.compactMap { ts, sum in
            guard sum.count >= 20, let rate = bpm[ts] else { return nil }
            return Minute(ts: ts, motion: sum.total / Double(sum.count), bpm: rate)
        }
        .sorted { $0.ts < $1.ts }
    }

    /// - Parameters:
    ///   - sleep: recorded sleep and naps, plus naps the wearer turned down.
    ///   - workouts: spans that can't be naps however still the wrist was.
    static func find(_ minutes: [Minute], sleep: [Range<Int>], workouts: [Range<Int>]) -> [Range<Int>] {
        let waking = minutes.filter { m in !sleep.contains { $0.contains(m.ts) } }.map(\.bpm).sorted()
        // Under two hours of waking data the median says little about the day.
        guard waking.count >= 120 else { return [] }
        let limit = waking[waking.count / 2] * heartRateShare

        var runs: [[Minute]] = []
        for m in minutes where m.motion < stillMotion {
            if let last = runs.last?.last, m.ts - last.ts <= (maxStir + 1) * 60 {
                runs[runs.count - 1].append(m)
            } else {
                runs.append([m])
            }
        }
        return runs.compactMap { run in
            guard let first = run.first, let last = run.last else { return nil }
            let span = first.ts..<(last.ts + 60)
            guard span.count >= minMinutes * 60,
                  run.map(\.bpm).reduce(0, +) / Double(run.count) <= limit,
                  !sleep.contains(where: { ($0.lowerBound - sleepMargin..<$0.upperBound + sleepMargin).overlaps(span) }),
                  !workouts.contains(where: { $0.overlaps(span) }) else { return nil }
            return span
        }
    }

    /// Whether a block that is the only sleep of its day is a nap rather than the day's main sleep.
    static func isNap(start: Int, end: Int, calendar: Calendar = .current) -> Bool {
        hours.contains(calendar.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(start)))) && end - start < 4 * 3600
    }
}
