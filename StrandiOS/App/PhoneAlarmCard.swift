import SwiftUI
import StrandDesign
#if canImport(AlarmKit)
import AlarmKit
#endif

/// A real phone wake alarm through Apple's AlarmKit (iOS 26+): it rings like the Clock app, on the lock
/// screen and through silent mode, which a plain notification cannot. Shown on the Alarms screen next to
/// the strap's silent buzz, which stays as an extra (Pulse Lab).
struct PhoneAlarmCard: View {
    @AppStorage("pulselab.phoneAlarm.enabled") private var enabled = false
    @AppStorage("pulselab.phoneAlarm.minutes") private var minutes = 7 * 60
    @AppStorage("pulselab.phoneAlarm.id") private var alarmId = ""
    @State private var message: String?

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Phone alarm").strandOverline()
                if #available(iOS 26.0, *) {
                    Toggle(isOn: $enabled) {
                        Text("Ring my phone every day")
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    .tint(StrandPalette.accent)
                    DatePicker("Wake time", selection: timeBinding, displayedComponents: .hourAndMinute)
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .disabled(!enabled)
                    Text("Rings like the Clock app, even on silent. The strap buzz below still works as an extra.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                } else {
                    Text("A ringing phone alarm needs iOS 26 or later.")
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                if let message {
                    Text(verbatim: message)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.statusWarning)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: enabled) { _, _ in Task { await apply() } }
        .onChange(of: minutes) { _, _ in Task { await apply() } }
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                minutes = (c.hour ?? 7) * 60 + (c.minute ?? 0)
            })
    }

    /// Cancel any alarm this card scheduled, then schedule the current one when enabled.
    private func apply() async {
        message = nil
        #if canImport(AlarmKit)
        guard #available(iOS 26.0, *) else { return }
        let manager = AlarmManager.shared
        if let old = UUID(uuidString: alarmId) { try? manager.cancel(id: old) }
        alarmId = ""
        guard enabled else { return }
        do {
            let auth = try await manager.requestAuthorization()
            guard auth == .authorized else {
                message = String(localized: "Alarms are not allowed for Pulse Lab. Turn them on in Settings.")
                enabled = false
                return
            }
            let alert = AlarmPresentation.Alert(
                title: "Wake up",
                stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle"))
            let attributes = AlarmAttributes<PulseLabAlarmMetadata>(
                presentation: AlarmPresentation(alert: alert), tintColor: StrandPalette.accent)
            let time = Alarm.Schedule.Relative.Time(hour: minutes / 60, minute: minutes % 60)
            let schedule = Alarm.Schedule.relative(Alarm.Schedule.Relative(
                time: time, repeats: .weekly([.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday])))
            let id = UUID()
            _ = try await manager.schedule(id: id, configuration: .alarm(schedule: schedule, attributes: attributes))
            alarmId = id.uuidString
        } catch {
            message = error.localizedDescription
        }
        #endif
    }
}

#if canImport(AlarmKit)
@available(iOS 26.0, *)
struct PulseLabAlarmMetadata: AlarmMetadata {}
#endif
