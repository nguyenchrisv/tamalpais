import XCTest
@testable import Tamalpais

final class RideMetricsTests: XCTestCase {
    // Start near Mill Valley; 1 degree of latitude is ~111,195 m.
    private let lat0 = 37.9000, lon0 = -122.5400
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let metersPerDegLat = 111_195.08

    /// A fix `north` metres north of the start, `t` seconds in.
    private func fix(_ t: Double, north: Double, east: Double = 0,
                     accuracy: Double = 5, speed: Double = -1) -> LocationSample {
        let lat = lat0 + north / metersPerDegLat
        let lon = lon0 + east / (metersPerDegLat * cos(lat0 * .pi / 180))
        return LocationSample(timestamp: t0.addingTimeInterval(t), latitude: lat, longitude: lon,
                              horizontalAccuracy: accuracy, speed: speed)
    }

    /// Deterministic pseudo-random noise in [-1, 1].
    private func noise(_ i: Int, _ salt: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: i &* 2_654_435_761 &+ salt &* 40_503)
        x ^= x >> 13; x = x &* 0x5bd1e995; x ^= x >> 15
        return Double(x % 2001) / 1000 - 1
    }

    /// Rides north at `v` m/s from `fromT` to `toT` at 1 Hz, starting at `north`. Returns the end position.
    @discardableResult
    private func ride(_ e: inout RideMetricsEngine, from fromT: Int, to toT: Int,
                      v: Double, north: Double, useReceiverSpeed: Bool = true) -> Double {
        var pos = north
        for t in fromT...toT {
            pos = north + v * Double(t - fromT)
            e.ingest(fix(Double(t), north: pos, speed: useReceiverSpeed ? v : -1))
        }
        return pos
    }

    // MARK: Speed, distance, time

    func testSteadyRideDistanceSpeedAndTimes() {
        var e = RideMetricsEngine()
        ride(&e, from: 0, to: 60, v: 5, north: 0)
        let m = e.metrics(at: t0.addingTimeInterval(60))
        XCTAssertEqual(m.distanceMeters, 300, accuracy: 1)
        XCTAssertEqual(m.currentSpeed, 5, accuracy: 0.01)
        XCTAssertEqual(m.elapsed, 60, accuracy: 0.001)
        XCTAssertEqual(m.movingTime, 60, accuracy: 0.001)
        XCTAssertFalse(m.isAutoPaused)
    }

    func testSpeedDerivedFromPositionsWhenReceiverSpeedInvalid() {
        var e = RideMetricsEngine()
        ride(&e, from: 0, to: 20, v: 8, north: 0, useReceiverSpeed: false)
        let m = e.metrics(at: t0.addingTimeInterval(20))
        XCTAssertEqual(m.currentSpeed, 8, accuracy: 0.05)
        XCTAssertEqual(m.distanceMeters, 160, accuracy: 1)
    }

    func testElapsedKeepsRunningBetweenFixes() {
        var e = RideMetricsEngine()
        ride(&e, from: 0, to: 10, v: 5, north: 0)
        XCTAssertEqual(e.metrics(at: t0.addingTimeInterval(12.5)).elapsed, 12.5, accuracy: 0.001)
    }

    func testNoFixesGivesZeros() {
        let m = RideMetricsEngine().metrics(at: t0)
        XCTAssertEqual(m, RideMetrics(distanceMeters: 0, currentSpeed: 0, elapsed: 0, movingTime: 0, isAutoPaused: false))
    }

    // MARK: GPS jitter

    func testParkedWatchWithJitterAccumulatesNoDistance() {
        var e = RideMetricsEngine()
        for i in 0...300 {   // 5 minutes parked, +/- 6 m of wander, receiver says ~0 m/s
            e.ingest(fix(Double(i), north: 6 * noise(i, 1), east: 6 * noise(i, 2), accuracy: 10, speed: 0.2))
        }
        let m = e.metrics(at: t0.addingTimeInterval(300))
        XCTAssertLessThan(m.distanceMeters, 1)
        XCTAssertEqual(m.movingTime, 0, accuracy: 0.001)
        XCTAssertTrue(m.isAutoPaused)
        XCTAssertEqual(m.currentSpeed, 0)
    }

    func testJitterWhileRidingStaysClose() {
        var e = RideMetricsEngine()
        for t in 0...120 {   // 6 m/s with +/- 2 m of cross-track noise
            e.ingest(fix(Double(t), north: 6 * Double(t), east: 2 * noise(t, 3), accuracy: 5, speed: 6))
        }
        let m = e.metrics(at: t0.addingTimeInterval(120))
        XCTAssertEqual(m.distanceMeters, 720, accuracy: 720 * 0.03)
        XCTAssertEqual(m.movingTime, 120, accuracy: 0.001)
    }

    func testOutlierJumpIsRejected() {
        var e = RideMetricsEngine()
        ride(&e, from: 0, to: 30, v: 5, north: 0)
        XCTAssertFalse(e.ingest(fix(31, north: 155 + 2_000, speed: 5)), "2 km jump in 1 s")
        ride(&e, from: 31, to: 60, v: 5, north: 155)
        XCTAssertEqual(e.metrics(at: t0.addingTimeInterval(60)).distanceMeters, 300, accuracy: 1)
    }

    func testJumpAfterLongParkIsRejectedWithoutReceiverSpeed() {
        // Winston (PR #11 QA): after a 5-minute park the anchor is old, so a 1 km
        // multipath jump averaged over it looked plausible (3.3 m/s) when the
        // receiver speed was invalid. Plausibility now uses the time since the last fix.
        var e = RideMetricsEngine()
        for t in 0...300 { e.ingest(fix(Double(t), north: 0, accuracy: 10, speed: -1)) }
        XCTAssertFalse(e.ingest(fix(301, north: 1_000, accuracy: 10, speed: -1)), "1 km in 1 s")
        XCTAssertEqual(e.metrics(at: t0.addingTimeInterval(301)).distanceMeters, 0, accuracy: 0.001)
        // Riding away normally afterwards still works.
        ride(&e, from: 302, to: 330, v: 5, north: 0, useReceiverSpeed: false)
        XCTAssertEqual(e.metrics(at: t0.addingTimeInterval(330)).distanceMeters, 140, accuracy: 15)
    }

    func testSlowWalkWithPoorAccuracyIsNotRejected() {
        // The anchor lags a slow fix by up to the accuracy radius; that lag must
        // not read as an implausible jump.
        var e = RideMetricsEngine()
        for t in 0...120 {
            XCTAssertTrue(e.ingest(fix(Double(t), north: 0.5 * Double(t), accuracy: 25, speed: 0.5)), "t=\(t)")
        }
    }

    func testInaccurateAndInvalidFixesAreRejected() {
        var e = RideMetricsEngine()
        XCTAssertTrue(e.ingest(fix(0, north: 0)))
        XCTAssertFalse(e.ingest(fix(1, north: 5, accuracy: 100)))
        XCTAssertFalse(e.ingest(fix(2, north: 10, accuracy: -1)))
        XCTAssertFalse(e.ingest(fix(0, north: 0)), "same timestamp")
        XCTAssertFalse(e.ingest(LocationSample(timestamp: t0.addingTimeInterval(3), latitude: .nan,
                                               longitude: lon0, horizontalAccuracy: 5)))
        XCTAssertEqual(e.metrics(at: t0.addingTimeInterval(3)).distanceMeters, 0)
    }

    // MARK: Stops and auto-pause

    func testStopAutoPausesAndIsExcludedFromMovingTime() {
        var e = RideMetricsEngine()
        let p = ride(&e, from: 0, to: 30, v: 5, north: 0)          // 150 m
        for t in 31...90 {                                          // 60 s at a light
            e.ingest(fix(Double(t), north: p + 1.5 * noise(t, 4), speed: 0))
        }
        let atLight = e.metrics(at: t0.addingTimeInterval(90))
        XCTAssertTrue(atLight.isAutoPaused)
        XCTAssertEqual(atLight.currentSpeed, 0)
        XCTAssertEqual(atLight.movingTime, 30, accuracy: 0.001)
        ride(&e, from: 91, to: 120, v: 5, north: p + 5)            // 150 m more
        let m = e.metrics(at: t0.addingTimeInterval(120))
        XCTAssertFalse(m.isAutoPaused)
        XCTAssertEqual(m.movingTime, 60, accuracy: 1.001)
        XCTAssertEqual(m.elapsed, 120, accuracy: 0.001)
        XCTAssertEqual(m.distanceMeters, 300, accuracy: 3)
    }

    func testResumeAfterSignalDropDoesNotCreditTheStillTime() {
        // Monica/Winston (PR #11): paused at a light, no fix for 8 s, then a moving fix.
        var e = RideMetricsEngine()
        let p = ride(&e, from: 0, to: 30, v: 5, north: 0)          // 150 m, 30 s moving
        for t in 31...40 { e.ingest(fix(Double(t), north: p, speed: 0)) }
        XCTAssertTrue(e.metrics(at: t0.addingTimeInterval(40)).isAutoPaused)
        e.ingest(fix(48, north: p + 5, speed: 5))                  // rolled 5 m in the last second
        let m = e.metrics(at: t0.addingTimeInterval(48))
        XCTAssertFalse(m.isAutoPaused)
        XCTAssertEqual(m.movingTime, 30, accuracy: 0.001, "the 8 s before the resume fix was standing still")
        XCTAssertEqual(m.distanceMeters, 155, accuracy: 1, "real position change, not 5 m/s x 8 s")
    }

    func testWalkingTheBikeKeepsDistanceButNotMovingTime() {
        // Monica (PR #11): slow distance used to vanish once auto-pause triggered.
        var e = RideMetricsEngine()
        let p = ride(&e, from: 0, to: 30, v: 5, north: 0)          // 150 m
        ride(&e, from: 31, to: 151, v: 0.5, north: p)              // 2 min walking, 60 m
        let m = e.metrics(at: t0.addingTimeInterval(151))
        XCTAssertTrue(m.isAutoPaused)
        XCTAssertEqual(m.movingTime, 30, accuracy: 0.001)
        XCTAssertEqual(m.distanceMeters, 210, accuracy: 6)
    }

    func testShortStopUnderFiveSecondsDoesNotPause() {
        var e = RideMetricsEngine()
        let p = ride(&e, from: 0, to: 20, v: 5, north: 0)
        for t in 21...23 { e.ingest(fix(Double(t), north: p, speed: 0)) }   // 3 s
        XCTAssertFalse(e.metrics(at: t0.addingTimeInterval(23)).isAutoPaused)
        ride(&e, from: 24, to: 40, v: 5, north: p)
        let m = e.metrics(at: t0.addingTimeInterval(40))
        XCTAssertEqual(m.movingTime, 40, accuracy: 0.001, "a 3 s pause counts as moving")
        XCTAssertFalse(m.isAutoPaused)
    }

    func testPauseThresholdIsAboutOnePointFiveMph() {
        // 0.6 m/s (1.34 mph) pauses; 0.75 m/s (1.68 mph) does not.
        var slow = RideMetricsEngine()
        ride(&slow, from: 0, to: 15, v: 0.6, north: 0)
        XCTAssertTrue(slow.metrics(at: t0.addingTimeInterval(15)).isAutoPaused)
        var walk = RideMetricsEngine()
        ride(&walk, from: 0, to: 15, v: 0.75, north: 0)
        XCTAssertFalse(walk.metrics(at: t0.addingTimeInterval(15)).isAutoPaused)
    }

    // MARK: Tunnel gap

    func testTunnelGapWhileRidingCountsDistanceAndMovingTime() {
        var e = RideMetricsEngine()
        let p = ride(&e, from: 0, to: 30, v: 5, north: 0)          // 150 m
        // No fixes for 40 s in the tunnel, rider keeps 5 m/s: exits 200 m on.
        XCTAssertTrue(e.ingest(fix(70, north: p + 200, speed: 5)))
        ride(&e, from: 71, to: 100, v: 5, north: p + 205)
        let m = e.metrics(at: t0.addingTimeInterval(100))
        XCTAssertEqual(m.distanceMeters, 500, accuracy: 2)
        XCTAssertEqual(m.movingTime, 100, accuracy: 0.001)
        XCTAssertFalse(m.isAutoPaused)
    }

    func testSpeedReadsZeroWhileSignalIsLost() {
        var e = RideMetricsEngine()
        ride(&e, from: 0, to: 30, v: 5, north: 0)
        XCTAssertEqual(e.metrics(at: t0.addingTimeInterval(35)).currentSpeed, 5, accuracy: 0.01)
        XCTAssertEqual(e.metrics(at: t0.addingTimeInterval(45)).currentSpeed, 0, "no fix for 15 s")
    }

    func testGapWithoutMovementCountsAsStopped() {
        var e = RideMetricsEngine()
        let p = ride(&e, from: 0, to: 30, v: 5, north: 0)
        // Signal lost for 60 s (inside a building); reappears where it was.
        e.ingest(fix(90, north: p + 3, speed: 0))
        let m = e.metrics(at: t0.addingTimeInterval(90))
        XCTAssertTrue(m.isAutoPaused)
        XCTAssertEqual(m.movingTime, 30, accuracy: 0.001)
        XCTAssertEqual(m.distanceMeters, 150, accuracy: 1)
    }

    func testImplausibleGapIsRejected() {
        var e = RideMetricsEngine()
        let p = ride(&e, from: 0, to: 30, v: 5, north: 0)
        XCTAssertFalse(e.ingest(fix(50, north: p + 5_000, speed: 5)), "5 km in 20 s = 250 m/s")
    }
}
