import SwiftUI
import StrandDesign
import UIKit
import WhoopStore

/// Trends: 21 days of one number, what moves recovery, and the last full week.
struct PLTrendsView: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @State private var metric = Metric.recovery
    @State private var selected: Int?
    @State private var recap: URL?

    enum Metric: String, CaseIterable {
        case recovery = "Recovery", hrv = "HRV", restingHR = "Resting HR", sleep = "Sleep", strain = "Strain"

        func value(_ d: DailyMetric) -> Double? {
            switch self {
            case .recovery: return d.recovery
            case .hrv: return d.avgHrv
            case .restingHR: return d.restingHr.map(Double.init)
            case .sleep: return d.totalSleepMin
            case .strain: return d.strain
            }
        }

        func text(_ v: Double) -> String {
            switch self {
            case .recovery: return "\(Int(v.rounded())) %"
            case .hrv: return "\(Int(v.rounded())) ms"
            case .restingHR: return "\(Int(v.rounded())) bpm"
            case .sleep: return PLFormat.hm(v)
            case .strain: return PLFormat.one(v)
            }
        }

        func color(_ v: Double) -> Color {
            switch self {
            case .recovery: return PL.recovery(v)
            case .hrv: return PL.mint
            case .restingHR: return PL.bad
            case .sleep: return PL.sleep
            case .strain: return PL.strain
            }
        }
    }

    private struct Day: Identifiable { let date: Date; let metric: DailyMetric?; let back: Int; var id: Int { back } }

    /// The last 21 calendar days, oldest first; a day without data stays an empty slot.
    private var days: [Day] {
        let today = Repository.logicalDayStart(Date())
        let byDay = Dictionary(repo.days.map { ($0.day, $0) }, uniquingKeysWith: { _, b in b })
        return (0..<21).reversed().compactMap { back in
            Calendar.current.date(byAdding: .day, value: -back, to: today).map { Day(date: $0, metric: byDay[Repository.localDayKey($0)], back: back) }
        }
    }

    var body: some View {
        let days = days
        PLPage(overline: "\(PLFormat.date(days.first?.date ?? Date(), "d MMM")) → \(PLFormat.date(days.last?.date ?? Date(), "d MMM"))", title: "Trends",
               refresh: { await repo.refresh() }) {
            PLSegment(options: Metric.allCases.map { ($0, $0.rawValue) }, selection: $metric)
            chart(days)
            movesCard
            recapCard
            HStack(alignment: .top, spacing: PL.gap) {
                PLBigCard(title: "VO2max est.", value: state.vo2max.map { PLFormat.one($0) } ?? "–", detail: state.vo2max == nil ? "Needs more nights" : "from resting HR")
                let performance = days.compactMap { state.sleepPerformance[Repository.localDayKey($0.date)] }
                PLBigCard(title: "Sleep perf. avg", value: PLFormat.mean(performance).map { "\(Int($0.rounded()))" } ?? "–", unit: "%", detail: "\(performance.count) nights")
            }
            .fixedSize(horizontal: false, vertical: true)
            PLBodyAgeTile()
            Button { state.open(.explore) } label: { Text(verbatim: "Explore every metric") }.buttonStyle(.plGhost)
        }
        .onChange(of: metric) { _, _ in selected = nil }
    }

    // MARK: Chart

    private func chart(_ days: [Day]) -> some View {
        let values = days.map { $0.metric.flatMap(metric.value) }
        let top = max(1, values.compactMap { $0 }.max() ?? 1)
        let picked = selected.flatMap { i in days.indices.contains(i) ? values[i].map { (days[i], $0) } : nil }
        let average = PLFormat.mean(values.compactMap { $0 })
        return PLCard(title: metric.rawValue,
                      value: picked.map { "\(PLFormat.date($0.0.date, "EEE d MMM")): \(metric.text($0.1))" } ?? average.map { "avg \(metric.text($0))" } ?? "no data yet") {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(days.indices, id: \.self) { i in
                    Button { selected = selected == i || values[i] == nil ? nil : i } label: {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 2, bottomTrailingRadius: 2, topTrailingRadius: 4)
                                .fill(values[i].map(metric.color) ?? PL.track)
                                .frame(height: values[i].map { max(4, 130 * CGFloat($0 / top)) } ?? 3)
                                .opacity(selected == nil || selected == i ? 1 : 0.35)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: PLFormat.date(days[i].date, "d MMMM") + " " + (values[i].map(metric.text) ?? "no data")))
                }
            }
            .frame(height: 130)
            PLAxis(labels: [0, 10, 20].map { PLFormat.date(days[min($0, days.count - 1)].date, "d MMM") })
            if let picked {
                Button { state.dayOffset = picked.0.back; state.go(.today) } label: {
                    Text(verbatim: "Open \(PLFormat.date(picked.0.date, "EEEE d MMM")) in Today").font(PL.font(14, .semibold)).foregroundStyle(PL.mint).frame(minHeight: 36)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Recovery

    private var movesCard: some View {
        let recovery = Dictionary(repo.days.compactMap { d in d.recovery.map { (d.day, $0) } }, uniquingKeysWith: { _, b in b })
        let heart = state.earlyNightHR.compactMap { day, hr in recovery[day].map { (hr, $0) } }
        let length = repo.days.suffix(60).compactMap { d -> (Double, Double)? in d.totalSleepMin.flatMap { s in d.recovery.map { (s, $0) } } }
        let r = PLFormat.correlation(heart), sleepR = PLFormat.correlation(length)
        return PLCard(title: "What moves your recovery") {
            if let r, heart.count >= 10 {
                (Text(verbatim: "Heart rate in your first two hours of sleep vs next-morning recovery: ")
                    + Text(verbatim: "r = " + String(format: "%.2f", r)).font(PL.font(13.5, .bold))
                    + Text(verbatim: " over \(heart.count) nights. " + earlyMeaning(r) + (sleepR.map { lengthMeaning($0) } ?? ""))).plNote()
                Text(verbatim: "A link in your own data, not proof that one causes the other. Early-night heart rate is also part of what recovery measures.").plSmall()
            } else {
                Text(verbatim: "Needs 10 nights with recovery to compare. You have \(heart.count) so far.").plNote()
            }
        }
    }

    private func earlyMeaning(_ r: Double) -> String {
        if r <= -0.3 { return "Higher early-night HR, lower recovery." }
        return r >= 0.3 ? "Unusually, higher early-night HR goes with higher recovery." : "No clear link in your data yet."
    }

    private func lengthMeaning(_ r: Double) -> String {
        if abs(r) < 0.2 { return " Sleep length barely matters in your data." }
        return r > 0 ? " Longer sleep goes with better recovery (r = \(String(format: "%.2f", r)))." : " Longer sleep doesn't go with better recovery in your data."
    }

    // MARK: Week

    /// The last full Monday-to-Sunday week, and the one before it.
    private var weeks: (start: Date, this: [DailyMetric], before: [DailyMetric])? {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        guard let monday = cal.dateInterval(of: .weekOfYear, for: Date())?.start,
              let start = cal.date(byAdding: .day, value: -7, to: monday), let earlier = cal.date(byAdding: .day, value: -14, to: monday) else { return nil }
        let (a, b, c) = (Repository.localDayKey(earlier), Repository.localDayKey(start), Repository.localDayKey(monday))
        return (start, repo.days.filter { $0.day >= b && $0.day < c }, repo.days.filter { $0.day >= a && $0.day < b })
    }

    @ViewBuilder private var recapCard: some View {
        if let w = weeks, !w.this.isEmpty {
            PLCard(title: "Weekly recap · " + weekLabel(w.start)) {
                recapTiles(w.start, w.this, w.before)
                if let recap {
                    ShareLink(item: recap) { Text(verbatim: "Share recap") }.buttonStyle(.plGhost)
                } else {
                    Button { recap = render(w.start, w.this, w.before) } label: { Text(verbatim: "Make a recap image") }.buttonStyle(.plGhost)
                }
            }
        }
    }

    private func weekLabel(_ start: Date) -> String {
        let end = Calendar.current.date(byAdding: .day, value: 6, to: start) ?? start
        let sameMonth = Calendar.current.component(.month, from: start) == Calendar.current.component(.month, from: end)
        return "\(PLFormat.date(start, sameMonth ? "d" : "d MMM")) to \(PLFormat.date(end, "d MMM"))"
    }

    private func recapTiles(_ start: Date, _ this: [DailyMetric], _ before: [DailyMetric]) -> PLTiles {
        func item(_ label: String, _ value: (DailyMetric) -> Double?, _ text: (Double) -> String) -> PLTiles.Item {
            guard let now = PLFormat.mean(this.compactMap(value)) else { return .init("–", label) }
            let old = PLFormat.mean(before.compactMap(value))
            return .init(text(now), label, trend: old.map { now >= $0 ? 1 : -1 } ?? 0)
        }
        let from = Int(start.timeIntervalSince1970), count = state.workouts.filter { !$0.isSauna && $0.startTs >= from && $0.startTs < from + 7 * 86_400 }.count
        return PLTiles([item("Recovery", \.recovery) { "\(Int($0.rounded()))%" }, item("Sleep", \.totalSleepMin) { PLFormat.hm($0) }, .init("\(count)", "Workouts")])
    }

    private func render(_ start: Date, _ this: [DailyMetric], _ before: [DailyMetric]) -> URL? {
        let card = VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                PLTabIcon(tab: .lab, size: 28).foregroundStyle(PL.mint)
                Text(verbatim: "Pulse Lab").font(PL.fixed(20, .bold)).foregroundStyle(PL.ink)
            }
            Text(verbatim: "My week, \(weekLabel(start))").font(PL.fixed(15)).foregroundStyle(PL.mute)
            recapTiles(start, this, before)
        }
        .padding(22).frame(width: 360).background(PL.bg)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        guard let data = renderer.uiImage?.pngData() else { return nil }
        let url = NoopScratch.file("pulse-lab-week.png")
        return (try? data.write(to: url)) == nil ? nil : url
    }
}
