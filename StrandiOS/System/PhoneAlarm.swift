import Combine
import Foundation
import StrandDesign
import SwiftUI
#if canImport(AlarmKit)
import AlarmKit
#endif

/// The ringing phone alarm, through Apple's AlarmKit (iOS 26+): it rings like the Clock app, on the lock
/// screen and through silent mode, which a plain notification cannot. The strap's silent buzz is separate.
@MainActor
final class PhoneAlarm: ObservableObject {
    static let shared = PhoneAlarm()

    static let enabledKey = "pulselab.phoneAlarm.enabled"
    static let minutesKey = "pulselab.phoneAlarm.minutes"
    /// Calendar weekday numbers, 1 for Sunday. Empty means every day, as for the strap alarm.
    static let weekdaysKey = "pulselab.phoneAlarm.weekdays"
    private static let idKey = "pulselab.phoneAlarm.id"

    static var isSupported: Bool { if #available(iOS 26.0, *) { return true } else { return false } }

    /// Why the last change didn't take, or nil.
    @Published private(set) var problem: String?
    private var work: Task<Void, Never>?

    /// Schedules what the settings say now. Owned here and not by a screen, so closing the screen right
    /// after a change can't lose it. Quick changes (a turning wheel) end in one schedule.
    func settingsChanged() {
        let previous = work
        previous?.cancel()
        work = Task {
            await previous?.value
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await apply()
        }
    }

    private func apply() async {
        problem = nil
        #if canImport(AlarmKit)
        guard #available(iOS 26.0, *) else { return }
        let defaults = UserDefaults.standard
        let manager = AlarmManager.shared
        let old = defaults.string(forKey: Self.idKey).flatMap(UUID.init(uuidString:))
        guard defaults.bool(forKey: Self.enabledKey) else {
            if let old { try? manager.cancel(id: old) }
            defaults.removeObject(forKey: Self.idKey)
            return
        }
        do {
            guard try await manager.requestAuthorization() == .authorized else {
                problem = "Alarms are not allowed for Pulse Lab. Turn them on in the iPhone's Settings."
                defaults.set(false, forKey: Self.enabledKey)
                return
            }
            let alert = AlarmPresentation.Alert(
                title: "Wake up", stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle"))
            let attributes = AlarmAttributes<PulseLabAlarmMetadata>(
                presentation: AlarmPresentation(alert: alert), tintColor: StrandPalette.accent)
            let minutes = defaults.object(forKey: Self.minutesKey) as? Int ?? 7 * 60
            let days = defaults.array(forKey: Self.weekdaysKey) as? [Int] ?? []
            let names: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
            let chosen = names.enumerated().filter { days.isEmpty || days.contains($0.offset + 1) }.map(\.element)
            let schedule = Alarm.Schedule.relative(Alarm.Schedule.Relative(
                time: Alarm.Schedule.Relative.Time(hour: minutes / 60, minute: minutes % 60), repeats: .weekly(chosen)))
            let id = UUID()
            _ = try await manager.schedule(id: id, configuration: .alarm(schedule: schedule, attributes: attributes))
            defaults.set(id.uuidString, forKey: Self.idKey)
            // The old alarm goes only once the new one is set, so a failure never leaves the night without one.
            if let old { try? manager.cancel(id: old) }
        } catch {
            problem = "The phone alarm could not be changed: \(error.localizedDescription)"
        }
        #endif
    }
}

#if canImport(AlarmKit)
@available(iOS 26.0, *)
struct PulseLabAlarmMetadata: AlarmMetadata {}
#endif
