import Foundation
import Combine
import UserNotifications

/// Pulse Lab smart wake-up (iOS).
///
/// The strap and phone alarms stay set at the wearer's times as the guaranteed latest wake-up. When a
/// window is chosen, this controller watches the heart rate the strap already streams in the background
/// before the morning's first alarm, and the first time the reading looks like lighter sleep it brings the
/// alarms forward: the first one goes off now and the other keeps its distance. If no heart rate arrives
/// (strap off, link down, app force-closed) nothing happens early.
///
/// The light-sleep decision is `SmartWakeWatcher`, the same heuristic as the Android smart alarm's
/// `SleepWindowWatcher` (com.noop.alarm). Ideas for the window flow came from OpenStrap Edge; no code is
/// taken from it.
@MainActor
final class SmartWakeController {
    static let shared = SmartWakeController()

    /// Minutes before the first alarm that the window opens. 0 turns the feature off.
    static let windowKey = "pulselab.smartWake.windowMinutes"
    static let windowChoices = [0, 10, 15, 20, 30, 45, 60]

    private weak var model: AppModel?
    private var cancellable: AnyCancellable?
    private var watcher = SmartWakeWatcher()
    /// The alarm date of the window the watcher was last reset for, so each night starts clean.
    private var windowDeadline: Date?

    private init() {}

    func attach(to model: AppModel) {
        self.model = model
        cancellable = model.live.$heartRate
            .receive(on: RunLoop.main)
            .sink { [weak self] hr in self?.tick(hr: hr) }
    }

    private func tick(hr: Int?, now: Date = Date()) {
        PhoneAlarm.shared.restoreAfterEarlyRing(now: now)
        guard let model, let hr, hr > 0 else { return }
        let window = UserDefaults.standard.integer(forKey: Self.windowKey)
        let defaults = UserDefaults.standard
        let phoneOn = PhoneAlarm.isSupported && defaults.bool(forKey: PhoneAlarm.enabledKey)
        guard window > 0,
              let morning = AlarmMorning.next(strapMinutes: model.behavior.smartAlarmEnabled ? model.behavior.smartAlarmMinutes : nil,
                                              phoneMinutes: phoneOn ? PhoneAlarm.minutes : nil,
                                              weekdays: model.behavior.smartAlarmWeekdays,
                                              strapOverrides: WindDownNudge.perDayWakeOverrides,
                                              from: now)
        else { return }
        let deadline = morning.first
        let opens = deadline.addingTimeInterval(-Double(window) * 60)
        guard now >= opens, now < deadline else { return }
        if windowDeadline != deadline {
            windowDeadline = deadline
            watcher.reset()
            model.live.append(log: AppModel.stamped("Smart wake: window open (\(window) min before alarm)"))
        }
        if watcher.shouldWake(bpm: hr) {
            let early = Int(deadline.timeIntervalSince(now) / 60)
            model.live.append(log: AppModel.stamped(
                "Smart wake: lighter sleep (HR \(hr), trough \(watcher.trough ?? 0)), waking \(early) min early"))
            wake(model, morning: morning, now: now)
        }
    }

    /// Brings the morning's alarms forward and says so in a notification, which also carries the snooze.
    private func wake(_ model: AppModel, morning: AlarmMorning, now: Date) {
        let early = morning.waking(at: now)
        if let strap = early.strap {
            if strap <= now { buzz(model) } else { model.setStrapAlarmOnce(at: strap) }
        }
        if let phone = early.phone, let usual = morning.phone { PhoneAlarm.shared.ringEarly(at: phone, insteadOf: usual) }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Good morning")
        content.body = String(localized: "You were in lighter sleep, so Pulse Lab woke you inside your wake window.")
        // The phone alarm makes its own noise at its own moment.
        content.sound = early.phone == nil ? .default : nil
        if early.strap != nil { content.categoryIdentifier = NotificationPresenter.strapAlarmCategoryId }
        let request = UNNotificationRequest(identifier: "pulselab.smartWake", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Three buzzes, 30 seconds apart. On a 5.0 a buzz can use up the alarm stored on the strap, so the
    /// alarm at the usual time is set again afterwards.
    private func buzz(_ model: AppModel) {
        model.buzzStrapOnce()
        for delay in [30.0, 60.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak model] in model?.buzzStrapOnce() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 75) { [weak model] in model?.applySmartAlarm() }
    }
}

/// Light-sleep detector for the wake window. Swift twin of Android's `SleepWindowWatcher`
/// (android/app/src/main/java/com/noop/alarm/SleepWindowWatcher.kt), same thresholds and order of checks.
///
/// During deep sleep heart rate sits near its nightly trough; in lighter sleep or on stirring it lifts above
/// it. The watcher tracks the lowest reading in the window and fires once when the current reading rises a
/// margin above that trough. A coarse "you're stirring" heuristic, not a sleep stage classifier.
struct SmartWakeWatcher {
    /// How far above the trough (bpm) counts as lighter sleep.
    var riseBpm = 6
    /// Readings needed before the trough is trusted.
    var minSamples = 30
    /// Readings above this are never a trough candidate (the user got up briefly).
    var troughCeilingBpm = 90

    private var troughBpm = Int.max
    private var sampleCount = 0
    private var fired = false

    /// The trough so far, or nil while no reading has qualified.
    var trough: Int? { troughBpm == Int.max ? nil : troughBpm }

    mutating func reset() {
        troughBpm = Int.max
        sampleCount = 0
        fired = false
    }

    /// Feed one reading. Returns true exactly once per window, on the first reading that looks lighter.
    mutating func shouldWake(bpm: Int) -> Bool {
        guard bpm > 0 else { return false }
        sampleCount += 1
        if bpm <= troughCeilingBpm && bpm < troughBpm { troughBpm = bpm }
        if fired { return false }
        if sampleCount < minSamples || troughBpm == Int.max { return false }
        if bpm >= troughBpm + riseBpm && bpm > troughBpm {
            fired = true
            return true
        }
        return false
    }
}
