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

    nonisolated static let enabledKey = "pulselab.phoneAlarm.enabled"
    static let minutesKey = "pulselab.phoneAlarm.minutes"
    /// Calendar weekday numbers, 1 for Sunday. Empty means every day, as for the strap alarm.
    static let weekdaysKey = "pulselab.phoneAlarm.weekdays"
    /// Every alarm this app has set with iOS, as identifiers. The first is the weekly one.
    private static let idsKey = "pulselab.phoneAlarm.ids"
    /// The single identifier earlier versions kept.
    private static let oldIdKey = "pulselab.phoneAlarm.id"
    private static let earlyIdKey = "pulselab.phoneAlarm.earlyId"
    /// Unix time of a usual ring that isn't needed any more, because the smart wake-up already rang.
    private static let skippedKey = "pulselab.phoneAlarm.skipped"
    /// The settings the scheduled alarms were made from.
    private static let madeFromKey = "pulselab.phoneAlarm.madeFrom"

    static var isSupported: Bool { if #available(iOS 26.0, *) { return true } else { return false } }
    static var minutes: Int { UserDefaults.standard.object(forKey: minutesKey) as? Int ?? 7 * 60 }

    /// Why the last change didn't take, or nil.
    @Published private(set) var problem: String?
    private var work: Task<Void, Never>?
    private var early: Task<Void, Never>?

    private var settings: String {
        let days = UserDefaults.standard.array(forKey: Self.weekdaysKey) as? [Int] ?? []
        return "\(Self.minutes) \(days.sorted()) \(StrapSnooze.minutes)"
    }

    /// The wearer changed the alarm: what they set now counts, also for a morning already begun.
    func edited() {
        UserDefaults.standard.removeObject(forKey: Self.skippedKey)
        settingsChanged()
    }

    /// Schedules what the settings say now. Owned here and not by a screen, so closing the screen right
    /// after a change can't lose it. Quick changes (a turning wheel) end in one schedule.
    private func settingsChanged() {
        #if DEBUG
        // Demo screenshots: no permission prompt over the screen.
        if CommandLine.arguments.contains("--demo-seed") { return }
        #endif
        let previous = work
        previous?.cancel()
        work = Task {
            await previous?.value
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await apply()
        }
    }

    /// An alarm set by an earlier version has no snooze, so it is set again once after an update.
    func refreshAtLaunch() {
        restoreAfterEarlyRing()
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: Self.enabledKey), defaults.string(forKey: Self.madeFromKey) != settings { settingsChanged() }
    }

    /// Goes back to the plain weekly alarm once the ring that was skipped has passed.
    func restoreAfterEarlyRing(now: Date = Date()) {
        let skipped = UserDefaults.standard.double(forKey: Self.skippedKey)
        guard skipped > 0, now.timeIntervalSince1970 > skipped else { return }
        UserDefaults.standard.removeObject(forKey: Self.skippedKey)
        settingsChanged()
    }

    /// Rings once at `date`, for the smart wake-up. The usual ring that morning is only dropped after iOS
    /// reports the early one is ringing, so if anything goes wrong the phone still rings at its own time.
    func ringEarly(at date: Date, insteadOf usual: Date) {
        #if canImport(AlarmKit)
        guard #available(iOS 26.0, *) else { return }
        early?.cancel()
        early = Task {
            let manager = AlarmManager.shared
            let id = UUID()
            do {
                try await schedule(id, .fixed(max(date, Date().addingTimeInterval(3))))
            } catch {
                problem = "The phone alarm could not ring early: \(error.localizedDescription)"
                return
            }
            UserDefaults.standard.set(id.uuidString, forKey: Self.earlyIdKey)
            for await alarms in manager.alarmUpdates {
                guard !Task.isCancelled, let alarm = alarms.first(where: { $0.id == id }) else { return }
                guard alarm.state == .alerting else { continue }
                if usual > Date() {
                    UserDefaults.standard.set(usual.timeIntervalSince1970, forKey: Self.skippedKey)
                    settingsChanged()
                }
                return
            }
        }
        #endif
    }

    private func apply() async {
        problem = nil
        #if canImport(AlarmKit)
        guard #available(iOS 26.0, *) else { return }
        let defaults = UserDefaults.standard
        let manager = AlarmManager.shared
        let old = ((defaults.stringArray(forKey: Self.idsKey) ?? []) + [defaults.string(forKey: Self.oldIdKey)].compactMap { $0 })
            .compactMap(UUID.init(uuidString:))
        guard defaults.bool(forKey: Self.enabledKey) else {
            early?.cancel()
            let ringing = defaults.string(forKey: Self.earlyIdKey).flatMap(UUID.init(uuidString:))
            for id in old + [ringing].compactMap({ $0 }) { try? manager.cancel(id: id) }
            for key in [Self.idsKey, Self.oldIdKey, Self.earlyIdKey, Self.skippedKey, Self.madeFromKey] { defaults.removeObject(forKey: key) }
            return
        }
        var new: [UUID] = []
        do {
            guard try await manager.requestAuthorization() == .authorized else {
                problem = "Alarms are not allowed for Pulse Lab. Turn them on in the iPhone's Settings."
                defaults.set(false, forKey: Self.enabledKey)
                return
            }
            let madeFrom = settings
            for schedule in schedules() {
                let id = UUID()
                try await self.schedule(id, schedule)
                new.append(id)
            }
            defaults.set(new.map(\.uuidString), forKey: Self.idsKey)
            defaults.set(madeFrom, forKey: Self.madeFromKey)
            defaults.removeObject(forKey: Self.oldIdKey)
            // The old alarms go only once the new ones are set, so a failure never leaves the night without one.
            for id in old { try? manager.cancel(id: id) }
        } catch {
            for id in new { try? manager.cancel(id: id) }
            problem = "The phone alarm could not be changed: \(error.localizedDescription)"
        }
        #endif
    }

    #if canImport(AlarmKit)
    /// The weekly alarm. While one ring is skipped, its weekday is taken out and set again for the week
    /// after, so nothing is missed even if the app isn't opened in between.
    @available(iOS 26.0, *)
    private func schedules() -> [Alarm.Schedule] {
        let defaults = UserDefaults.standard
        let minutes = Self.minutes
        let stored = (defaults.array(forKey: Self.weekdaysKey) as? [Int] ?? []).filter { (1...7).contains($0) }
        var days = Set(stored.isEmpty ? Array(1...7) : stored)
        var result: [Alarm.Schedule] = []
        let skipped = Date(timeIntervalSince1970: defaults.double(forKey: Self.skippedKey))
        if skipped > Date() {
            days.remove(Calendar.current.component(.weekday, from: skipped))
            if let week = Calendar.current.date(byAdding: .day, value: 7, to: skipped),
               let next = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: week) {
                result.append(.fixed(next))
            }
        }
        let names: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        if !days.isEmpty {
            result.insert(.relative(Alarm.Schedule.Relative(
                time: Alarm.Schedule.Relative.Time(hour: minutes / 60, minute: minutes % 60),
                repeats: .weekly(days.sorted().map { names[$0 - 1] }))), at: 0)
        }
        return result
    }

    @available(iOS 26.0, *)
    private func schedule(_ id: UUID, _ schedule: Alarm.Schedule) async throws {
        let snooze = StrapSnooze.minutes
        let stop = AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle")
        let presentation: AlarmPresentation
        if snooze > 0 {
            let alert = AlarmPresentation.Alert(
                title: "Wake up", stopButton: stop,
                secondaryButton: AlarmButton(text: "Snooze", textColor: .white, systemImageName: "zzz"),
                secondaryButtonBehavior: .countdown)
            presentation = AlarmPresentation(alert: alert, countdown: AlarmPresentation.Countdown(title: "Snoozed"))
        } else {
            presentation = AlarmPresentation(alert: AlarmPresentation.Alert(title: "Wake up", stopButton: stop))
        }
        let attributes = AlarmAttributes<PulseLabAlarmMetadata>(presentation: presentation, tintColor: StrandPalette.accent)
        _ = try await AlarmManager.shared.schedule(id: id, configuration: AlarmManager.AlarmConfiguration(
            countdownDuration: snooze > 0 ? Alarm.CountdownDuration(preAlert: nil, postAlert: Double(snooze * 60)) : nil,
            schedule: schedule, attributes: attributes))
    }
    #endif
}
