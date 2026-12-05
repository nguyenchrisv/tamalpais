import CoreLocation
import Foundation
import HealthKit

/// Records an outdoor cycling workout to HealthKit: start, pause, resume,
/// end, with live distance/energy collection and the ride route attached.
/// The screen-off case is covered by the active HKWorkoutSession plus
/// WKBackgroundModes workout-processing (project.yml): watchOS keeps the
/// app running while the workout is live.
///
/// All user actions go through the pure `WorkoutTransitions` machine, so
/// out-of-order calls (pause while idle, resume while running, double
/// start) are no-ops instead of HealthKit errors. A ride can be started
/// again after one ends (`.ended` → `.start` begins a new workout).
///
/// Uses the session's associated `HKLiveWorkoutBuilder` with an
/// `HKLiveWorkoutDataSource` so Health saves distance, calories, and
/// pause-aware duration — a plain builder would save an empty ride.
@MainActor
final class WorkoutController: NSObject, ObservableObject {
    @Published private(set) var phase: WorkoutPhase = .idle
    @Published private(set) var locationDenied = false
    @Published private(set) var lastError: String?

    private let healthStore = HKHealthStore()
    private let locations = RideLocationProvider()
    private var session: HKWorkoutSession?
    private var workoutBuilder: HKLiveWorkoutBuilder?
    private var routeBuilder: HKWorkoutRouteBuilder?

    /// Session reached `.running` (activation complete).
    private var sessionRunning = false
    /// User paused before the session was live; asserted on activation.
    private var pauseIntent = false

    static let shared = WorkoutController()

    override private init() {
        super.init()
    }

    /// True when this device can record workouts (simulators: no).
    var healthDataAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    // MARK: Actions

    func start() {
        guard let next = WorkoutTransitions.next(after: .start, from: phase) else { return }
        phase = next
        lastError = nil
        Task { await beginWorkout() }
    }

    func pause() {
        guard let next = WorkoutTransitions.next(after: .pause, from: phase) else { return }
        phase = next
        if sessionRunning, let session {
            session.pause()
        } else {
            // Session not live yet (activation in progress): assert the
            // user's pause once it reaches `.running`, so the activation
            // echo can't undo it.
            pauseIntent = true
        }
    }

    func resume() {
        guard let next = WorkoutTransitions.next(after: .resume, from: phase) else { return }
        phase = next
        pauseIntent = false
        if sessionRunning {
            session?.resume()
        }
    }

    func end() {
        guard let next = WorkoutTransitions.next(after: .end, from: phase) else { return }
        phase = next
        pauseIntent = false
        sessionRunning = false
        locations.stopUpdating()
        // Capture the ride's objects now: a quick start() may already have
        // begun a new workout by the time the async finish runs.
        let session = self.session
        let builder = self.workoutBuilder
        let routeBuilder = self.routeBuilder
        session?.end()
        Task { await finishWorkout(session: session, builder: builder, routeBuilder: routeBuilder) }
    }

    // MARK: HealthKit plumbing

    private func beginWorkout() async {
        guard healthDataAvailable else {
            lastError = "HealthKit is not available on this device."
            phase = .idle
            return
        }
        // Share-only: the app writes workouts, routes, distance and energy,
        // it never reads.
        let toShare: Set<HKSampleType> = [
            HKObjectType.workoutType(),
            HKSeriesType.workoutRoute(),
            HKQuantityType.quantityType(forIdentifier: .distanceCycling)!,
            HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned)!,
        ]
        do {
            try await healthStore.requestAuthorization(toShare: toShare, read: [])
        } catch {
            lastError = "Health permission request failed: \(error.localizedDescription)"
            phase = .idle
            return
        }
        // W3: the rider may have tapped End while the permission sheet was up.
        if phase == .ended {
            phase = .idle
            return
        }

        let config = HKWorkoutConfiguration()
        config.activityType = .cycling
        config.locationType = .outdoor

        let session: HKWorkoutSession
        do {
            session = try HKWorkoutSession(healthStore: healthStore, configuration: config)
        } catch {
            lastError = "Workout session failed: \(error.localizedDescription)"
            phase = .idle
            return
        }
        session.delegate = self

        // The live builder is tied to the session and auto-collects the
        // quantities the data source infers from the cycling config.
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: config)
        let routeBuilder = builder.seriesBuilder(for: HKSeriesType.workoutRoute()) as? HKWorkoutRouteBuilder
        self.session = session
        self.workoutBuilder = builder
        self.routeBuilder = routeBuilder

        let startDate = Date()
        session.startActivity(with: startDate)
        do {
            try await builder.beginCollection(at: startDate)
        } catch {
            lastError = "Workout recording failed to start: \(error.localizedDescription)"
            self.session = nil
            self.workoutBuilder = nil
            self.routeBuilder = nil
            session.end()
            phase = .idle
            return
        }

        locations.onFixes = { [weak self] fixes in
            Task { @MainActor in self?.appendRouteLocations(fixes) }
        }
        locations.onDenied = { [weak self] in
            Task { @MainActor in self?.locationDenied = true }
        }
        locations.requestPermission()
        locations.startUpdating()
    }

    private func finishWorkout(
        session: HKWorkoutSession?,
        builder: HKLiveWorkoutBuilder?,
        routeBuilder: HKWorkoutRouteBuilder?
    ) async {
        // Only clear refs that still belong to THIS ride: a new workout
        // may have replaced them if the rider started again quickly.
        defer {
            if self.session === session { self.session = nil }
            if self.workoutBuilder === builder { self.workoutBuilder = nil }
            if self.routeBuilder === routeBuilder { self.routeBuilder = nil }
        }
        guard healthDataAvailable, let builder else { return }

        do {
            try await builder.endCollection(at: .now)
        } catch {
            setLastError("Workout collection failed to end: \(error.localizedDescription)")
        }
        let workout: HKWorkout?
        do {
            workout = try await builder.finishWorkout()
        } catch {
            setLastError("Workout failed to save: \(error.localizedDescription)")
            return
        }
        guard let workout, let routeBuilder else { return }
        do {
            _ = try await routeBuilder.finishRoute(with: workout, metadata: nil)
        } catch {
            setLastError("Route failed to save: \(error.localizedDescription)")
        }
    }

    private func appendRouteLocations(_ fixes: [CLLocation]) {
        guard phase == .running, let routeBuilder = routeBuilder, !fixes.isEmpty else { return }
        // Apple's guidance: don't store fixes worse than 50 m accuracy.
        let usable = fixes.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 50 }
        guard !usable.isEmpty else { return }
        routeBuilder.insertRouteData(usable) { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in
                self?.setLastError("Route append failed: \(error.localizedDescription)")
            }
        }
    }

    /// First failure wins: later steps of a failing ride shouldn't erase
    /// the original cause from the UI.
    private func setLastError(_ message: String) {
        guard lastError == nil else { return }
        lastError = message
    }
}

// MARK: HKWorkoutSessionDelegate

extension WorkoutController: HKWorkoutSessionDelegate {
    // Delegate callbacks arrive on a background queue; hop to the actor.
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        Task { @MainActor in
            // Ignore echoes from a previous ride's session.
            guard workoutSession === session else { return }
            switch toState {
            case .running:
                sessionRunning = true
                if pauseIntent {
                    // The rider paused during activation (e.g. permission
                    // sheets): assert it now instead of "resuming".
                    pauseIntent = false
                    phase = .paused
                    workoutSession.pause()
                } else if phase == .idle {
                    phase = .running
                }
                // phase == .paused without pauseIntent: a user pause whose
                // session.pause() is in flight — leave it alone.
            case .paused:
                // System-driven pause sync only; never auto-resume here.
                if phase == .running { phase = .paused }
            case .ended:
                if phase != .ended { phase = .ended }
                sessionRunning = false
            default:
                break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            guard workoutSession === session else { return }
            setLastError("Workout session error: \(error.localizedDescription)")
        }
    }
}
