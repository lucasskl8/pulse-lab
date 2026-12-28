import XCTest
@testable import Strand
import WhoopStore

/// A workout started without a plan: exercises join as they are done.
final class DropInWorkoutTests: XCTestCase {
    private let t0 = 1_700_000_000
    private func added(_ name: String) -> LiftPlanItem { LiftPlanItem(exercise: name, addedInSession: true) }
    private func slot(_ e: Int, _ s: Int) -> LiftSlot { LiftSlot(exerciseIndex: e, setIndex: s) }

    func testOnlyAWorkoutWithoutPlannedLinesIsDropIn() {
        XCTAssertTrue(LiftSessionEngine(plan: [], startTs: t0).isDropIn)
        var planned = LiftSessionEngine(plan: [LiftPlanItem(exercise: "Squat")], startTs: t0)
        XCTAssertTrue(planned.addExercise(added("Row")))
        XCTAssertFalse(planned.isDropIn)
    }

    func testEachSetDoneMakesRoomForAnother() {
        var e = LiftSessionEngine(plan: [], startTs: t0)
        XCTAssertTrue(e.addExercise(added("Bench press")))
        e.advance(now: t0 + 10)
        e.advance(now: t0 + 40)
        XCTAssertEqual(e.slotAfter(slot(0, 1)), slot(0, 2))
        e.advance(now: t0 + 100)
        XCTAssertEqual(e.stage, .working(slot(0, 2)))
        XCTAssertEqual(e.sets.count, 1)
        e.undo()
        e.undo()
        XCTAssertEqual(e.stage, .working(slot(0, 1)))
        XCTAssertEqual(e.plan[0].targetSets, 1, "undoing the set takes the extra one back too")
    }

    func testAnExerciseAddedWhileRestingComesNext() {
        var e = LiftSessionEngine(plan: [], startTs: t0)
        XCTAssertTrue(e.addExercise(added("Bench press")))
        e.advance(now: t0 + 10)
        e.advance(now: t0 + 40)
        XCTAssertTrue(e.addExercise(added("Row")))
        e.advance(now: t0 + 100)
        XCTAssertEqual(e.stage, .working(slot(1, 1)))
    }

    func testAPlannedWorkoutKeepsItsSetCount() {
        var e = LiftSessionEngine(plan: [LiftPlanItem(exercise: "Squat", targetSets: 1)], startTs: t0)
        e.advance(now: t0 + 10)
        e.advance(now: t0 + 40)
        XCTAssertNil(e.slotAfter(slot(0, 1)))
        XCTAssertEqual(e.plan[0].targetSets, 1)
    }

    @MainActor func testOnlyDoneSetsAreSavedAndNothingIsAsked() {
        let c = LiftSessionController(buzz: { _ in }, setStrapHandler: { _ in })
        defer { c.discard() }
        c.start(plan: [], programId: nil, programName: "Drop-in workout")
        XCTAssertTrue(c.addExercise("Bench press", primaryMuscle: .chest, secondaryMuscles: []))
        c.advance()
        c.advance()
        XCTAssertEqual(c.engine?.unperformedSlots.count, 1)
        XCTAssertTrue(c.unfinishedSlots.isEmpty)
        XCTAssertEqual(c.setsToSave(completingUnfinished: false).map(\.slot), [slot(0, 1)])
        XCTAssertTrue(LiftSessionController.anyPerformed(c.setsToSave(completingUnfinished: false)),
                      "a set done counts even with no reps typed")
    }
}
