import StrandAnalytics
import StrandDesign
import SwiftUI

/// Body clock: when you usually sleep, the wake-up time you want, and what to aim for today to get there.
struct PLBodyClockSection: View {
    @EnvironmentObject private var state: PLState
    /// Wished-for wake-up in minutes after midnight, -1 to keep the usual one.
    @AppStorage("pulselab.bodyClock.wake") private var goal = -1

    private var nights: [(bed: Int, wake: Int)] {
        let cutoff = Int(Date().timeIntervalSince1970) - 21 * 86_400
        return state.nights.values.map(\.session).filter { $0.effectiveStartTs > cutoff && $0.endTs - $0.effectiveStartTs >= 3 * 3600 }
            .sorted { $0.endTs > $1.endTs }
            .map { (Self.minute($0.effectiveStartTs), Self.minute($0.endTs)) }
    }

    var body: some View {
        if let plan = BodyClockPlan.make(nights: nights, goalWake: goal < 0 ? nil : goal) {
            PLCard(title: "Your body clock", value: "last \(min(14, nights.count)) nights") {
                PLDayBar(rows: [("You now", plan.usualBed, plan.usualWake, PL.light), ("Aim", plan.bed, plan.wake, PL.sleep)])
                PLTiles([.init(Self.clock(plan.usualBed), "Usual bedtime"), .init(Self.clock(plan.usualWake), "Usual wake-up"),
                         .init("± \(plan.varies) min", "Varies by")])
                Text(verbatim: steadiness(plan)).plNote()
                PLHeartRhythm()
            }
            goalCard(plan)
            PLCard(title: "What to aim for", value: heading(plan)) {
                row("sun.max", "Get up", Self.clock(plan.wake), "Tomorrow, even if you slept badly. This moves your clock the most.", PL.warn)
                row("light.max", "Bright light", "\(Self.clock(plan.light.from)) to \(Self.clock(plan.light.to))",
                    plan.direction == .later ? "Bright light in the evening moves you later. Keep the morning softer." : "Go outside soon after getting up, even when it's cloudy.", PL.warn)
                row("cup.and.saucer", "Last coffee", Self.clock(plan.lastCoffee), "Caffeine stays in your body for hours.", PL.strain)
                row("moon", "Dim the lights", Self.clock(plan.dimFrom), "Fewer lamps and less screen from here on.", PL.sleep)
                row("bed.double", "Be in bed", Self.clock(plan.bed), "Lights out around this time.", PL.sleep)
                Button { state.sheet = .alarm } label: { Text(verbatim: "Set my alarm") }.buttonStyle(.plGhost)
            }
            Text(verbatim: "Tomorrow's times are worked out again from how you really slept. This is general advice about light and sleep, not medical advice.")
                .plSmall().padding(.horizontal, 2)
        } else {
            PLCard(title: "Your body clock") {
                let left = max(1, BodyClockPlan.minNights - nights.count)
                Text(verbatim: "\(left) more \(left == 1 ? "night" : "nights") with the strap and this shows when your body is used to sleeping, and what to change to move it.").plNote()
            }
        }
    }

    private func goalCard(_ plan: BodyClockPlan) -> some View {
        PLCard(title: "When do you want to wake up?") {
            PLSegment(options: [(false, "As now"), (true, "Another time")],
                      selection: Binding(get: { goal >= 0 }, set: { goal = $0 ? plan.usualWake / 15 * 15 : -1 }))
            if goal >= 0 {
                PLInset { PLAdjust(label: "Wake up at", value: Self.clock(goal), width: 64) { goal = BodyClockPlan.wrap(goal + $0 * 15) } }
                Text(verbatim: summary(plan)).plNote()
            }
        }
    }

    private func summary(_ plan: BodyClockPlan) -> String {
        let days = "About \(plan.daysLeft) \(plan.daysLeft == 1 ? "day" : "days")"
        switch plan.direction {
        case .hold: return "You're already there. Keep these times."
        case .earlier: return "\(days), getting up \(BodyClockPlan.earlierStep) minutes earlier each day."
        case .later: return "\(days), getting up up to an hour later each day."
        }
    }

    private func heading(_ plan: BodyClockPlan) -> String {
        switch plan.direction {
        case .hold: return "stay steady"
        case .earlier: return "moving earlier"
        case .later: return "moving later"
        }
    }

    private func steadiness(_ plan: BodyClockPlan) -> String {
        plan.varies > 45 ? "Your sleep times move around a lot. Getting up at the same time every day helps more than anything else."
            : plan.varies > 25 ? "Your sleep times move around a little. A steadier wake-up time would help."
            : "Your sleep times are steady, which keeps your body clock strong."
    }

    private func row(_ icon: String, _ title: String, _ time: String, _ why: String, _ color: Color) -> some View {
        PLInset {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 17)).foregroundStyle(color).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: title).font(PL.font(15)).foregroundStyle(PL.ink)
                        Spacer(minLength: 6)
                        Text(verbatim: time).font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                    }
                    Text(verbatim: why).plSmall()
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    static func minute(_ ts: Int) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(ts)))
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// A time of day in the app's own 12/24-hour setting.
    static func clock(_ minutes: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        return PLFormat.time(Int(date.timeIntervalSince1970))
    }
}

/// The wake-up time the day-and-night swing of the heart rate points to. On its own because `AppModel`
/// changes every second while the strap is live.
private struct PLHeartRhythm: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        if let phase = app.circadianPhase, phase.confidence == .solid,
           let window = CircadianEngine.idealSleepWindow(tempMinHour: phase.tempMinHour, durationHours: 8) {
            // To the half hour: the estimate is no finer than that.
            let wake = BodyClockPlan.wrap(Int((window.wakeHour * 2).rounded()) * 30)
            Text(verbatim: "Rough check: the rise and fall of your heart rate over two weeks fits waking around \(PLBodyClockSection.clock(wake)).").plSmall()
        }
    }
}

/// Sleep windows on one line from 18:00 to 18:00.
private struct PLDayBar: View {
    let rows: [(name: String, bed: Int, wake: Int, color: Color)]
    private static let start = 18 * 60

    var body: some View {
        VStack(spacing: 6) {
            ForEach(rows.indices, id: \.self) { i in
                HStack(spacing: 8) {
                    Text(verbatim: rows[i].name).font(PL.font(12.5)).foregroundStyle(PL.mute).frame(width: 56, alignment: .leading)
                    Canvas { ctx, size in
                        ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 7), with: .color(PL.track))
                        let from = CGFloat(BodyClockPlan.wrap(rows[i].bed - Self.start)) / 1440
                        let length = CGFloat(BodyClockPlan.wrap(rows[i].wake - rows[i].bed)) / 1440
                        // A sleep running past 18:00 goes on from the left edge.
                        for x in [from, from - 1] where x < 1 && x + length > 0 {
                            let left = max(0, x), right = min(1, x + length)
                            ctx.fill(Path(roundedRect: CGRect(x: left * size.width, y: 0, width: (right - left) * size.width, height: size.height), cornerRadius: 7),
                                     with: .color(rows[i].color))
                        }
                    }
                    .frame(height: 20)
                }
            }
            HStack(spacing: 8) {
                Color.clear.frame(width: 56, height: 1)
                PLAxis(labels: ["18:00", "00:00", "06:00", "12:00", "18:00"])
            }
        }
        .accessibilityHidden(true)
    }
}
