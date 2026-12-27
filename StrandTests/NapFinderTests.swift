import WhoopProtocol
import XCTest
@testable import Strand

final class NapFinderTests: XCTestCase {
    /// 10 hours of waking minutes at 85 bpm, with a still stretch at `bpm` from minute 200.
    private func day(still length: Int, bpm: Double, motion: Double = 0.003) -> [NapFinder.Minute] {
        (0..<600).map { i in
            let nap = i >= 200 && i < 200 + length
            return .init(ts: i * 60, motion: nap ? motion : 0.15, bpm: nap ? bpm : 85)
        }
    }

    func testFindsAShortNapWithALowHeartRate() {
        for length in [20, 35, 80] {
            XCTAssertEqual(NapFinder.find(day(still: length, bpm: 65), sleep: [], workouts: []), [200 * 60..<(200 + length) * 60])
        }
    }

    func testSittingStillIsNotANap() {
        XCTAssertEqual(NapFinder.find(day(still: 60, bpm: 80), sleep: [], workouts: []), [])
        XCTAssertEqual(NapFinder.find(day(still: 60, bpm: 65, motion: 0.05), sleep: [], workouts: []), [])
        XCTAssertEqual(NapFinder.find(day(still: 15, bpm: 65), sleep: [], workouts: []), [])
    }

    func testStirringOnceDoesNotSplitTheNap() {
        var minutes = day(still: 40, bpm: 65)
        minutes[215] = .init(ts: 215 * 60, motion: 0.2, bpm: 70)
        minutes[216] = .init(ts: 216 * 60, motion: 0.2, bpm: 70)
        XCTAssertEqual(NapFinder.find(minutes, sleep: [], workouts: []), [200 * 60..<240 * 60])
    }

    func testRecordedSleepAndWorkoutsAreLeftAlone() {
        let minutes = day(still: 40, bpm: 65)
        XCTAssertEqual(NapFinder.find(minutes, sleep: [260 * 60..<400 * 60], workouts: []), [], "20 minutes before a recorded sleep")
        XCTAssertEqual(NapFinder.find(minutes, sleep: [], workouts: [210 * 60..<220 * 60]), [])
    }

    func testMotionIsTheMeanChangePerSecond() {
        let gravity = (0..<60).map { GravitySample(ts: $0, x: $0 % 2 == 0 ? 0 : 0.1, y: 0, z: 1) }
        let minutes = NapFinder.minutes(gravity: gravity, bpm: [0: 60])
        XCTAssertEqual(minutes.count, 1)
        XCTAssertEqual(minutes[0].motion, 0.1, accuracy: 1e-9)
        XCTAssertEqual(NapFinder.minutes(gravity: Array(gravity.prefix(15)), bpm: [0: 60]), [], "too little of the minute")
    }
}
