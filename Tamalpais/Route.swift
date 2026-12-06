import Foundation

/// A route ready to navigate: points with consecutive duplicates removed,
/// cumulative distance along the route, and the detected turns.
struct Route: Equatable {
    let name: String
    let points: [Coordinate]
    /// cumulative[i] = distance along the route to points[i], metres.
    let cumulative: [Double]
    let turns: [Turn]

    var length: Double { cumulative.last ?? 0 }

    init(name: String, points raw: [Coordinate], turnConfig: TurnDetector.Config = .init()) {
        var pts: [Coordinate] = []
        for p in raw where pts.last.map({ Geo.distance($0, p) > 0.5 }) ?? true { pts.append(p) }
        var cum: [Double] = [0]
        for i in 1..<max(1, pts.count) { cum.append(cum[i - 1] + Geo.distance(pts[i - 1], pts[i])) }
        self.name = name
        self.points = pts
        self.cumulative = Array(cum.prefix(pts.count))
        self.turns = pts.count >= 3 ? TurnDetector.detect(points: pts, cumulative: self.cumulative, config: turnConfig) : []
    }

    init(_ gpx: ParsedGPX) {
        self.init(name: gpx.name, points: gpx.points)
    }

    /// The point `distance` metres along the route (clamped to the ends).
    func coordinate(at distance: Double) -> Coordinate {
        guard points.count > 1 else { return points.first ?? Coordinate(latitude: 0, longitude: 0) }
        let d = min(max(0, distance), length)
        var lo = 0, hi = cumulative.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cumulative[mid] <= d { lo = mid } else { hi = mid }
        }
        let seg = cumulative[hi] - cumulative[lo]
        let t = seg > 0 ? (d - cumulative[lo]) / seg : 0
        let a = points[lo], b = points[hi]
        return Coordinate(latitude: a.latitude + (b.latitude - a.latitude) * t,
                          longitude: a.longitude + (b.longitude - a.longitude) * t)
    }
}

/// A turn on the route.
struct Turn: Equatable {
    enum Direction: Equatable { case left, right }
    enum Severity: Equatable { case slight, normal, sharp, uTurn }

    /// Distance along the route to the turn, metres.
    let distanceAlong: Double
    let coordinate: Coordinate
    /// Signed heading change in degrees; positive is right.
    let angle: Double

    var direction: Direction { angle > 0 ? .right : .left }
    var severity: Severity {
        switch abs(angle) {
        case ..<60: return .slight
        case ..<120: return .normal
        case ..<160: return .sharp
        default: return .uTurn
        }
    }
}

/// Finds turns by comparing the heading over `window` metres before and after each
/// point, which ignores GPS wiggle and gentle curves but catches corners drawn with
/// several points. Nearby candidates collapse into the strongest one.
enum TurnDetector {
    struct Config: Equatable {
        var window: Double = 25          // m measured before and after
        var minAngle: Double = 40        // degrees to count as a turn
        var mergeWithin: Double = 40     // m: candidates closer than this are one turn
    }

    static func detect(points: [Coordinate], cumulative: [Double], config: Config) -> [Turn] {
        let length = cumulative.last ?? 0
        struct Candidate { var d: Double; var i: Int; var bearingIn: Double; var bearingOut: Double; var angle: Double }
        var candidates: [Candidate] = []
        for i in 1..<(points.count - 1) {
            let d = cumulative[i]
            guard d >= config.window * 0.5, length - d >= config.window * 0.5 else { continue }
            let bIn = Geo.bearing(point(at: d - config.window, points, cumulative), points[i])
            let bOut = Geo.bearing(points[i], point(at: d + config.window, points, cumulative))
            let angle = Geo.turnAngle(from: bIn, to: bOut)
            if abs(angle) >= config.minAngle {
                candidates.append(Candidate(d: d, i: i, bearingIn: bIn, bearingOut: bOut, angle: angle))
            }
        }
        // Group same-direction candidates that are close together: one corner drawn
        // with several points, or a U-turn drawn as two corners. A group's angle runs
        // from the heading into its first point to the heading out of its last; the
        // turn sits at its sharpest point (the corner itself).
        var groups: [[Candidate]] = []
        for c in candidates {
            if let last = groups.last?.last, c.d - last.d < config.mergeWithin, (c.angle > 0) == (last.angle > 0) {
                groups[groups.count - 1].append(c)
            } else {
                groups.append([c])
            }
        }
        return groups.compactMap { g in
            guard let first = g.first, let last = g.last else { return nil }
            var angle = Geo.turnAngle(from: first.bearingIn, to: last.bearingOut)
            // A full reversal reads as +/-180; keep the group's own direction.
            if abs(angle) > 170, (angle > 0) != (first.angle > 0) { angle = -angle }
            guard abs(angle) >= config.minAngle else { return nil }
            let apex = g.max { abs($0.angle) < abs($1.angle) } ?? first
            return Turn(distanceAlong: apex.d, coordinate: points[apex.i], angle: angle)
        }
    }

    private static func point(at d: Double, _ pts: [Coordinate], _ cum: [Double]) -> Coordinate {
        let x = min(max(0, d), cum.last ?? 0)
        var i = 1
        while i < cum.count - 1 && cum[i] < x { i += 1 }
        let seg = cum[i] - cum[i - 1]
        let t = seg > 0 ? (x - cum[i - 1]) / seg : 0
        let a = pts[i - 1], b = pts[i]
        return Coordinate(latitude: a.latitude + (b.latitude - a.latitude) * t,
                          longitude: a.longitude + (b.longitude - a.longitude) * t)
    }
}
