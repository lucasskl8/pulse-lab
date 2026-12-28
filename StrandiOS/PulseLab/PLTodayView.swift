import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

/// Today: the day's advice, the recovery ring, the strap, the day's numbers, then the live heart rate check and the AI export.
struct PLTodayView: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @State private var heart: [(ts: Int, value: Double)] = []
    @State private var peak: Int?

    var body: some View {
        let metric = state.metric(repo)
        let week = state.previousWeek(repo)
        let workouts = state.workouts(on: state.day)
        let estimate = state.recoveryEstimate(repo, heartRate: heart.map(\.value))
        PLPage(overline: PLFormat.date(state.day, "EEEE, d MMMM"), title: "Today", refresh: { await repo.refresh() }) {
            PLStepper(canGoBack: state.canGoBack(repo), canGoForward: state.dayOffset > 0, what: "day") { state.step($0) }
        } content: {
            if state.dayOffset == 0 { PLAdviceCard(advice: PLAdvice(metric: metric, estimate: estimate)) }
            PLRecoveryRing(score: metric?.recovery ?? estimate?.score, note: estimate.map(note))
            scores(metric)
            PLStepsCard(steps: metric?.steps.map(Double.init), estimate: state.stepsEstimate[state.dayKey])
            if state.dayOffset == 0 { PLStrapRow() }
            HStack(alignment: .top, spacing: PL.gap) {
                PLBigCard(title: "HRV", value: metric?.avgHrv.map { PLFormat.int($0) } ?? "–", unit: "ms",
                          detail: delta(metric?.avgHrv, week.compactMap(\.avgHrv)).text,
                          detailColor: delta(metric?.avgHrv, week.compactMap(\.avgHrv)).good ? PL.mint : PL.bad)
                PLBigCard(title: "Resting HR", value: metric?.restingHr.map { "\($0)" } ?? "–", unit: "bpm",
                          detail: delta(metric?.restingHr.map(Double.init), week.compactMap { $0.restingHr.map(Double.init) }).text,
                          detailColor: delta(metric?.restingHr.map(Double.init), week.compactMap { $0.restingHr.map(Double.init) }, lowerIsBetter: true).good ? PL.mint : PL.bad)
            }
            .fixedSize(horizontal: false, vertical: true)
            PLCard(title: state.dayOffset == 0 ? "Heart rate today" : "Heart rate", value: peak.map { "peak \($0) bpm" } ?? "") {
                PLLineChart(points: heart, range: dayStart...(dayStart + 86_400),
                            bands: workouts.map { .init(from: $0.startTs, to: $0.endTs, color: PL.strain, opacity: 0.22) })
                PLAxis(labels: ["00:00", "12:00", "24:00"])
            }
            if state.dayOffset == 0 { PLStressCard() }
            ForEach(workouts, id: \.startTs) { PLWorkoutRow(row: $0) }
            HStack(alignment: .top, spacing: PL.gap) {
                PLBigCard(title: "Breathing", value: metric?.respRateBpm.map { PLFormat.one($0) } ?? "–", unit: "/min")
                // A weekly figure, so it belongs to now and not to an earlier day.
                if state.dayOffset == 0 { PLBodyAgeTile() }
            }
            .fixedSize(horizontal: false, vertical: true)
            if state.dayOffset == 0 { PLBPMCard() }
            aiCard.id("guide-ai")
        }
        .task(id: "\(state.dayKey)-\(repo.refreshSeq)") { await loadHeart() }
    }

    private var dayStart: Int { Int(Calendar.current.startOfDay(for: state.day).timeIntervalSince1970) }

    private func scores(_ m: DailyMetric?) -> some View {
        HStack(alignment: .top, spacing: PL.gap) {
            Button { state.go(.sleep) } label: {
                PLBarCard(title: "Sleep", value: m?.totalSleepMin.map { PLFormat.hm($0) } ?? "–",
                          fraction: (m?.totalSleepMin ?? 0) / 480, color: PL.sleep)
            }
            .buttonStyle(.plain)
            PLBarCard(title: "Strain", value: m?.strain.map { PLFormat.one($0) } ?? "–",
                      fraction: (m?.strain ?? 0) / 100, color: PL.strain)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Says what an estimated recovery rests on, so it never passes for a measured one.
    private func note(_ estimate: RecoveryEstimate) -> String {
        switch estimate.basis {
        case .lastNight:
            let nights = repo.days.filter { $0.day <= state.dayKey }.sorted { $0.day < $1.day }
            guard let have = RecoveryScorer.calibrationNights(nightlyHrv: nights.map(\.avgHrv), dayKeys: nights.map(\.day), hasRecovery: false)
            else { return "Based on this night only." }
            let left = Baselines.minNightsSeed - have
            return "Based on this night and typical values. \(left) more \(left == 1 ? "night" : "nights") until it's your own score."
        case .heartRateToday: return "Rough, from today's heart rate. No sleep recorded for last night yet."
        case .recentDays: return "From your last scored days. No sleep recorded for last night yet."
        case .typical: return "A typical score to start with. Wear the strap and it becomes yours."
        }
    }

    private var aiCard: some View {
        PLCard {
            Text(verbatim: "Ask your own AI").font(PL.font(13.5, .semibold)).foregroundStyle(PL.mute)
            Text(verbatim: "Packs your last 7 days into a short summary you paste into ChatGPT, Claude or Gemini. No API key, nothing is sent by itself.").plNote()
            Button { state.sheet = .exportAI } label: { Text(verbatim: "Export to AI") }.buttonStyle(.plMint).padding(.top, 2)
        }
    }

    private func delta(_ value: Double?, _ past: [Double], lowerIsBetter: Bool = false) -> (text: String, good: Bool) {
        guard let value, let mean = PLFormat.mean(past) else { return ("", true) }
        let d = Int((value - mean).rounded())
        return ("\(d >= 0 ? "▲" : "▼") \(abs(d)) vs 7-day avg", lowerIsBetter ? d <= 0 : d >= 0)
    }

    private func loadHeart() async {
        let buckets = await repo.hrBuckets(from: dayStart, to: dayStart + 86_400, bucketSeconds: 600)
        guard !Task.isCancelled else { return }
        heart = buckets.map { ($0.ts, $0.bpm) }
        peak = buckets.map { Int($0.maxBpm.rounded()) }.max()
    }
}

/// What to do today, read from the same recovery figure the ring shows.
struct PLAdvice {
    let title: String
    let text: String
    let color: Color

    /// Strain, out of 100, that counts as a day's hard work done.
    private static let hardDay = 50.0

    init(metric: DailyMetric?, estimate: RecoveryEstimate?) {
        // After a hard day the question is no longer whether to train.
        if let strain = metric?.strain, strain >= Self.hardDay {
            title = "You've done enough today"
            text = "Your strain is already \(PLFormat.one(strain)). Eat well, move lightly and get a good night's sleep."
            color = PL.strain
            return
        }
        let known = metric?.recovery ?? (estimate?.basis == .lastNight ? estimate?.score : nil)
        guard let known else {
            title = "Go by how you feel"
            text = "There's no night to judge from yet. Wear the strap to bed and tomorrow's advice will be based on it."
            color = PL.mute
            return
        }
        // Rounded like the ring, so the advice can't sit on the other side of a limit from the number shown.
        let score = known.rounded()
        color = PL.recovery(score)
        var body: String
        if score >= 67 {
            title = "Ready to train"
            body = "Your body looks recovered, so a hard session fits today."
        } else if score >= 34 {
            title = "Take it steady"
            body = "A normal session is fine. Keep the hardest efforts for another day."
        } else {
            title = "Take it easy"
            body = "Recovery is low. Rest, walk or stretch today."
        }
        if let sleep = metric?.totalSleepMin, sleep < 360 { body += " You slept \(PLFormat.hm(sleep)), so aim for an earlier night." }
        text = body
    }
}

struct PLAdviceCard: View {
    let advice: PLAdvice

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "Today's advice").font(PL.font(12.5, .semibold)).foregroundStyle(PL.mute)
            Text(verbatim: advice.title).font(PL.font(21, .bold)).tracking(-0.3).foregroundStyle(PL.ink)
            Text(verbatim: advice.text).plNote()
        }
        .padding(.vertical, 14).padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .plSurface(border: advice.color.opacity(0.55))
        .accessibilityElement(children: .combine)
    }
}

/// The day's steps against a goal the wearer picks.
struct PLStepsCard: View {
    let steps: Double?
    /// Used only when the strap didn't count.
    let estimate: Double?
    @AppStorage("pulselab.stepGoal") private var goal = 8000

    var body: some View {
        let value = steps ?? estimate
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: "Steps").font(PL.font(13.5, .semibold)).foregroundStyle(PL.mute)
                Spacer(minLength: 8)
                Menu {
                    Picker(selection: $goal) {
                        ForEach([5000, 6000, 8000, 10_000, 12_000, 15_000], id: \.self) { Text(verbatim: PLFormat.int(Double($0))).tag($0) }
                    } label: { Text(verbatim: "Daily goal") }
                } label: {
                    Text(verbatim: "Goal \(PLFormat.int(Double(goal)))").font(PL.font(13.5, .semibold)).foregroundStyle(PL.mint)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: value.map { (steps == nil ? "~" : "") + PLFormat.int($0) } ?? "–").font(PL.font(30, .bold)).tracking(-0.6).foregroundStyle(PL.ink)
                Text(verbatim: detail(value)).font(PL.font(13)).foregroundStyle(PL.mute)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(PL.track)
                    Capsule().fill(PL.mint).frame(width: geo.size.width * min(1, max(0, (value ?? 0) / Double(goal))))
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 14).padding(.horizontal, 15)
        .plSurface()
    }

    private func detail(_ value: Double?) -> String {
        guard let value else { return "Counts while you wear the strap" }
        let left = Double(goal) - value
        return (left > 0 ? "\(PLFormat.int(left)) to go" : "Goal reached") + (steps == nil ? " · estimate" : "")
    }
}

/// Stress through today, half hour by half hour. Opens the full stress screen.
struct PLStressCard: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @State private var points: [DaytimeStress.HourPoint] = []

    var body: some View {
        let last = points.last { $0.level != nil }
        Button { state.open(.stress) } label: {
            PLCard(title: "Stress today", value: last.map { "\(Self.word($0.level ?? 0)) at \(PLFormat.time($0.startTs))" } ?? "") {
                if last == nil {
                    Text(verbatim: "Fills in through the day while you wear the strap.").plSmall()
                } else {
                    Canvas { ctx, size in
                        let start = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
                        let width = size.width / 48
                        for p in points {
                            guard let level = p.level else { continue }
                            let x = size.width * CGFloat((Double(p.startTs) - start) / 86_400)
                            let height = max(4, size.height * CGFloat(min(3, level) / 3))
                            let bar = CGRect(x: x, y: size.height - height, width: max(1, width - 1.5), height: height)
                            ctx.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(Self.color(level)))
                        }
                    }
                    .frame(height: 60)
                    .accessibilityHidden(true)
                    PLAxis(labels: ["00:00", "12:00", "24:00"])
                    PLLegend(items: [(PL.mint, "Low"), (PL.warn, "Medium"), (PL.bad, "High")])
                    Text(verbatim: "Gaps are sleep, movement or too few readings.").plSmall()
                }
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: repo.refreshSeq) {
            let today = await StressDayCurve.today(repo: repo, personalBaseline: PuffinExperiment.stressPersonalBaselineEnabled)
            guard !Task.isCancelled, let today else { return }
            points = today.result.timeline
        }
    }

    /// The engine's 0 to 3 scale: high starts at its own high-band floor.
    private static func word(_ level: Double) -> String { level >= DaytimeStress.highBandFloor ? "High" : level >= 1 ? "Medium" : "Low" }
    private static func color(_ level: Double) -> Color { level >= DaytimeStress.highBandFloor ? PL.bad : level >= 1 ? PL.warn : PL.mint }
}

struct PLWorkoutRow: View {
    let row: WorkoutRow
    @EnvironmentObject private var state: PLState

    var body: some View {
        // A ski day opens its own run-by-run screen instead of the general workout detail.
        if row.isSki {
            Button {
                state.skiDay = Date(timeIntervalSince1970: TimeInterval(row.startTs))
                state.go(.ski)
            } label: { content }
            .buttonStyle(.plain)
        } else {
            Button { state.sheet = .workout(row) } label: { content }.buttonStyle(.plain)
        }
    }

    private var content: some View {
        HStack(spacing: 12) {
            Group {
                if row.isSauna { Image(systemName: "flame").font(.system(size: 18, weight: .medium)).frame(width: 22).accessibilityHidden(true) } else { PLTabIcon(tab: row.isSki ? .ski : .gym) }
            }
            .foregroundStyle(PL.strain)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(WorkoutSource.displaySport(row.sport)) · \(row.minutes) min · \(PLFormat.time(row.startTs))")
                    .font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                Text(verbatim: detail).font(PL.font(13)).foregroundStyle(PL.mute)
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 12).padding(.horizontal, 15)
        .plSurface()
    }

    private var detail: String {
        var parts: [String] = []
        if let avg = row.avgHr { parts.append("Avg \(avg) bpm" + (row.maxHr.map { ", max \($0)" } ?? "")) }
        if let s = row.strain { parts.append("strain \(PLFormat.one(s))") }
        if row.isSki { parts.append("open the run-by-run breakdown") }
        return parts.joined(separator: " · ")
    }
}

/// Live heart rate on demand, with the zone it falls in.
struct PLBPMCard: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var state: PLState
    @State private var on = false
    @State private var last: Int?

    private var bpm: Int? { on ? live.heartRate.flatMap { $0 > 0 ? $0 : nil } ?? last : last }

    var body: some View {
        let zone = bpm.map { profile.hrZoneSet.zoneNumber(forBPM: Double($0)) }
        PLCard {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "Check BPM").font(PL.font(13.5, .semibold)).foregroundStyle(PL.mute)
                Spacer(minLength: 6)
                Text(verbatim: "zones from your max \(Int(profile.hrMax)) bpm").font(PL.font(12.5, .medium)).foregroundStyle(PL.mute)
            }
            HStack {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(verbatim: bpm.map { "\($0)" } ?? "–").font(PL.font(46, .heavy)).tracking(-1).foregroundStyle(PL.ink)
                    Text(verbatim: "bpm").font(PL.font(15, .medium)).foregroundStyle(PL.mute)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: label(zone)).font(PL.font(17, .bold)).foregroundStyle(color(zone)).lineLimit(1).minimumScaleFactor(0.6)
                    Text(verbatim: hint).font(PL.font(12.5)).foregroundStyle(PL.mute).multilineTextAlignment(.trailing)
                }
            }
            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { z in
                    VStack(spacing: 1) {
                        Text(verbatim: "Z\(z)").font(PL.fixed(13, .bold))
                        Text(verbatim: PL.zones[z - 1].name).font(PL.fixed(11)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(zone == z ? PL.onMint : PL.note)
                    .padding(.vertical, 6).padding(.horizontal, 2)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 8).fill(PL.zones[z - 1].color.opacity(zone == z ? 1 : 0.28)))
                }
            }
            .accessibilityHidden(true)
            .padding(.vertical, 2)
            Button { on ? stop() : start() } label: { Text(verbatim: on ? "Stop" : "Check BPM") }.buttonStyle(.plMint)
        }
        .onChange(of: live.heartRate) { _, hr in if on, let hr, hr > 0 { last = hr } }
        // Live heart rate costs strap battery, so it never outlives the screen it was started from.
        .onChange(of: state.tab) { _, tab in if tab != .today { stop() } }
        .onDisappear { stop() }
    }

    private var hint: String {
        guard on else { return last == nil ? "Tap to read the strap" : "Last reading" }
        return live.connected ? "Reading live…" : "Strap not connected"
    }

    private func label(_ zone: Int?) -> String {
        guard let zone else { return "Not measured" }
        return zone == 0 ? "Below zones · resting" : "Zone \(zone) · \(PL.zones[min(5, zone) - 1].name)"
    }

    private func color(_ zone: Int?) -> Color {
        guard let zone, zone > 0 else { return PL.mute }
        return PL.zones[min(5, zone) - 1].color
    }

    private func start() { on = true; app.startRealtimeHR() }
    private func stop() {
        guard on else { return }
        on = false
        app.stopRealtimeHR()
    }
}
