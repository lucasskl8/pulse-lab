import XCTest
@testable import StrandAnalytics

final class SkiDayClassifierTests: XCTestCase {
    /// Builds a synthetic day from (seconds, moving?, bpm, stepsPerMinute) blocks.
    private func day(_ blocks: [(Int, Bool, Int, Int)], start: Int = 1_000_000)
        -> (Int, Int, [SkiMotionSample], [SkiHRSample], [SkiStepSample]) {
        var t = start, steps = 0
        var m: [SkiMotionSample] = [], h: [SkiHRSample] = [], s: [SkiStepSample] = []
        for (secs, moving, bpm, spm) in blocks {
            for k in 0..<secs {
                m.append(SkiMotionSample(ts: t, dynAccelG: moving ? 0.9 : 0.05))
                h.append(SkiHRSample(ts: t, bpm: bpm))
                if k % 60 == 0 { steps += spm }
                s.append(SkiStepSample(ts: t, counter: steps))
                t += 1
            }
        }
        return (start, t, m, h, s)
    }

    func testRunLiftRunWithLunch() {
        let (a, b, m, h, s) = day([
            (300, true, 140, 20),   // run 5 min
            (420, false, 100, 0),   // chairlift 7 min
            (240, true, 150, 20),   // run 4 min
            (2400, false, 105, 15), // lunch 40 min
            (360, true, 135, 20),   // run 6 min
        ])
        let c = SkiDayClassifier()
        let segs = c.classify(start: a, end: b, motion: m, heartRate: h, steps: s)
        XCTAssertEqual(segs.map(\.state), [.run, .lift, .run, .breakTime, .run])
        let sum = c.summarize(segs)
        XCTAssertEqual(sum.runs, 3)
        XCTAssertEqual(sum.lifts, 1)
        XCTAssertEqual(sum.maxBpm, 150)
        XCTAssertNil(sum.maxSpeedMps)
        XCTAssertGreaterThan(sum.avgRunBpm ?? 0, sum.avgLiftBpm ?? 999)
    }

    func testOneQuietWindowDoesNotSplitARun() {
        let (a, b, m, h, s) = day([(300, true, 140, 20), (30, false, 140, 0), (300, true, 140, 20)])
        let segs = SkiDayClassifier().classify(start: a, end: b, motion: m, heartRate: h, steps: s)
        XCTAssertEqual(segs.map(\.state), [.run])
    }

    func testShortStillIsAStopNotALift() {
        let (a, b, m, h, s) = day([(300, true, 140, 20), (90, false, 120, 0), (300, true, 140, 20)])
        let segs = SkiDayClassifier().classify(start: a, end: b, motion: m, heartRate: h, steps: s)
        XCTAssertEqual(segs.map(\.state), [.run, .stop, .run])
    }

    func testGPSClimbMakesALongStillSegmentALiftAndGivesSpeed() {
        let (a, b, m, h, s) = day([(300, true, 140, 20), (1200, false, 100, 0), (300, true, 140, 20)])
        var gps: [SkiGPSSample] = []
        for t in a..<b {
            let i = t - a
            var alt = 0.0
            var speed = 0.0
            if i < 300 {
                alt = 2000.0 - Double(i)
                speed = (i == 150) ? 80.0 : 15.0
            } else if i < 1500 {
                alt = 1700.0 + Double(i - 300) * 0.5
                speed = 4.0
            } else {
                alt = 2300.0 - Double(i - 1500)
                speed = 12.0
            }
            gps.append(SkiGPSSample(ts: t, altitudeM: alt, speedMps: speed))
        }
        let c = SkiDayClassifier()
        let segs = c.classify(start: a, end: b, motion: m, heartRate: h, steps: s, gps: gps)
        XCTAssertEqual(segs.map(\.state), [.run, .lift, .run])
        let sum = c.summarize(segs)
        XCTAssertEqual(sum.maxSpeedMps, 15)       // the 80 m/s glitch is ignored
        XCTAssertNotNil(sum.verticalDownMeters)
    }

    func testEmptyInput() {
        XCTAssertEqual(SkiDayClassifier().classify(start: 10, end: 10, motion: [], heartRate: []), [])
    }
}
