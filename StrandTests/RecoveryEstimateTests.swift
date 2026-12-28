import XCTest
import StrandAnalytics
import WhoopStore
@testable import Strand

final class RecoveryEstimateTests: XCTestCase {
    private func day(_ d: Int, sleep: Double? = 450, rhr: Int? = 60, hrv: Double? = 50, recovery: Double? = nil) -> DailyMetric {
        DailyMetric(day: String(format: "2026-12-%02d", d), totalSleepMin: sleep, efficiency: nil, deepMin: nil, remMin: nil,
                    lightMin: nil, disturbances: nil, restingHr: rhr, avgHrv: hrv, recovery: recovery, strain: nil, exerciseCount: nil)
    }

    private func estimate(_ days: [DailyMetric], heart: [Double] = [], isToday: Bool = true) -> RecoveryEstimate? {
        RecoveryEstimate.make(days: days, day: "2026-12-10", isToday: isToday, heartRateToday: heart)
    }

    func testTheVeryFirstDayAlreadyHasANumber() {
        XCTAssertEqual(estimate([]), RecoveryEstimate(score: RecoveryScorer.populationMean, basis: .typical))
    }

    func testAScoreFromTheEngineIsNeverReplaced() {
        XCTAssertNil(estimate([day(10, recovery: 71)]))
    }

    func testAPastDayWithoutANightStaysEmpty() {
        XCTAssertNil(estimate([], heart: [60, 60, 60], isToday: false))
        XCTAssertNotNil(estimate([day(10)], isToday: false))
    }

    func testABetterFirstNightGivesAHigherEstimate() throws {
        let scores = try [(30.0, 72), (50, 60), (75, 52), (110, 45)].map { hrv, rhr in
            let e = try XCTUnwrap(estimate([day(10, rhr: rhr, hrv: hrv)]))
            XCTAssertEqual(e.basis, .lastNight)
            return e.score
        }
        XCTAssertEqual(scores, scores.sorted())
        XCTAssertLessThan(scores[0], 45)
        XCTAssertGreaterThan(scores[2], 67)
        XCTAssertTrue(scores.allSatisfy { (5...95).contains($0) })
    }

    func testOwnNightsReplaceTypicalValues() throws {
        // 75 ms is high for most people but ordinary for someone who always reads 75.
        let first = try XCTUnwrap(estimate([day(10, hrv: 75)])).score
        let usual = try XCTUnwrap(estimate([day(7, hrv: 75), day(8, hrv: 75), day(9, hrv: 75), day(10, hrv: 75)])).score
        XCTAssertLessThan(usual, first)
    }

    func testHeartRateAloneMovesTheScoreOnlyALittle() throws {
        let calm = try XCTUnwrap(estimate([], heart: [52, 55, 80, 90]))
        let raised = try XCTUnwrap(estimate([], heart: [95, 100, 120]))
        XCTAssertEqual(calm.basis, .heartRateToday)
        XCTAssertGreaterThan(calm.score, RecoveryScorer.populationMean)
        XCTAssertEqual(raised.score, RecoveryScorer.populationMean - 12, accuracy: 0.01)
        XCTAssertEqual(estimate([], heart: [52, 55])?.basis, .typical)
    }

    func testAMissedNightStartsFromRecentScores() {
        XCTAssertEqual(estimate([day(8, recovery: 80), day(9, recovery: 60)]), RecoveryEstimate(score: 70, basis: .recentDays))
    }
}
