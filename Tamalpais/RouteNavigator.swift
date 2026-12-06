import Foundation

/// Follows the rider along a `Route` and decides when to alert (issue #7):
/// a haptic ~100 m before each turn, and an off-route warning after more than
/// 50 m away for 10 s. Pure Swift; the ride screen plays the haptics.
struct RouteNavigator {
    struct Config: Equatable {
        var turnAlertDistance: Double = 100      // m before the turn
        var offRouteDistance: Double = 50        // m from the route
        var offRouteAfter: TimeInterval = 10     // s beyond offRouteDistance
        var backOnRouteDistance: Double = 35     // m: hysteresis to clear the warning
        var searchBehind: Double = 50            // m behind progress to look for the rider
        var searchAhead: Double = 400            // m ahead (rejoining after a detour can jump)
        var finishDistance: Double = 30          // m from the end to call it finished
    }

    enum Event: Equatable {
        case turnAhead(Turn, distance: Double)
        case offRoute
        case backOnRoute
        case finished
    }

    struct State: Equatable {
        /// Distance along the route to the rider's matched position.
        var progress: Double
        /// Rider's distance from the route.
        var crossTrack: Double
        var isOffRoute: Bool
        var nextTurn: Turn?
        var distanceToNextTurn: Double?
        var remaining: Double
        var isFinished: Bool
    }

    let route: Route
    let config: Config
    private(set) var progress: Double = 0
    private(set) var crossTrack: Double = 0
    private(set) var isOffRoute = false
    private(set) var isFinished = false
    private var farSince: Date?
    private var alertedTurns = Set<Int>()
    private var started = false

    init(route: Route, config: Config = Config()) {
        self.route = route
        self.config = config
    }

    var state: State {
        let next = route.turns.firstIndex { $0.distanceAlong > progress + 1 }
        return State(progress: progress, crossTrack: crossTrack, isOffRoute: isOffRoute,
                     nextTurn: next.map { route.turns[$0] },
                     distanceToNextTurn: next.map { route.turns[$0].distanceAlong - progress },
                     remaining: max(0, route.length - progress), isFinished: isFinished)
    }

    /// Feeds one fix; returns the alerts it triggers (usually none).
    mutating func update(_ c: Coordinate, at time: Date) -> [Event] {
        guard route.points.count >= 2, !isFinished else { return [] }
        // First fix: search the whole route, so starting mid-route works.
        let window: ClosedRange<Double> = started
            ? max(0, progress - config.searchBehind)...min(route.length, progress + config.searchAhead)
            : 0...route.length
        // First fix: on a loop the start and finish coincide, so take the earliest
        // part of the route within reach, not the nearest (which GPS noise could put
        // on the finish and end the ride at once).
        let match = started ? nearest(to: c, within: window)
            : (earliest(to: c, within: config.offRouteDistance) ?? nearest(to: c, within: window))
        let global = started && match.crossTrack > config.offRouteDistance
            ? nearest(to: c, within: 0...route.length) : match
        // Never jump backwards beyond the search window via the global match: a loop
        // route passes the same street twice, so only accept a far match ahead.
        let chosen = (global.crossTrack + 1 < match.crossTrack && global.along >= progress) ? global : match
        started = true
        crossTrack = chosen.crossTrack

        var events: [Event] = []
        if chosen.crossTrack <= config.offRouteDistance {
            progress = max(progress, chosen.along)
        }

        // Off-route.
        if chosen.crossTrack > config.offRouteDistance {
            let since = farSince ?? time
            farSince = since
            if !isOffRoute, time.timeIntervalSince(since) >= config.offRouteAfter {
                isOffRoute = true
                events.append(.offRoute)
            }
        } else {
            farSince = nil
            if isOffRoute, chosen.crossTrack <= config.backOnRouteDistance {
                isOffRoute = false
                events.append(.backOnRoute)
            }
        }

        // Turn alerts: once per turn, only while on route.
        if !isOffRoute, chosen.crossTrack <= config.offRouteDistance {
            for (i, t) in route.turns.enumerated() where !alertedTurns.contains(i) {
                let ahead = t.distanceAlong - progress
                if ahead < -1 { alertedTurns.insert(i); continue }   // passed without alert
                if ahead <= config.turnAlertDistance {
                    alertedTurns.insert(i)
                    events.append(.turnAhead(t, distance: max(0, ahead)))
                }
                break
            }
        }

        if route.length - progress <= config.finishDistance, chosen.crossTrack <= config.offRouteDistance {
            isFinished = true
            events.append(.finished)
        }
        return events
    }

    private struct Match { var along: Double; var crossTrack: Double }

    /// Closest point on the first stretch of route that comes within `radius` of `c`.
    private func earliest(to c: Coordinate, within radius: Double) -> Match? {
        var best: Match?
        let pts = route.points, cum = route.cumulative
        for i in 1..<pts.count {
            let m = project(c, onSegment: i)
            if m.crossTrack <= radius {
                if best == nil || m.crossTrack < best!.crossTrack { best = m }
            } else if best != nil, cum[i - 1] - best!.along > radius * 2 {
                break   // left that stretch: later passes (the loop's finish) don't count
            }
        }
        return best
    }

    /// Closest point on the route to `c`, among segments overlapping `window`.
    private func nearest(to c: Coordinate, within window: ClosedRange<Double>) -> Match {
        var best = Match(along: progress, crossTrack: .infinity)
        let pts = route.points, cum = route.cumulative
        for i in 1..<pts.count {
            guard cum[i] >= window.lowerBound, cum[i - 1] <= window.upperBound else { continue }
            let m = project(c, onSegment: i)
            if m.crossTrack < best.crossTrack { best = m }
        }
        return best
    }

    /// Foot of the perpendicular from `c` onto segment i-1...i.
    private func project(_ c: Coordinate, onSegment i: Int) -> Match {
        let pts = route.points, cum = route.cumulative
        let a = Geo.project(pts[i - 1], origin: c)
        let b = Geo.project(pts[i], origin: c)
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        var t = len2 > 0 ? -(a.x * dx + a.y * dy) / len2 : 0
        t = min(1, max(0, t))
        let px = a.x + t * dx, py = a.y + t * dy
        return Match(along: cum[i - 1] + t * (cum[i] - cum[i - 1]), crossTrack: (px * px + py * py).squareRoot())
    }
}
