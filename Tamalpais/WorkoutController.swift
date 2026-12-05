import CoreLocation
import Foundation
import HealthKit

/// Records an outdoor cycling workout to HealthKit: start, pause, resume,
/// end, with the ride route attached. The screen-off case is covered by
/// the active HKWorkoutSession plus WKBackgroundModes workout-processing
/// (project.yml): watchOS keeps the app running while the workout is live.
///
/// All transitions go through the pure `WorkoutTransitions` machine, so
/// out-of-order calls (pause while idle, resume while running, double
/// start) are no-ops instead of HealthKit errors.
@MainActor
final class WorkoutController: NSObject, ObservableObject {
    @Published private(set) var phase: WorkoutPhase = .idle
    @Published private(set) var locationDenied = false
    @Published private(set) var lastError: String?

    private let healthStore = HKHealthStore()
    private let locations = RideLocationProvider()
    private var session: HKWorkoutSession?
    private var workoutBuilder: HKWorkoutBuilder?
    private var routeBuilder: HKWorkoutRouteBuilder?

    override private init() {
        super.init()
    }

    static let shared = WorkoutController()

    /// True when this device can record workouts (simulators: no).
    var healthDataAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    // MARK: Actions

    func start() {
        guard let next = WorkoutTransitions.next(after: .start, from: phase) else { return }
        phase = next
        Task { await beginWorkout() }
    }

    func pause() {
        guard let next = WorkoutTransitions.next(after: .pause, from: phase) else { return }
        phase = next
        session?.pause()
    }

    func resume() {
        guard let next = WorkoutTransitions.next(after: .resume, from: phase) else { return }
        phase = next
        session?.resume()
    }

    func end() {
        guard let next = WorkoutTransitions.next(after: .end, from: phase) else { return }
        phase = next
        session?.end()
        Task { await finishWorkout() }
    }

    // MARK: HealthKit plumbing

    private func beginWorkout() async {
        guard healthDataAvailable else {
            lastError = "HealthKit is not available on this device."
            return
        }
        // Share-only: the app writes workouts and routes, it never reads.
        let toShare: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
        do {
            try await healthStore.requestAuthorization(toShare: toShare, read: [])
        } catch {
            lastError = "Health permission request failed: \(error.localizedDescription)"
        }

        let config = HKWorkoutConfiguration()
        config.activityType = .cycling
        config.locationType = .outdoor

        let session: HKWorkoutSession
        do {
            session = try HKWorkoutSession(healthStore: healthStore, configuration: config)
        } catch {
            lastError = "Workout session failed: \(error.localizedDescription)"
            return
        }
        session.delegate = self

        let builder = HKWorkoutBuilder(healthStore: healthStore, configuration: config, device: .local())
        // The route builder is owned by the workout builder (watchOS pattern).
        let routeBuilder = builder.seriesBuilder(for: HKSeriesType.workoutRoute()) as? HKWorkoutRouteBuilder
        self.session = session
        self.workoutBuilder = builder
        self.routeBuilder = routeBuilder

        do {
            try await builder.beginCollection(at: .now)
        } catch {
            lastError = "Workout recording failed to start: \(error.localizedDescription)"
            return
        }
        do {
            try session.startActivity(with: .now)
        } catch {
            lastError = "Workout failed to activate: \(error.localizedDescription)"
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

    private func finishWorkout() async {
        defer {
            locations.stopUpdating()
            session = nil
            workoutBuilder = nil
            routeBuilder = nil
        }
        guard healthDataAvailable, let builder = workoutBuilder else { return }

        do {
            try await builder.endCollection(at: .now)
        } catch {
            lastError = "Workout collection failed to end: \(error.localizedDescription)"
        }
        let workout: HKWorkout?
        do {
            workout = try await builder.finishWorkout()
        } catch {
            lastError = "Workout failed to save: \(error.localizedDescription)"
            return
        }
        guard let workout, let routeBuilder = self.routeBuilder else { return }
        do {
            _ = try await routeBuilder.finishRoute(with: workout, metadata: nil)
        } catch {
            lastError = "Route failed to save: \(error.localizedDescription)"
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
                self?.lastError = "Route append failed: \(error.localizedDescription)"
            }
        }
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
            switch toState {
            case .paused:
                if let next = WorkoutTransitions.next(after: .pause, from: phase) { phase = next }
            case .running:
                if let next = WorkoutTransitions.next(after: .resume, from: phase) { phase = next }
            case .ended:
                if let next = WorkoutTransitions.next(after: .end, from: phase) { phase = next }
            default:
                break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            lastError = "Workout session error: \(error.localizedDescription)"
        }
    }
}
