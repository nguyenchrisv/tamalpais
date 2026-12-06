import Foundation

/// A point on the Earth, in degrees.
struct Coordinate: Equatable {
    var latitude: Double
    var longitude: Double
}

/// Small geodesy helpers. Distances are metres, bearings degrees from north (0..<360).
enum Geo {
    static let earthRadius = 6_371_008.8

    /// Great-circle distance (haversine).
    static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let toRad = Double.pi / 180
        let dLat = (b.latitude - a.latitude) * toRad
        let dLon = (b.longitude - a.longitude) * toRad
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(a.latitude * toRad) * cos(b.latitude * toRad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// Initial bearing from a to b.
    static func bearing(_ a: Coordinate, _ b: Coordinate) -> Double {
        let toRad = Double.pi / 180
        let la1 = a.latitude * toRad, la2 = b.latitude * toRad
        let dLon = (b.longitude - a.longitude) * toRad
        let y = sin(dLon) * cos(la2)
        let x = cos(la1) * sin(la2) - sin(la1) * cos(la2) * cos(dLon)
        let deg = atan2(y, x) * 180 / Double.pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Signed difference b - a in (-180, 180]; positive is a right (clockwise) turn.
    static func turnAngle(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d <= -180 { d += 360 }
        if d > 180 { d -= 360 }
        return d
    }

    /// Local flat projection around `origin` (metres east, north). Accurate to well
    /// under a metre over a few kilometres, which is all segment math needs.
    static func project(_ c: Coordinate, origin: Coordinate) -> (x: Double, y: Double) {
        let toRad = Double.pi / 180
        let x = (c.longitude - origin.longitude) * toRad * earthRadius * cos(origin.latitude * toRad)
        let y = (c.latitude - origin.latitude) * toRad * earthRadius
        return (x, y)
    }
}
