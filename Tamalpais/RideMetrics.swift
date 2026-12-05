import Foundation

/// One GPS fix. Mirrors the CLLocation fields the engine needs, so the engine
/// stays plain Swift (no CoreLocation) and is unit-tested in CI.
struct LocationSample: Equatable {
    var timestamp: Date
    var latitude: Double
    var longitude: Double
    /// Metres. Negative means invalid, as in CLLocation.
    var horizontalAccuracy: Double
    /// Metres per second from the receiver. Negative means invalid, as in CLLocation.
    var speed: Double = -1
}

/// What the ride screen shows.
struct RideMetrics: Equatable {
    var distanceMeters: Double
    /// Metres per second; 0 while auto-paused or when the signal is stale.
    var currentSpeed: Double
    /// Wall-clock time since the first accepted fix, pauses included.
    var elapsed: TimeInterval
    /// Time spent moving: auto-paused stretches excluded.
    var movingTime: TimeInterval
    var isAutoPaused: Bool
}

/// Turns a stream of GPS fixes into ride metrics (issue #3).
///
/// - Jitter: fixes worse than `maxAccuracy` are dropped; while slow the position
///   only moves once it leaves the fixes' accuracy radius, so a parked watch does
///   not accumulate distance; while moving, distance integrates the receiver's
///   speed when it is valid, so position noise does not inflate it.
/// - Outliers: a fix implying more than `maxPlausibleSpeed` since the previous
///   fix (beyond the accuracy radius) is dropped.
/// - Auto-pause: below `autoPauseSpeed` (~1.5 mph) for `autoPauseAfter` seconds.
///   The slow seconds before the pause triggers are not counted as moving, nor
///   is the interval before the fix that resumes. Slow distance that clears the
///   accuracy radius (walking the bike) still counts as distance.
/// - Tunnel gaps: after more than `gapThreshold` seconds without a fix, the
///   straight line to the next fix counts if its average speed is plausible and
///   above the pause speed; otherwise the gap counts as stopped.
struct RideMetricsEngine {
    struct Config: Equatable {
        var autoPauseSpeed: Double = 0.67        // m/s, ~1.5 mph
        var autoPauseAfter: TimeInterval = 5
        var maxAccuracy: Double = 25             // m
        var maxPlausibleSpeed: Double = 25       // m/s, ~56 mph
        var gapThreshold: TimeInterval = 10
    }

    let config: Config
    private(set) var startTime: Date?
    private(set) var distanceMeters: Double = 0
    private(set) var movingTime: TimeInterval = 0
    private(set) var isAutoPaused = false
    private var lastFixTime: Date?
    private var anchor: LocationSample?          // last position that counted
    private var speed: Double = 0
    private var slowSince: Date?
    private var pendingSlowTime: TimeInterval = 0
    private var pendingSlowDistance: Double = 0

    init(config: Config = Config()) {
        self.config = config
    }

    /// Feeds one fix. Returns false if it was rejected.
    @discardableResult
    mutating func ingest(_ s: LocationSample) -> Bool {
        guard s.latitude.isFinite, s.longitude.isFinite,
              s.horizontalAccuracy >= 0, s.horizontalAccuracy <= config.maxAccuracy else { return false }
        guard let prevTime = lastFixTime, let a = anchor else {
            startTime = s.timestamp
            lastFixTime = s.timestamp
            anchor = s
            speed = max(0, s.speed)
            return true
        }
        let dt = s.timestamp.timeIntervalSince(prevTime)
        guard dt > 0 else { return false }

        let d = Self.distance(a, s)
        let sinceAnchor = s.timestamp.timeIntervalSince(a.timestamp)
        let implied = sinceAnchor > 0 ? d / sinceAnchor : 0
        // Plausibility is judged over the time since the previous fix, not since
        // the anchor: after a long park the anchor is old, and averaging a
        // multipath jump over that whole stretch would make it look plausible.
        // The accuracy radius is allowed for, since a slow anchor lags by up to it.
        let jitterRadius = max(a.horizontalAccuracy, s.horizontalAccuracy)
        guard max(0, d - jitterRadius) / dt <= config.maxPlausibleSpeed else { return false }

        let isGap = dt > config.gapThreshold
        // Across a gap the receiver's instantaneous speed says nothing about the
        // gap itself, so judge it by the average speed over it.
        let segmentSpeed = (isGap || s.speed < 0) ? implied : s.speed
        let moving = segmentSpeed >= config.autoPauseSpeed
        // While slow, stay put until the fix leaves the accuracy radius (jitter).
        let moved = moving || d > jitterRadius
        let segmentDistance = moved ? d : 0

        lastFixTime = s.timestamp
        if moved { anchor = s }

        if moving {
            slowSince = nil
            let resuming = isAutoPaused
            if resuming {
                isAutoPaused = false
            } else {
                movingTime += pendingSlowTime
                distanceMeters += pendingSlowDistance
            }
            pendingSlowTime = 0
            pendingSlowDistance = 0
            if resuming {
                // The rider may have sat still for most of the interval before
                // this fix (Monica/Winston, PR #11): don't credit it as moving
                // time, and count only the real position change as distance.
                distanceMeters += d
                speed = segmentSpeed
                return true
            }
            movingTime += dt
            // Receiver (Doppler) speed is far steadier than the difference of two
            // noisy fixes, so integrate it when valid; zig-zag noise between fixes
            // would otherwise inflate distance. Across a gap, use the straight line.
            distanceMeters += (!isGap && s.speed >= 0) ? s.speed * dt : segmentDistance
            speed = segmentSpeed
            return true
        }

        // Slow segment. Real moves beyond the accuracy radius (walking the bike)
        // still count as distance, but never as moving time once paused.
        speed = max(0, segmentSpeed)
        if isAutoPaused {
            distanceMeters += segmentDistance
            return true
        }
        if isGap {
            // A long gap at walking pace or less: treat it as a stop.
            isAutoPaused = true
            distanceMeters += pendingSlowDistance + segmentDistance
            pendingSlowTime = 0
            pendingSlowDistance = 0
            return true
        }
        let since = slowSince ?? prevTime
        slowSince = since
        pendingSlowTime += dt
        pendingSlowDistance += segmentDistance
        if s.timestamp.timeIntervalSince(since) >= config.autoPauseAfter {
            isAutoPaused = true
            distanceMeters += pendingSlowDistance
            pendingSlowTime = 0
            pendingSlowDistance = 0
        }
        return true
    }

    /// Metrics as of `now` (the ride screen's 1 Hz tick).
    func metrics(at now: Date) -> RideMetrics {
        guard let start = startTime, let last = lastFixTime else {
            return RideMetrics(distanceMeters: 0, currentSpeed: 0, elapsed: 0, movingTime: 0, isAutoPaused: false)
        }
        let stale = now.timeIntervalSince(last) > config.gapThreshold
        return RideMetrics(
            distanceMeters: distanceMeters + pendingSlowDistance,
            currentSpeed: (isAutoPaused || stale) ? 0 : speed,
            elapsed: max(0, now.timeIntervalSince(start)),
            movingTime: movingTime + (isAutoPaused ? 0 : pendingSlowTime),
            isAutoPaused: isAutoPaused
        )
    }

    /// Great-circle distance in metres (haversine, mean Earth radius).
    static func distance(_ a: LocationSample, _ b: LocationSample) -> Double {
        let r = 6_371_008.8
        let toRad = Double.pi / 180
        let dLat = (b.latitude - a.latitude) * toRad
        let dLon = (b.longitude - a.longitude) * toRad
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(a.latitude * toRad) * cos(b.latitude * toRad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }
}
