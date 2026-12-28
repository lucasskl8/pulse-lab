import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

enum PLTab: Int, CaseIterable, Identifiable {
    case today, sleep, food, ski, gym, trends, lab
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .today: return "Today"
        case .sleep: return "Sleep"
        case .food: return "Food"
        case .ski: return "Ski"
        case .gym: return "Gym"
        case .trends: return "Trends"
        case .lab: return "Lab"
        }
    }
}

/// Navigation and the shared day for the Pulse Lab tabs, plus the few series more than one tab reads.
@MainActor
final class PLState: ObservableObject {
    @Published var tab: PLTab = .today
    @Published var paths: [PLTab: NavigationPath] = [:]
    /// Bumped when the current tab is tapped again at its root.
    @Published var scrollTop = 0
    /// Days back from today, shared by Today, Sleep and Food as in the preview. 0 is today.
    @Published var dayOffset = 0
    @Published var gymMode = GymMode.lift
    /// A ski day another screen asked for.
    @Published var skiDay: Date?
    @Published var sheet: PLSheet?
    /// Current step of the guided tour, nil when it isn't running.
    @Published var guide: Int?

    @Published var sleepSection = SleepSection.night
    @Published var foodSection = FoodSection.day

    enum GymMode { case lift, run, sauna }
    enum SleepSection { case night, naps, clock }
    enum FoodSection { case day, past }

    @Published private(set) var workouts: [WorkoutRow] = []
    @Published private(set) var sleepPerformance: [String: Double] = [:]
    @Published private(set) var vo2max: Double?
    /// This week's body age in years, or the last one worked out.
    @Published private(set) var bodyAge: Double?
    @Published private(set) var nights: [String: Night] = [:]
    /// Sleep outside the main night, by the day it ended on, oldest first.
    @Published private(set) var naps: [String: [CachedSleepSession]] = [:]
    /// Every recorded stretch of sleep, naps included.
    @Published private(set) var sleepSpans: [Range<Int>] = []
    /// Steps worked out from movement, for a strap that doesn't count them.
    @Published private(set) var stepsEstimate: [String: Double] = [:]
    /// Average heart rate over the first two hours of sleep, by the day the night ends on.
    @Published private(set) var earlyNightHR: [String: Double] = [:]

    private var earlyKeys: [String: Int] = [:]
    private var loadedSeq = -1

    var day: Date { Calendar.current.date(byAdding: .day, value: -dayOffset, to: Repository.logicalDayStart(Date())) ?? Date() }
    var dayKey: String { Repository.localDayKey(day) }

    func go(_ tab: PLTab) {
        paths[tab] = NavigationPath()
        self.tab = tab
    }

    func open(_ route: PLRoute) { paths[tab, default: NavigationPath()].append(route) }

    func step(_ delta: Int) { dayOffset = max(0, dayOffset - delta) }

    func canGoBack(_ repo: Repository) -> Bool { (repo.days.map(\.day).min() ?? dayKey) < dayKey }

    /// Reads what the tabs share. Cheap to call: it does nothing until the repository has new data.
    func load(_ repo: Repository) async {
        guard loadedSeq != repo.refreshSeq else { return }
        loadedSeq = repo.refreshSeq
        workouts = await repo.workoutRows().sorted { $0.startTs > $1.startTs }
        sleepPerformance = Dictionary(await repo.exploreSeries(key: "sleep_performance", source: "my-whoop").map { ($0.day, $0.value) },
                                      uniquingKeysWith: { _, b in b })
        vo2max = await repo.exploreSeries(key: "vo2max_est", source: "my-whoop").last?.value

        bodyAge = await repo.exploreSeries(key: "body_age", source: "my-whoop").last?.value

        let sessions = await repo.allSleepSessions()
        let midsleep = await repo.habitualMidsleepSec()
        stepsEstimate = Dictionary(await repo.exploreSeries(key: "steps_est", source: "my-whoop").map { ($0.day, $0.value) },
                                   uniquingKeysWith: { _, b in b })
        sleepSpans = sessions.filter { $0.endTs > $0.effectiveStartTs }.map { $0.effectiveStartTs..<$0.endTs }
        var merged: [String: Night] = [:]
        var short: [String: [CachedSleepSession]] = [:]
        for group in SleepModel.navDays(navSessions: sessions) {
            guard let end = group.last?.endTs,
                  let night = SleepModel.mergeDay(group, habitualMidsleepSec: midsleep, motionByStart: [:]) else { continue }
            let key = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(end)))
            // A day with naps only has no night to show.
            if group.allSatisfy({ NapFinder.isNap(start: $0.effectiveStartTs, end: $0.endTs) }) { short[key] = group; continue }
            merged[key] = night
            let main = night.mainGroupStarts
            let rest = group.filter { !main.contains($0.startTs) }
            if !rest.isEmpty { short[key] = rest }
        }
        nights = merged
        naps = short

        // Two hours of heart rate for each of the last 60 nights, read once per night.
        var early = earlyNightHR
        for key in merged.keys.sorted(by: >).prefix(60) {
            guard let start = merged[key]?.session.effectiveStartTs, earlyKeys[key] != start else { continue }
            let buckets = await repo.hrBuckets(from: start, to: start + 7200, bucketSeconds: 300)
            // At least one hour of readings, or the average says nothing about the night.
            early[key] = buckets.count >= 12 ? PLFormat.mean(buckets.map(\.bpm)) : nil
            if buckets.count >= 12 { earlyKeys[key] = start }
        }
        earlyNightHR = early
    }

    /// The daily rows. `--pl-day-one` hides them, for a simulator screenshot of the very first day.
    private func days(_ repo: Repository) -> [DailyMetric] {
        #if DEBUG
        if CommandLine.arguments.contains("--pl-day-one") { return [] }
        #endif
        return repo.days
    }

    /// Stands in for the shown day's recovery while the engine has none.
    func recoveryEstimate(_ repo: Repository, heartRate: [Double]) -> RecoveryEstimate? {
        RecoveryEstimate.make(days: days(repo), day: dayKey, isToday: dayOffset == 0, heartRateToday: heartRate)
    }

    func metric(_ repo: Repository, _ key: String? = nil) -> DailyMetric? {
        let k = key ?? dayKey
        return days(repo).last { $0.day == k }
    }

    /// The up to seven recorded days before `key`.
    func previousWeek(_ repo: Repository, before key: String? = nil) -> [DailyMetric] {
        let k = key ?? dayKey
        return Array(days(repo).filter { $0.day < k }.sorted { $0.day < $1.day }.suffix(7))
    }

    func workouts(on day: Date) -> [WorkoutRow] {
        workouts.filter { Calendar.current.isDate(Date(timeIntervalSince1970: TimeInterval($0.startTs)), inSameDayAs: day) }
            .sorted { $0.startTs < $1.startTs }
    }
}

extension WorkoutRow {
    var isSki: Bool { let s = sport.lowercased(); return s.contains("ski") || s.contains("snowboard") }
    var isStrength: Bool {
        let s = sport.lowercased()
        return ["strength", "lift", "bodybuilding", "gym", "crossfit", "functional"].contains { s.contains($0) }
    }
    var minutes: Int { Int(((durationS ?? Double(endTs - startTs)) / 60).rounded()) }
}

extension DailyMetric {
    /// Sleep efficiency as a percentage, whichever way the source stored it.
    var efficiencyPct: Double? { efficiency.map { $0 <= 1 ? $0 * 100 : $0 } }
}
