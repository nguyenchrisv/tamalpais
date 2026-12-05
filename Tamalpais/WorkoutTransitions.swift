import Foundation

/// Phases of a recorded ride. Pure type: no frameworks, unit-tested in CI.
enum WorkoutPhase: Equatable {
    case idle
    case running
    case paused
    case ended
}

/// Pure state machine guarding the user-driven workout actions
/// (start, pause, resume, end). The controller only applies a
/// transition when `next(after:from:)` returns non-nil, so illegal
/// calls (pausing an idle ride, resuming a running one, starting
/// twice) are well-defined no-ops.
enum WorkoutTransitions {
    enum Action: Equatable {
        case start, pause, resume, end
    }

    static func next(after action: Action, from phase: WorkoutPhase) -> WorkoutPhase? {
        switch (action, phase) {
        case (.start, .idle), (.start, .ended):
            // Starting a fresh ride after one has ended is legal.
            return .running
        case (.pause, .running):
            return .paused
        case (.resume, .paused):
            return .running
        case (.end, .running), (.end, .paused):
            return .ended
        default:
            return nil
        }
    }
}
