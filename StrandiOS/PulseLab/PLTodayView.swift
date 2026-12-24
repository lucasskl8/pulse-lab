import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

/// Today: the three rings, a live heart rate check, the AI export, and the day's numbers.
struct PLTodayView: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @State private var heart: [(ts: Int, value: Double)] = []
    @State private var peak: Int?

    var body: some View {
        let metric = state.metric(repo)
        let week = state.previousWeek(repo)
        let workouts = state.workouts(on: state.day)
        PLPage(overline: PLFormat.date(state.day, "EEEE, d MMMM"), title: "Today", refresh: { await repo.refresh() }) {
            PLStepper(canGoBack: state.canGoBack(repo), canGoForward: state.dayOffset > 0, what: "day") { state.step($0) }
        } content: {
            rings(metric)
            if state.dayOffset == 0 { PLStrapRow() }
            if state.dayOffset == 0 { PLBPMCard() }
            aiCard.id("guide-ai")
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
                PLBigCard(title: "Steps", value: metric?.steps.map { PLFormat.int(Double($0)) } ?? "–")
                PLBigCard(title: "Breathing", value: metric?.respRateBpm.map { PLFormat.one($0) } ?? "–", unit: "/min")
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .task(id: "\(state.dayKey)-\(repo.refreshSeq)") { await loadHeart() }
    }

    private var dayStart: Int { Int(Calendar.current.startOfDay(for: state.day).timeIntervalSince1970) }

    private func rings(_ m: DailyMetric?) -> some View {
        HStack(alignment: .top, spacing: 0) {
            PLRing(fraction: (m?.recovery ?? 0) / 100, color: PL.recovery(m?.recovery ?? 0),
                   text: m?.recovery.map { "\(Int($0.rounded()))%" } ?? "–", label: "Recovery")
            Button { state.go(.sleep) } label: {
                PLRing(fraction: (m?.totalSleepMin ?? 0) / 480, color: PL.sleep,
                       text: m?.totalSleepMin.map { PLFormat.hm($0) } ?? "–", label: "Sleep")
            }
            .buttonStyle(.plain)
            PLRing(fraction: (m?.strain ?? 0) / 100, color: PL.strain,
                   text: m?.strain.map { PLFormat.one($0) } ?? "–", label: "Strain")
        }
        .padding(.vertical, 2)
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

/// Shown only while the strap isn't connected, so a missing number has an explanation and a way out.
struct PLStrapRow: View {
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var state: PLState

    var body: some View {
        if !live.connected {
            Button { state.sheet = .route(.devices) } label: {
                HStack(spacing: 11) {
                    Circle().fill(PL.warn).frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "Strap not connected").font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                        Text(verbatim: "Tap to pair or reconnect. Your numbers update once it syncs.").font(PL.font(13)).foregroundStyle(PL.mute)
                    }
                    Spacer(minLength: 0)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 12).padding(.horizontal, 15)
                .plSurface()
            }
            .buttonStyle(.plain)
        }
    }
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
            PLTabIcon(tab: row.isSki ? .ski : .gym).foregroundStyle(PL.strain)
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
