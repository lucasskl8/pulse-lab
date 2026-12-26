import XCTest
@testable import Strand

final class AlarmMorningTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        return c
    }()

    /// 28 December 2026 is a Monday.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func next(_ strap: Int?, _ phone: Int?, days: Set<Int> = [], overrides: [Int: Int] = [:], from now: Date) -> AlarmMorning? {
        AlarmMorning.next(strapMinutes: strap, phoneMinutes: phone, weekdays: days, strapOverrides: overrides, from: now, calendar: calendar)
    }

    func testEachAlarmKeepsItsOwnTime() {
        let morning = next(420, 450, from: at(28, 1))
        XCTAssertEqual(morning, AlarmMorning(strap: at(28, 7), phone: at(28, 7, 30)))
        XCTAssertEqual(morning?.first, at(28, 7))
        XCTAssertEqual(next(450, 420, from: at(28, 1))?.first, at(28, 7))
    }

    func testBothMoveByTheSameAmount() {
        let early = next(420, 450, from: at(28, 1))?.waking(at: at(28, 6, 40))
        XCTAssertEqual(early, AlarmMorning(strap: at(28, 6, 40), phone: at(28, 7, 10)))
    }

    func testTheLaterAlarmOfAMorningUnderWayIsLeftAlone() {
        XCTAssertEqual(next(420, 450, from: at(28, 7, 5))?.first, at(29, 7))
    }

    func testDaysAndOverrides() {
        XCTAssertEqual(next(420, nil, days: [4], from: at(28, 1)), AlarmMorning(strap: at(30, 7), phone: nil))
        XCTAssertEqual(next(420, 450, overrides: [2: 360], from: at(28, 1)), AlarmMorning(strap: at(28, 6), phone: at(28, 7, 30)))
    }

    func testNothingOnMeansNoMorning() {
        XCTAssertNil(next(nil, nil, from: at(28, 1)))
        XCTAssertEqual(next(nil, 450, from: at(28, 1))?.strap, nil)
    }
}
