import SwiftUI
import StrandDesign

/// The strap buzz and the phone alarm, each with its own time, on the same days. Smart wake-up and snooze
/// apply to both.
struct PLAlarmSheet: View {
    @EnvironmentObject private var behavior: BehaviorStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var state: PLState
    @ObservedObject private var phone = PhoneAlarm.shared
    @AppStorage(SmartWakeController.windowKey) private var window = 0
    @AppStorage(StrapSnooze.minutesKey) private var snooze = 10
    @AppStorage(PhoneAlarm.enabledKey) private var phoneOn = false
    @AppStorage(PhoneAlarm.minutesKey) private var phoneMinutes = 7 * 60

    static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60 % 24, minutes % 60) }

    private var strapOn: Bool { behavior.smartAlarmEnabled }

    var body: some View {
        PLSheetPage(title: "Alarm") {
            alarm("Strap buzz", "Silent, on your wrist", on: Binding(get: { strapOn }, set: { behavior.smartAlarmEnabled = $0; changed() }),
                  minutes: Binding(get: { behavior.smartAlarmMinutes }, set: { behavior.smartAlarmMinutes = $0; changed() }))
            if PhoneAlarm.isSupported {
                alarm("Phone alarm", "Rings like the Clock app, even on silent or in Focus", on: Binding(get: { phoneOn }, set: { phoneOn = $0; changed() }),
                      minutes: Binding(get: { phoneMinutes }, set: { phoneMinutes = $0; changed() }))
            }
            if strapOn || phoneOn {
                days
                pick("Smart wake-up", smartText, SmartWakeController.windowChoices, $window)
                pick("Snooze", snoozeText, StrapSnooze.choices, Binding(get: { snooze }, set: { snooze = $0; StrapSnooze.registerButton(); changed() }))
                focus
                notes
            }
        }
        // Both alarms follow the days shown here, including days picked before the phone alarm had any.
        .onAppear {
            let stored = UserDefaults.standard.array(forKey: PhoneAlarm.weekdaysKey) as? [Int] ?? []
            if phoneOn, stored != behavior.smartAlarmWeekdays.sorted() { changed() }
        }
    }

    // MARK: Parts

    private func alarm(_ title: String, _ detail: String, on: Binding<Bool>, minutes: Binding<Int>) -> some View {
        PLInset {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: on) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title).font(PL.font(17, .bold)).foregroundStyle(PL.ink)
                        Text(verbatim: detail).plSmall()
                    }
                }
                .tint(PL.mint)
                if on.wrappedValue {
                    HStack {
                        Text(verbatim: "Time").font(PL.font(15)).foregroundStyle(PL.note)
                        Spacer()
                        DatePicker(selection: time(minutes), displayedComponents: .hourAndMinute) { Text(verbatim: "\(title) time") }
                            .labelsHidden().tint(PL.mint)
                    }
                }
            }
        }
    }

    private func pick(_ title: String, _ text: String, _ choices: [Int], _ value: Binding<Int>) -> some View {
        PLInset {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(verbatim: title).font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                    Spacer()
                    Text(verbatim: "minutes").plSmall()
                }
                PLSegment(options: choices.map { ($0, $0 == 0 ? "Off" : "\($0)") }, selection: value)
                Text(verbatim: text).plSmall()
            }
        }
    }

    private var smartText: String {
        guard window > 0 else { return "Wakes you a little earlier if you're in light sleep." }
        guard strapOn, phoneOn else {
            return "\(strapOn ? "Buzzes" : "Rings") up to \(window) min early if you're in light sleep. Wear the strap and leave Pulse Lab open in the background."
        }
        let gap = abs(phoneMinutes - behavior.smartAlarmMinutes)
        let both = gap == 0 ? "The strap and the phone go off together"
            : phoneMinutes > behavior.smartAlarmMinutes ? "The strap goes first and the phone follows \(gap) min later"
            : "The phone goes first and the strap follows \(gap) min later"
        return "\(both), up to \(window) min early if you're in light sleep. Leave Pulse Lab open in the background."
    }

    private var snoozeText: String {
        guard snooze > 0 else { return "No snooze button." }
        switch (strapOn, phoneOn) {
        case (true, true): return "Tap Snooze on the ringing alarm, or on the strap's notification on your phone."
        case (true, false): return "Tap Snooze on the strap's notification on your phone. Hold the notification if you don't see the button."
        default: return "Tap Snooze on the ringing alarm."
        }
    }

    /// Monday first. Every day on is stored as an empty set, which both alarms read as every day.
    private var days: some View {
        let chosen = behavior.smartAlarmWeekdays
        return HStack(spacing: 6) {
            ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                let selected = chosen.isEmpty || chosen.contains(day)
                Button { toggle(day) } label: {
                    Text(verbatim: ["S", "M", "T", "W", "T", "F", "S"][day - 1]).font(PL.fixed(14, .bold))
                        .foregroundStyle(selected ? PL.onMint : PL.mute)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? PL.mint : PL.card2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][day - 1]))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    /// The phone alarm is an AlarmKit alarm, which iOS lets through every Focus and silent mode. What Focus
    /// does hold back is ordinary notifications, and the strap's snooze button and backup are one of those.
    private var focus: some View {
        PLInset {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: "Focus and silent mode").font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                if phoneOn, PhoneAlarm.isSupported {
                    Text(verbatim: "The phone alarm still rings with silent mode, Do Not Disturb, Sleep or any other Focus on.").plSmall()
                }
                if strapOn {
                    Text(verbatim: "The strap still buzzes too. But Focus can hide and mute Pulse Lab's message on your phone\(snooze > 0 ? ", which has the strap's Snooze button" : "")\(phoneOn && PhoneAlarm.isSupported ? "" : ". Without the phone alarm, that message is the only sound your phone makes, and silent mode mutes it as well").").plSmall()
                    Text(verbatim: "To let it through: iPhone Settings, Focus, pick your Focus, Apps, then allow Pulse Lab.").plSmall()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var notes: some View {
        if let problem = phone.problem { Text(verbatim: problem).font(PL.font(13)).foregroundStyle(PL.warn) }
        if strapOn {
            if !WindDownNudge.perDayWakeOverrides.isEmpty {
                Button { state.sheet = .route(.alarms) } label: { Text(verbatim: "Some days have their own strap time. See them") }.buttonStyle(.plGhost)
            }
            if !live.connected { Text(verbatim: "The strap isn't connected. It gets this alarm the next time it connects.").plSmall() }
            Text(verbatim: "The strap buzz can miss a night, so keep the phone on when it matters.").plSmall()
        }
    }

    // MARK: Changes

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    minutes.wrappedValue = (c.hour ?? 7) * 60 + (c.minute ?? 0)
                })
    }

    private func toggle(_ day: Int) {
        var chosen = behavior.smartAlarmWeekdays.isEmpty ? Set(1...7) : behavior.smartAlarmWeekdays
        if chosen.contains(day) { chosen.remove(day) } else { chosen.insert(day) }
        // The last day stays on: turning the alarm off is the switch's job.
        guard !chosen.isEmpty else { return }
        behavior.smartAlarmWeekdays = chosen.count == 7 ? [] : chosen
        changed()
    }

    private func changed() {
        UserDefaults.standard.set(behavior.smartAlarmWeekdays.sorted(), forKey: PhoneAlarm.weekdaysKey)
        // A snooze or an early wake-up still to come belongs to the old settings.
        StrapSnooze.cancel()
        model.clearStrapAlarmOnce()
        model.applySmartAlarm()
        PhoneAlarm.shared.edited()
    }
}
