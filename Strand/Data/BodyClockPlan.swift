import Foundation

/// What to aim for next to move, or steady, the body clock, worked out from when the wearer has slept.
/// Times are minutes after midnight.
///
/// It moves in small steps, 30 minutes a day to get up earlier and 60 to get up later, because the body
/// clock follows a later day more easily than an earlier one. Each step starts from the last few nights,
/// so a missed day only makes the plan longer. General guidance on light and timing, not medical advice.
struct BodyClockPlan: Equatable {
    enum Direction { case earlier, later, hold }

    /// Averages over up to 14 nights.
    let usualBed: Int
    let usualWake: Int
    /// How far the middle of the night sits from its usual time, on average.
    let varies: Int

    let direction: Direction
    let bed: Int
    let wake: Int
    /// Days until the wished-for time, 0 when it is reached or none is set.
    let daysLeft: Int

    /// When to get bright light: after getting up, or in the evening to move later.
    var light: (from: Int, to: Int) {
        direction == .later ? (Self.wrap(bed - 180), Self.wrap(bed - 60)) : (wake, Self.wrap(wake + 60))
    }
    var dimFrom: Int { Self.wrap(bed - (direction == .earlier ? 120 : 60)) }
    var lastCoffee: Int { Self.wrap(bed - 8 * 60) }

    static let minNights = 3
    static let earlierStep = 30
    static let laterStep = 60
    /// Closer than this counts as there.
    static let closeEnough = 15

    /// - Parameter nights: bedtime and wake-up of the main sleeps, newest first.
    static func make(nights: [(bed: Int, wake: Int)], goalWake: Int?) -> BodyClockPlan? {
        let recent = Array(nights.prefix(14))
        guard recent.count >= minNights, let bed = mean(recent.map(\.bed)), let wake = mean(recent.map(\.wake)),
              let now = mean(recent.prefix(3).map(\.wake)) else { return nil }
        let lengths = recent.map { wrap($0.wake - $0.bed) }
        let middles = recent.map { wrap($0.bed + wrap($0.wake - $0.bed) / 2) }
        let middle = mean(middles) ?? 0
        let varies = middles.map { abs(gap(from: middle, to: $0)) }.reduce(0, +) / middles.count
        // Between seven and a half and nine hours in bed, near what the wearer already does.
        let length = min(540, max(450, lengths.reduce(0, +) / lengths.count))

        let goal = goalWake ?? wake
        let away = goalWake == nil ? 0 : gap(from: now, to: goal)
        let direction: Direction = abs(away) <= closeEnough ? .hold : away < 0 ? .earlier : .later
        let step = direction == .earlier ? earlierStep : laterStep
        let next = abs(away) <= max(step, closeEnough) ? goal : wrap(now + (away < 0 ? -step : step))
        return BodyClockPlan(usualBed: bed, usualWake: wake, varies: varies, direction: direction,
                             bed: wrap(next - length), wake: next,
                             daysLeft: direction == .hold ? 0 : (abs(away) + step - 1) / step)
    }

    static func wrap(_ minutes: Int) -> Int { ((minutes % 1440) + 1440) % 1440 }

    /// The short way round the clock, from -719 to 720.
    static func gap(from a: Int, to b: Int) -> Int {
        let d = wrap(b - a)
        return d > 720 ? d - 1440 : d
    }

    /// Average time of day, so 23:30 and 00:30 make midnight. nil when the times cancel out.
    static func mean(_ times: [Int]) -> Int? {
        let angles = times.map { Double($0) / 1440 * 2 * .pi }
        let x = angles.reduce(0) { $0 + cos($1) }, y = angles.reduce(0) { $0 + sin($1) }
        guard (x * x + y * y).squareRoot() > 1e-6 * Double(max(1, times.count)) else { return nil }
        return wrap(Int((atan2(y, x) / (2 * .pi) * 1440).rounded()))
    }
}
