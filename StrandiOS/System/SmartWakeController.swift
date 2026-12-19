import Foundation
import Combine
import UserNotifications

/// Pulse Lab smart wake window (iOS).
///
/// The strap's firmware alarm stays armed at the user's wake time as the guaranteed latest wake-up. When a
/// wake window is set (15, 30 or 45 minutes), this controller watches the heart rate the strap already
/// streams in the background during that window, and buzzes the strap early the first time the reading
/// looks like lighter sleep. If no heart rate arrives (strap off, link down, app force-closed) nothing
/// happens early and the firmware alarm wakes the user at the set time.
///
/// The light-sleep decision is `SmartWakeWatcher`, the same heuristic as the Android smart alarm's
/// `SleepWindowWatcher` (com.noop.alarm). Ideas for the window flow came from OpenStrap Edge; no code is
/// taken from it.
@MainActor
final class SmartWakeController {
    static let shared = SmartWakeController()

    /// Minutes before the alarm time that the window opens. 0 turns the feature off.
    static let windowKey = "pulselab.smartWake.windowMinutes"
    static let windowChoices = [0, 15, 30, 45]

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
        guard let model, let hr, hr > 0 else { return }
        let window = UserDefaults.standard.integer(forKey: Self.windowKey)
        guard window > 0, model.behavior.smartAlarmEnabled,
              let deadline = AppModel.nextSmartAlarmDate(minutes: model.behavior.smartAlarmMinutes,
                                                         weekdays: model.behavior.smartAlarmWeekdays,
                                                         overrides: WindDownNudge.perDayWakeOverrides,
                                                         from: now)
        else { return }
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
            wake(model)
        }
    }

    /// Buzz the strap three times, 30 seconds apart, and post a phone notification.
    private func wake(_ model: AppModel) {
        model.buzzStrapOnce()
        for delay in [30.0, 60.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak model] in
                model?.buzzStrapOnce()
            }
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Good morning")
        content.body = String(localized: "You were in lighter sleep, so Pulse Lab woke you inside your wake window.")
        content.sound = .default
        let request = UNNotificationRequest(identifier: "pulselab.smartWake", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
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
