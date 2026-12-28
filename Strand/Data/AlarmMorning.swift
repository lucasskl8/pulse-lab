import Foundation

/// The wake-ups of one morning. The strap and the phone each have a time of their own on the same days,
/// and the smart wake-up moves both by the same amount, so the gap the wearer chose stays.
struct AlarmMorning: Equatable {
    /// nil when that alarm is off.
    let strap: Date?
    let phone: Date?

    var first: Date { [strap, phone].compactMap { $0 }.min() ?? .distantFuture }

    /// The next morning whose first alarm is still ahead. A morning already under way doesn't count: once
    /// the strap has buzzed, a later phone alarm is one the wearer wants at its own time.
    /// - Parameters:
    ///   - strapMinutes: minutes since midnight, or nil when the strap alarm is off. Same for `phoneMinutes`.
    ///   - weekdays: 1 for Sunday to 7 for Saturday. Empty means every day.
    ///   - strapOverrides: strap times that differ on some weekdays.
    static func next(strapMinutes: Int?, phoneMinutes: Int?, weekdays: Set<Int>, strapOverrides: [Int: Int] = [:],
                     from now: Date = Date(), calendar: Calendar = .current) -> AlarmMorning? {
        guard strapMinutes != nil || phoneMinutes != nil else { return nil }
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            guard weekdays.isEmpty || weekdays.contains(weekday) else { continue }
            func at(_ minutes: Int?) -> Date? {
                minutes.flatMap { calendar.date(bySettingHour: $0 / 60, minute: $0 % 60, second: 0, of: day) }
            }
            let morning = AlarmMorning(strap: at(strapMinutes.map { strapOverrides[weekday] ?? $0 }), phone: at(phoneMinutes))
            if morning.first > now, morning.first != .distantFuture { return morning }
        }
        return nil
    }

    /// The same morning with its first alarm at `now`.
    func waking(at now: Date) -> AlarmMorning {
        let early = first.timeIntervalSince(now)
        return AlarmMorning(strap: strap?.addingTimeInterval(-early), phone: phone?.addingTimeInterval(-early))
    }
}
