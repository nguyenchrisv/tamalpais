import XCTest

@testable import Tamalpais

final class WorkoutTransitionsTests: XCTestCase {
    // MARK: Legal transitions

    func testStartFromIdleRuns() {
        XCTAssertEqual(WorkoutTransitions.next(after: .start, from: .idle), .running)
    }

    func testPauseFromRunningPauses() {
        XCTAssertEqual(WorkoutTransitions.next(after: .pause, from: .running), .paused)
    }

    func testResumeFromPausedRuns() {
        XCTAssertEqual(WorkoutTransitions.next(after: .resume, from: .paused), .running)
    }

    func testEndFromRunningEnds() {
        XCTAssertEqual(WorkoutTransitions.next(after: .end, from: .running), .ended)
    }

    func testEndFromPausedEnds() {
        XCTAssertEqual(WorkoutTransitions.next(after: .end, from: .paused), .ended)
    }

    // MARK: Illegal transitions are rejected (nil → controller no-op)

    func testCannotStartUnlessIdleOrEnded() {
        XCTAssertNil(WorkoutTransitions.next(after: .start, from: .running))
        XCTAssertNil(WorkoutTransitions.next(after: .start, from: .paused))
    }

    func testStartFromEndedStartsNewRide() {
        XCTAssertEqual(WorkoutTransitions.next(after: .start, from: .ended), .running)
    }

    func testCannotPauseUnlessRunning() {
        XCTAssertNil(WorkoutTransitions.next(after: .pause, from: .idle))
        XCTAssertNil(WorkoutTransitions.next(after: .pause, from: .paused))
        XCTAssertNil(WorkoutTransitions.next(after: .pause, from: .ended))
    }

    func testCannotResumeUnlessPaused() {
        XCTAssertNil(WorkoutTransitions.next(after: .resume, from: .idle))
        XCTAssertNil(WorkoutTransitions.next(after: .resume, from: .running))
        XCTAssertNil(WorkoutTransitions.next(after: .resume, from: .ended))
    }

    func testCannotEndUnlessRunningOrPaused() {
        XCTAssertNil(WorkoutTransitions.next(after: .end, from: .idle))
        XCTAssertNil(WorkoutTransitions.next(after: .end, from: .ended))
    }

    // MARK: Full-session walk-through

    func testFullSessionLifecycle() {
        var phase = WorkoutPhase.idle
        let step: (WorkoutTransitions.Action) -> Void = { action in
            phase = WorkoutTransitions.next(after: action, from: phase) ?? phase
        }
        step(.pause) // no-op: not started yet
        XCTAssertEqual(phase, .idle)
        step(.start)
        XCTAssertEqual(phase, .running)
        step(.pause)
        XCTAssertEqual(phase, .paused)
        step(.resume)
        XCTAssertEqual(phase, .running)
        step(.pause)
        step(.end)
        XCTAssertEqual(phase, .ended)
        step(.resume) // no-op: ride over
        XCTAssertEqual(phase, .ended)
        // A new ride can start after the previous one ended.
        step(.start)
        XCTAssertEqual(phase, .running)
        step(.end)
        XCTAssertEqual(phase, .ended)
    }
}
