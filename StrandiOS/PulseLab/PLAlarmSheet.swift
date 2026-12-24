import SwiftUI
import StrandDesign

/// One wake-up time, the days, and what wakes you: the strap, the phone or both.
struct PLAlarmSheet: View {
    @EnvironmentObject private var behavior: BehaviorStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var state: PLState
    @ObservedObject private var phone = PhoneAlarm.shared
    @AppStorage(SmartWakeController.windowKey) private var window = 0
    @AppStorage(PhoneAlarm.enabledKey) private var phoneOn = false
    @AppStorage(PhoneAlarm.minutesKey) private var phoneMinutes = 7 * 60

    static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60 % 24, minutes % 60) }

    private var on: Bool { behavior.smartAlarmEnabled || phoneOn }
    /// The time on the wheel. It is the strap's unless only the phone is on.
    private var minutes: Int { phoneOn && !behavior.smartAlarmEnabled ? phoneMinutes : behavior.smartAlarmMinutes }

    var body: some View {
        PLSheetPage(title: "Alarm") {
            PLInset {
                Toggle(isOn: Binding(get: { on }, set: { setAll($0) })) {
                    Text(verbatim: on ? "Wake me at \(Self.clock(minutes))" : "Alarm off").font(PL.font(17, .bold)).foregroundStyle(PL.ink)
                }
                .tint(PL.mint)
            }
            if on {
                DatePicker(selection: time, displayedComponents: .hourAndMinute) { Text(verbatim: "Wake time") }
                    .labelsHidden().datePickerStyle(.wheel).frame(height: 150).clipped().frame(maxWidth: .infinity)
                days
                VStack(spacing: 8) {
                    choice("Strap buzz", "Silent, on your wrist.", Binding(get: { behavior.smartAlarmEnabled }, set: { setStrap($0) }))
                    if behavior.smartAlarmEnabled {
                        choice("Earlier if I'm in light sleep", "Buzzes up to \(window > 0 ? window : 30) min before. Keep Pulse Lab open in the background.",
                               Binding(get: { window > 0 }, set: { window = $0 ? 30 : 0 }))
                    }
                    if PhoneAlarm.isSupported {
                        choice("Phone rings", "Like the Clock app, even on silent.", Binding(get: { phoneOn }, set: { setPhone($0) }))
                    }
                }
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

    private func choice(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        PLInset {
            Toggle(isOn: value) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                    Text(verbatim: detail).plSmall()
                }
            }
            .tint(PL.mint)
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

    @ViewBuilder private var notes: some View {
        if let problem = phone.problem { Text(verbatim: problem).font(PL.font(13)).foregroundStyle(PL.warn) }
        if behavior.smartAlarmEnabled, phoneOn, phoneMinutes != behavior.smartAlarmMinutes {
            Button { setTime(behavior.smartAlarmMinutes) } label: {
                Text(verbatim: "The phone still rings at \(Self.clock(phoneMinutes)). Use \(Self.clock(behavior.smartAlarmMinutes)) for both")
            }
            .buttonStyle(.plGhost)
        }
        if behavior.smartAlarmEnabled {
            if !WindDownNudge.perDayWakeOverrides.isEmpty {
                Button { state.sheet = .route(.alarms) } label: { Text(verbatim: "Some days have their own strap time. See them") }.buttonStyle(.plGhost)
            }
            if !live.connected { Text(verbatim: "The strap isn't connected. It gets this alarm the next time it connects.").plSmall() }
            Text(verbatim: "The strap buzz can miss a night, so keep the phone on when it matters.").plSmall()
        }
    }

    // MARK: Changes

    private var time: Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() },
                set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    setTime((c.hour ?? 7) * 60 + (c.minute ?? 0))
                })
    }

    private func setTime(_ minutes: Int) {
        behavior.smartAlarmMinutes = minutes
        phoneMinutes = minutes
        changed()
    }

    private func toggle(_ day: Int) {
        var chosen = behavior.smartAlarmWeekdays.isEmpty ? Set(1...7) : behavior.smartAlarmWeekdays
        if chosen.contains(day) { chosen.remove(day) } else { chosen.insert(day) }
        // The last day stays on: turning the alarm off is the switch's job.
        guard !chosen.isEmpty else { return }
        behavior.smartAlarmWeekdays = chosen.count == 7 ? [] : chosen
        changed()
    }

    private func setAll(_ value: Bool) {
        if value { behavior.smartAlarmMinutes = minutes; phoneMinutes = minutes }
        behavior.smartAlarmEnabled = value
        phoneOn = value && PhoneAlarm.isSupported
        changed()
    }

    private func setStrap(_ value: Bool) {
        // Turned on beside the phone, it takes the phone's time rather than an old one of its own.
        if value { behavior.smartAlarmMinutes = minutes }
        behavior.smartAlarmEnabled = value
        changed()
    }

    private func setPhone(_ value: Bool) {
        if value { phoneMinutes = minutes }
        phoneOn = value
        changed()
    }

    private func changed() {
        UserDefaults.standard.set(behavior.smartAlarmWeekdays.sorted(), forKey: PhoneAlarm.weekdaysKey)
        model.applySmartAlarm()
        PhoneAlarm.shared.settingsChanged()
    }
}
