import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

/// Sleep: one night's stages, scores and overnight heart rate.
struct PLSleepView: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var behavior: BehaviorStore
    @AppStorage(SmartWakeController.windowKey) private var wakeWindow = 0
    @AppStorage(PhoneAlarm.enabledKey) private var phoneAlarm = false
    @AppStorage(PhoneAlarm.minutesKey) private var phoneAlarmMinutes = 7 * 60
    @State private var heart: [(ts: Int, value: Double)] = []

    var body: some View {
        let metric = state.metric(repo)
        let night = state.nights[state.dayKey]
        let section = state.sleepSection
        PLPage(overline: section == .night ? "Night before " + PLFormat.date(state.day, "EEE d MMM") : section == .naps ? PLFormat.date(state.day, "EEEE, d MMMM") : "Timing",
               title: "Sleep", refresh: { await repo.refresh() }) {
            if section != .clock {
                PLStepper(canGoBack: state.canGoBack(repo), canGoForward: state.dayOffset > 0, what: section == .night ? "night" : "day") { state.step($0) }
            }
        } content: {
            PLSegment(options: [(.night, "Night"), (.naps, "Naps"), (.clock, "Body clock")], selection: $state.sleepSection)
            switch section {
            case .night: nightCards(night, metric)
            case .naps: PLNapsSection()
            case .clock: PLBodyClockSection()
            }
        }
        .task(id: "\(state.dayKey)-\(night?.session.effectiveStartTs ?? 0)") { await loadHeart(night) }
        // The tour points at the night's stages.
        .onChange(of: state.guide) { _, step in if step != nil { state.sleepSection = .night } }
    }

    @ViewBuilder private func nightCards(_ night: Night?, _ metric: DailyMetric?) -> some View {
        PLCard(title: "Stages", value: stagesValue(night, metric)) {
            if let night, !night.intervals.isEmpty {
                PLStages(night: night)
                PLLegend(items: [(PL.warn, "Awake"), (PL.strain, "REM " + time(metric?.remMin)),
                                 (PL.light, "Light " + time(metric?.lightMin)), (PL.sleep, "Deep " + time(metric?.deepMin))])
            } else {
                Text(verbatim: "No staged sleep for this night.").plSmall()
            }
        }
        .id("guide-stages")
        PLTiles([.init(state.sleepPerformance[state.dayKey].map { "\(Int($0.rounded()))%" } ?? "–", "Performance"),
                 .init(metric?.efficiencyPct.map { "\(Int($0.rounded()))%" } ?? "–", "Efficiency"),
                 .init(metric?.disturbances.map { "\($0)" } ?? "–", "Disturbances")])
        heartCard(night)
        alarmRow
    }

    private func time(_ minutes: Double?) -> String { minutes.map { PLFormat.hm($0) } ?? "–" }

    private func stagesValue(_ night: Night?, _ metric: DailyMetric?) -> String {
        let total = metric?.totalSleepMin.map { PLFormat.hm($0) }
        guard let night else { return total ?? "" }
        return "\(night.onsetText) → \(night.wakeText)" + (total.map { " · \($0)" } ?? "")
    }

    @ViewBuilder private func heartCard(_ night: Night?) -> some View {
        let early = state.earlyNightHR[state.dayKey]
        PLCard(title: "Heart rate overnight", value: early.map { "first 2 h: \(Int($0.rounded())) bpm" } ?? "") {
            if let s = night?.session, s.endTs > s.effectiveStartTs {
                PLLineChart(points: heart, range: s.effectiveStartTs...s.endTs,
                            bands: [.init(from: s.effectiveStartTs, to: s.effectiveStartTs + 7200, color: PL.warn, opacity: 0.14)], height: 90)
            } else {
                Text(verbatim: "No heart rate for this night.").plSmall()
            }
            // "Usual" needs at least five other nights before it means anything.
            if let early, let usual = usual(excluding: state.dayKey) {
                Text(verbatim: early > usual + 5
                     ? "Your first two hours ran \(Int((early - usual).rounded())) bpm above your usual \(Int(usual.rounded())). A high start to the night often goes with a lower recovery next morning."
                     : "First two hours close to your usual \(Int(usual.rounded())) bpm, or below it. That is a good sign for recovery.")
                    .plNote()
            }
        }
    }

    private func usual(excluding key: String) -> Double? {
        let others = state.earlyNightHR.filter { $0.key != key }.map(\.value)
        return others.count >= 5 ? PLFormat.mean(others) : nil
    }

    private var alarmRow: some View {
        Button { state.sheet = .alarm } label: {
            HStack(spacing: 12) {
                Image(systemName: "alarm").font(.system(size: 19)).foregroundStyle(PL.sleep).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: alarmTitle).font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                    Text(verbatim: alarmDetail).font(PL.font(13)).foregroundStyle(PL.mute)
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 12).padding(.horizontal, 15)
            .plSurface()
        }
        .buttonStyle(.plain)
    }

    private var alarmTitle: String {
        let times = [behavior.smartAlarmEnabled ? behavior.smartAlarmMinutes : nil, phoneAlarm ? phoneAlarmMinutes : nil].compactMap { $0 }
        return "Alarm · " + (times.min().map(PLAlarmSheet.clock) ?? "off")
    }

    private var alarmDetail: String {
        var parts: [String] = []
        if behavior.smartAlarmEnabled { parts.append("Strap \(PLAlarmSheet.clock(behavior.smartAlarmMinutes))") }
        if phoneAlarm { parts.append("Phone \(PLAlarmSheet.clock(phoneAlarmMinutes))") }
        guard !parts.isEmpty else { return "Tap to set when to wake up" }
        if wakeWindow > 0 { parts.append("up to \(wakeWindow) min earlier in light sleep") }
        return parts.joined(separator: " · ")
    }

    private func loadHeart(_ night: Night?) async {
        guard let s = night?.session, s.endTs > s.effectiveStartTs else { heart = []; return }
        let buckets = await repo.hrBuckets(from: s.effectiveStartTs, to: s.endTs, bucketSeconds: 300)
        guard !Task.isCancelled else { return }
        heart = buckets.map { ($0.ts, $0.bpm) }
    }
}

/// Four lanes, awake at the top and deep at the bottom.
private struct PLStages: View {
    let night: Night

    var body: some View {
        Canvas { ctx, size in
            guard let first = night.intervals.map(\.start).min(), let last = night.intervals.map(\.end).max(), last > first else { return }
            let span = last - first, lane = size.height / 4
            for i in night.intervals {
                let (row, color): (CGFloat, Color) = switch i.stage {
                case .awake: (0, PL.warn)
                case .rem: (1, PL.strain)
                case .light: (2, PL.light)
                case .deep: (3, PL.sleep)
                }
                let rect = CGRect(x: size.width * CGFloat((i.start - first) / span), y: row * lane + 3,
                                  width: max(0.8, size.width * CGFloat((i.end - i.start) / span)), height: lane - 6)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
            }
        }
        .frame(height: 104)
        .accessibilityLabel(Text(verbatim: "Sleep stages through the night"))
    }
}
