import XCTest
@testable import Strand

final class BodyClockPlanTests: XCTestCase {
    private func nights(_ bed: Int, _ wake: Int, _ count: Int = 14) -> [(bed: Int, wake: Int)] { Array(repeating: (bed, wake), count: count) }

    func testNeedsThreeNights() {
        XCTAssertNil(BodyClockPlan.make(nights: nights(60, 540, 2), goalWake: nil))
        XCTAssertNotNil(BodyClockPlan.make(nights: nights(60, 540, 3), goalWake: nil))
    }

    func testAveragesAcrossMidnight() {
        let plan = BodyClockPlan.make(nights: [(1410, 450), (30, 510), (0, 480)], goalWake: nil)
        XCTAssertEqual(plan?.usualBed, 0)
        XCTAssertEqual(plan?.usualWake, 480)
        XCTAssertEqual(plan?.varies, 20)
    }

    func testMovesEarlierHalfAnHourADay() {
        // Asleep 02:30 to 10:30, wants 08:00.
        let plan = BodyClockPlan.make(nights: nights(150, 630), goalWake: 480)
        XCTAssertEqual(plan?.direction, .earlier)
        XCTAssertEqual(plan?.wake, 600)
        XCTAssertEqual(plan?.bed, 120)
        XCTAssertEqual(plan?.daysLeft, 5)
        XCTAssertEqual(plan?.dimFrom, 0)
        XCTAssertEqual(plan?.lastCoffee, 1080)
    }

    func testMovesLaterAnHourADayWithEveningLight() {
        let plan = BodyClockPlan.make(nights: nights(1320, 360), goalWake: 510)
        XCTAssertEqual(plan?.direction, .later)
        XCTAssertEqual(plan?.wake, 420)
        XCTAssertEqual(plan?.daysLeft, 3)
        XCTAssertEqual(plan?.light.from, 1200)
        XCTAssertEqual(plan?.light.to, 1320)
    }

    func testStartsFromTheLastNightsNotTheAverage() {
        // Three nights into the plan the next step must not go back to the old habit.
        let plan = BodyClockPlan.make(nights: nights(60, 540, 3) + nights(150, 630, 11), goalWake: 480)
        XCTAssertEqual(plan?.wake, 510)
        XCTAssertEqual(plan?.daysLeft, 2)
    }

    func testHoldsOnceThere() {
        let plan = BodyClockPlan.make(nights: nights(0, 490), goalWake: 480)
        XCTAssertEqual(plan?.direction, .hold)
        XCTAssertEqual(plan?.wake, 480)
        XCTAssertEqual(plan?.daysLeft, 0)
    }

    func testNightLengthStaysReasonable() {
        XCTAssertEqual(BodyClockPlan.make(nights: nights(180, 480), goalWake: nil)?.bed, 30)
        XCTAssertEqual(BodyClockPlan.make(nights: nights(1260, 540), goalWake: nil)?.bed, 0)
    }
}
