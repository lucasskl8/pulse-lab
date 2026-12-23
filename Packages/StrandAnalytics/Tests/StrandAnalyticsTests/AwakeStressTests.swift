import XCTest
@testable import StrandAnalytics
import WhoopProtocol

final class AwakeStressTests: XCTestCase {

    /// Constant heart rate over `[from, to)` hours, one sample a second.
    private func hr(_ from: Int, _ to: Int, _ bpm: Int) -> [HRSample] {
        (from * 3_600..<to * 3_600).map { HRSample(ts: $0, bpm: bpm) }
    }

    /// Wrist motion with `share` of the seconds above the movement threshold.
    private func motion(_ from: Int, _ to: Int, share: Double) -> [GravitySample] {
        var x = 0.0
        return (from * 3_600..<to * 3_600).map { ts in
            if Double(ts % 100) < share * 100 { x = x == 0 ? 0.5 : 0 }
            return GravitySample(ts: ts, x: x, y: 0, z: 1)
        }
    }

    private let baseline = AwakeStress.Baseline(stillHR: 78, movementSlope: 40, spread: 8)

    private func score(_ hr: [HRSample], _ gravity: [GravitySample],
                       sleep: [AwakeStress.Span] = [], workouts: [AwakeStress.Span] = [],
                       tz: Int = 0) -> DaytimeStress.Result {
        AwakeStress.analyze(hr: hr, gravity: gravity, sleep: sleep, workouts: workouts,
                            tzOffsetSeconds: tz, baseline: baseline)
    }

    func testLevelTracksSeveralInjectedElevations() throws {
        for (bpm, expected) in [(70, 0.807), (78, 1.5), (86, 2.193), (94, 2.642)] {
            let level = try XCTUnwrap(score(hr(12, 13, bpm), motion(12, 13, share: 0)).hours.first?.level)
            XCTAssertEqual(level, expected, accuracy: 0.001, "\(bpm) bpm")
        }
    }

    func testMovementExplainsPartOfTheHeartRate() throws {
        let still = try XCTUnwrap(score(hr(12, 13, 86), motion(12, 13, share: 0)).hours.first?.level)
        let moving = try XCTUnwrap(score(hr(12, 13, 86), motion(12, 13, share: 0.2)).hours.first?.level)
        XCTAssertGreaterThan(still, 2.0)
        XCTAssertEqual(moving, 1.5, accuracy: 0.02)
    }

    func testLateSleeperIsScoredByRecordedSleepNotTheClock() {
        let samples = hr(0, 2, 78) + hr(2, 11, 50) + hr(11, 14, 78)
        let res = score(samples, motion(0, 14, share: 0),
                        sleep: [.init(start: 2 * 3_600, end: 11 * 3_600)])
        XCTAssertEqual(res.scored.map(\.hour), [0, 1, 11, 12, 13])
        for p in res.scored { XCTAssertEqual(p.level ?? 0, 1.5, accuracy: 0.001) }
        XCTAssertEqual(res.hours.count, 14, "sleep stays in the row as a gap")
        XCTAssertEqual(res.activityMaskedHours, 0, "sleep is not movement")
    }

    func testExertionWorkoutsAndTheEpochAfterAreLeftOut() {
        let walk = score(hr(12, 13, 120), motion(12, 13, share: 0.6))
        XCTAssertNil(walk.hours.first?.level)
        XCTAssertEqual(walk.activityMaskedHours, 1)

        let ride = score(hr(12, 14, 130), motion(12, 14, share: 0),
                         workouts: [.init(start: 12 * 3_600, end: 13 * 3_600)])
        XCTAssertNil(ride.hours.first?.level)
        XCTAssertNotNil(ride.hours.last?.level)

        // Only the first five minutes after exertion are elevated, so the hour must still read usual.
        let settle = hr(12, 13, 120) + (13 * 3_600..<14 * 3_600).map {
            HRSample(ts: $0, bpm: $0 < 13 * 3_600 + 300 ? 120 : 78)
        }
        let after = score(settle, motion(12, 14, share: 0),
                          workouts: [.init(start: 12 * 3_600, end: 13 * 3_600)])
        XCTAssertEqual(after.hours.last?.level ?? 0, 1.5, accuracy: 0.001)
    }

    func testNoMotionDataIsNeverScored() {
        XCTAssertTrue(score(hr(12, 14, 90), []).scored.isEmpty)
    }

    func testLocalHourLabelsAndHalfHourTimeline() {
        let res = score(hr(12, 15, 78), motion(12, 15, share: 0), tz: 3_600)
        XCTAssertEqual(res.hours.map(\.hour), [13, 14, 15])
        XCTAssertEqual(res.hours.first?.startTs, 12 * 3_600)
        XCTAssertGreaterThan(res.timeline.count, res.hours.count)
    }

    func testSustainedHighCountsTheLatestRun() {
        let res = score(hr(10, 11, 70) + hr(11, 14, 95), motion(10, 14, share: 0))
        XCTAssertTrue(res.sustainedHigh)
        XCTAssertEqual(res.sustainedRun, 3)
        XCTAssertEqual(res.highStressMinutes, 180)
    }

    func testBaselineRecoversTheInjectedLineAndNeedsFourDays() throws {
        let stats = (0..<4).map { _ -> AwakeStress.DayStats in
            // Still at 70 or 86, then moving 20 % of the time at 78 or 94: level 78, slope 40, spread 8.
            let samples = hr(10, 11, 70) + hr(11, 12, 86) + hr(12, 13, 78) + hr(13, 14, 94)
            let grav = motion(10, 12, share: 0) + motion(12, 14, share: 0.2)
            return AwakeStress.dayStats(hr: samples, gravity: grav, sleep: [], workouts: [])
        }
        XCTAssertNil(AwakeStress.baseline(from: Array(stats.prefix(3))))
        let fit = try XCTUnwrap(AwakeStress.baseline(from: stats))
        XCTAssertEqual(fit.stillHR, 78, accuracy: 0.2)
        XCTAssertEqual(fit.movementSlope, 40, accuracy: 1)
        XCTAssertEqual(fit.spread, 8, accuracy: 0.1)
    }

    func testFlatHistoryKeepsAMinimumSpread() throws {
        let stats = (0..<4).map { _ in
            AwakeStress.dayStats(hr: hr(10, 12, 75), gravity: motion(10, 12, share: 0), sleep: [], workouts: [])
        }
        XCTAssertEqual(try XCTUnwrap(AwakeStress.baseline(from: stats)).spread, AwakeStress.minSpreadBPM)
    }
}
