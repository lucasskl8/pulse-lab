import Foundation
import StrandAnalytics
import WhoopStore

/// Today's stress scored against the wearer's own usual awake level (`AwakeStress`).
///
/// The one resolver for that lens: the Stress screen, Today's stress card and the home-screen widget all
/// ask here, so they cannot disagree. Nil means "this lens has nothing to say" (fewer than four usable
/// past days, or a strap that banks no motion) and the caller keeps its previous `DaytimeStress` read.
///
/// The baseline needs fourteen past days of raw heart rate and motion. Each day is reduced to six sums
/// and saved, so that read happens once per day rather than once per launch. A saved day is re-read only
/// when its heart rate, sleep or workouts changed.
@MainActor
enum AwakeStressDay {
    static let cacheKey = "awakeStress.dayStats.v1"

    private struct CachedDay: Codable {
        let witness: String
        let stats: AwakeStress.DayStats
    }

    /// Shared while running, so Today and the widget opening together pay for one read.
    private static var inFlight: (day: Int, task: Task<AwakeStress.Baseline?, Never>)?

    static func today(repo: Repository, now: Date = Date(),
                      calendar: Calendar = .current) async -> DaytimeStress.Result? {
        let start = calendar.startOfDay(for: now)
        let day = StressDayCurve.localDayNumber(now, calendar: calendar)
        let baseline: AwakeStress.Baseline?
        if let inFlight, inFlight.day == day {
            baseline = await inFlight.task.value
        } else {
            let task = Task { await loadBaseline(repo: repo, startOfToday: start, calendar: calendar) }
            inFlight = (day, task)
            baseline = await task.value
            inFlight = nil
        }
        guard let baseline else { return nil }

        let from = Int(start.timeIntervalSince1970), to = Int(now.timeIntervalSince1970)
        let hr = await repo.hrSamples(from: from, to: to, limit: 200_000)
        let gravity = await repo.gravitySamplesUnion(from: from, to: to, limit: 200_000)
        guard !hr.isEmpty, !gravity.isEmpty else { return nil }
        let excluded = await spans(repo: repo)
        let tz = calendar.timeZone.secondsFromGMT(for: now)
        return await runUnescalated {
            AwakeStress.analyze(hr: hr, gravity: gravity,
                                sleep: excluded.sleep, workouts: excluded.workouts,
                                tzOffsetSeconds: tz, baseline: baseline)
        }
    }

    private static func spans(repo: Repository) async
        -> (sleep: [AwakeStress.Span], workouts: [AwakeStress.Span]) {
        let days = AwakeStress.baselineDays + 2
        let sleep = await repo.allSleepSessions(days: days)
            .map { AwakeStress.Span(start: $0.effectiveStartTs, end: $0.endTs) }
        let workouts = await repo.workoutRows(days: days)
            .map { AwakeStress.Span(start: $0.startTs, end: $0.endTs) }
        return (sleep, workouts)
    }

    private static func loadBaseline(repo: Repository, startOfToday: Date,
                                     calendar: Calendar) async -> AwakeStress.Baseline? {
        let excluded = await spans(repo: repo)
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: cacheKey)
            .flatMap { try? JSONDecoder().decode([String: CachedDay].self, from: $0) } ?? [:]
        var kept: [String: CachedDay] = [:]
        for back in 1...AwakeStress.baselineDays {
            guard let raw = calendar.date(byAdding: .day, value: -back, to: startOfToday) else { continue }
            let dayStart = calendar.startOfDay(for: raw)
            guard let next = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            let from = Int(dayStart.timeIntervalSince1970)
            let to = Int(calendar.startOfDay(for: next).timeIntervalSince1970) - 1
            let sleep = excluded.sleep.filter { $0.end > from && $0.start <= to }
            let workouts = excluded.workouts.filter { $0.end > from && $0.start <= to }
            let heart = await repo.hrFingerprintUnion(from: from, to: to)
            guard !heart.isEmpty else { return nil }   // no store yet
            let witness = heart + "|" + (sleep + workouts).map { "\($0.start)-\($0.end)" }.joined(separator: ",")
            let key = String(from)
            if let hit = saved[key], hit.witness == witness {
                kept[key] = hit
                continue
            }
            // One day in memory at a time: it becomes six sums before the next is read.
            let hr = await repo.hrSamples(from: from, to: to, limit: 200_000)
            let gravity = hr.isEmpty ? [] : await repo.gravitySamplesUnion(from: from, to: to, limit: 200_000)
            let stats = await runUnescalated {
                AwakeStress.dayStats(hr: hr, gravity: gravity, sleep: sleep, workouts: workouts)
            }
            kept[key] = CachedDay(witness: witness, stats: stats)
        }
        if let data = try? JSONEncoder().encode(kept) { defaults.set(data, forKey: cacheKey) }
        return AwakeStress.baseline(from: kept.values.map(\.stats))
    }
}
