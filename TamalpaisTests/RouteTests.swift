import XCTest
@testable import Tamalpais

/// Builds synthetic routes: legs of (bearing, metres), a point every `step` metres.
private func path(from start: Coordinate = Coordinate(latitude: 37.9, longitude: -122.54),
                  legs: [(bearing: Double, meters: Double)], step: Double = 10) -> [Coordinate] {
    var pts = [start]
    var cur = start
    for leg in legs {
        let n = max(1, Int((leg.meters / step).rounded()))
        for _ in 0..<n { cur = offset(cur, bearing: leg.bearing, meters: leg.meters / Double(n)); pts.append(cur) }
    }
    return pts
}

func offset(_ c: Coordinate, bearing: Double, meters: Double) -> Coordinate {
    let r = Geo.earthRadius, b = bearing * .pi / 180
    let dLat = meters * cos(b) / r * 180 / .pi
    let dLon = meters * sin(b) / (r * cos(c.latitude * .pi / 180)) * 180 / .pi
    return Coordinate(latitude: c.latitude + dLat, longitude: c.longitude + dLon)
}

final class GPXParserTests: XCTestCase {
    func testParsesTrackAcrossSegmentsWithNamespaceAndName() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
          <metadata><name> Paradise Loop </name></metadata>
          <wpt lat="1" lon="1"><name>Not a route point</name></wpt>
          <trk><name>Track name</name>
            <trkseg><trkpt lat="37.9000" lon="-122.5400"><ele>10</ele><name>pt</name></trkpt>
                    <trkpt lat="37.9010" lon="-122.5400"/></trkseg>
            <trkseg><trkpt lat="37.9020" lon="-122.5410"/></trkseg>
          </trk>
        </gpx>
        """
        let gpx = try GPXParser.parse(Data(xml.utf8))
        XCTAssertEqual(gpx.name, "Paradise Loop")
        XCTAssertEqual(gpx.points, [Coordinate(latitude: 37.9, longitude: -122.54),
                                    Coordinate(latitude: 37.901, longitude: -122.54),
                                    Coordinate(latitude: 37.902, longitude: -122.541)])
    }

    func testFallsBackToRoutePointsAndFileName() throws {
        let xml = """
        <gpx><rte><rtept lat="37.9" lon="-122.54"/><rtept lat="37.91" lon="-122.54"/></rte></gpx>
        """
        let gpx = try GPXParser.parse(Data(xml.utf8), fallbackName: "hawk-hill")
        XCTAssertEqual(gpx.name, "hawk-hill")
        XCTAssertEqual(gpx.points.count, 2)
    }

    func testSkipsInvalidPointsAndRejectsTooFew() {
        let xml = """
        <gpx><trk><trkseg><trkpt lat="abc" lon="1"/><trkpt lat="95" lon="1"/><trkpt lat="37.9" lon="-122.54"/></trkseg></trk></gpx>
        """
        XCTAssertThrowsError(try GPXParser.parse(Data(xml.utf8))) { XCTAssertEqual($0 as? GPXParser.ParseError, .tooFewPoints) }
    }

    func testMalformedXMLThrows() {
        XCTAssertThrowsError(try GPXParser.parse(Data("<gpx><trk><trkseg>".utf8)))
    }

    /// Every GPX file shipped in Tamalpais/Routes parses into a usable route.
    func testBundledRoutesParse() throws {
        let routes = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tamalpais/Routes")
        let files = try FileManager.default.contentsOfDirectory(at: routes, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "gpx" }
        XCTAssertFalse(files.isEmpty)
        let entries = RouteLibrary.entries(from: files)
        XCTAssertEqual(entries.count, files.count, "every bundled GPX parses")
        for e in entries {
            let route = try RouteLibrary.load(e)
            XCTAssertGreaterThan(route.length, 500, e.name)
        }
    }
}

final class TurnDetectorTests: XCTestCase {
    func testStraightRouteHasNoTurns() {
        XCTAssertTrue(Route(name: "s", points: path(legs: [(0, 1000)])).turns.isEmpty)
    }

    func testRightAndLeftCorners() {
        // North 300 m, right to east 300 m, left back to north 300 m.
        let r = Route(name: "z", points: path(legs: [(0, 300), (90, 300), (0, 300)]))
        XCTAssertEqual(r.turns.count, 2)
        XCTAssertEqual(r.turns[0].direction, .right)
        XCTAssertEqual(r.turns[0].distanceAlong, 300, accuracy: 10)
        XCTAssertEqual(r.turns[0].severity, .normal)
        XCTAssertEqual(r.turns[1].direction, .left)
        XCTAssertEqual(r.turns[1].distanceAlong, 600, accuracy: 10)
    }

    func testGentleCurveAndGPSWiggleAreNotTurns() {
        // A long 30-degree sweep in 3-degree steps, plus +/-2 m zig-zag on a straight.
        var legs: [(Double, Double)] = [(0, 200)]
        for k in 1...10 { legs.append((Double(k) * 3, 20)) }
        legs.append((30, 200))
        XCTAssertTrue(Route(name: "c", points: path(legs: legs)).turns.isEmpty)
        var wiggle = path(legs: [(0, 600)])
        for i in wiggle.indices where i % 2 == 1 { wiggle[i] = offset(wiggle[i], bearing: 90, meters: 2) }
        XCTAssertTrue(Route(name: "w", points: wiggle).turns.isEmpty)
    }

    func testCornerDrawnWithSeveralPointsIsOneTurn() {
        // A 90-degree right drawn as three 30-degree kinks 5 m apart.
        let r = Route(name: "k", points: path(legs: [(0, 300), (30, 5), (60, 5), (90, 300)], step: 5))
        XCTAssertEqual(r.turns.count, 1)
        XCTAssertEqual(r.turns[0].direction, .right)
        XCTAssertEqual(abs(r.turns[0].angle), 90, accuracy: 25)
    }

    func testSharpAndUTurnSeverity() {
        let sharp = Route(name: "s", points: path(legs: [(0, 300), (140, 300)]))
        XCTAssertEqual(sharp.turns.map(\.severity), [.sharp])
        let u = Route(name: "u", points: path(legs: [(0, 300), (90, 8), (180, 300)], step: 4))
        XCTAssertEqual(u.turns.count, 1)
        XCTAssertEqual(u.turns[0].severity, .uTurn)
    }

    func testDuplicatePointsAreDropped() {
        var pts = path(legs: [(0, 100)])
        pts.insert(pts[3], at: 3)
        let r = Route(name: "d", points: pts)
        XCTAssertEqual(r.points.count, pts.count - 1)
        XCTAssertEqual(r.length, 100, accuracy: 0.5)
    }
}

final class RouteNavigatorTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    // North 500 m, right turn, east 500 m, left turn, north 500 m.
    private lazy var route = Route(name: "r", points: path(legs: [(0, 500), (90, 500), (0, 500)]))

    /// Rides the route at 5 m/s, 1 Hz, from `from` to `to` metres along it, optionally offset sideways.
    private func ride(_ nav: inout RouteNavigator, from: Double, to: Double, startT: Double,
                      sideways: Double = 0) -> [(t: Double, event: RouteNavigator.Event)] {
        var out: [(Double, RouteNavigator.Event)] = []
        var d = from, t = startT
        while d <= to {
            var c = route.coordinate(at: d)
            if sideways != 0 { c = offset(c, bearing: 270, meters: sideways) }
            for e in nav.update(c, at: t0.addingTimeInterval(t)) { out.append((t, e)) }
            d += 5; t += 1
        }
        return out
    }

    func testOneAlertAboutOneHundredMetresBeforeEachTurn() {
        var nav = RouteNavigator(route: route)
        let events = ride(&nav, from: 0, to: 1500, startT: 0)
        let turns = events.compactMap { e -> (Double, Double)? in
            if case let .turnAhead(turn, distance) = e.event { return (turn.distanceAlong, distance) }
            return nil
        }
        XCTAssertEqual(turns.count, 2)
        for (along, distance) in turns {
            XCTAssertLessThanOrEqual(distance, 100)
            XCTAssertGreaterThan(distance, 90, "alerted at \(distance) m for the turn at \(along)")
        }
        XCTAssertTrue(events.contains { $0.event == .finished })
        XCTAssertFalse(events.contains { $0.event == .offRoute })
    }

    func testStateReportsNextTurnAndRemaining() {
        var nav = RouteNavigator(route: route)
        _ = ride(&nav, from: 0, to: 200, startT: 0)
        let s = nav.state
        XCTAssertEqual(s.progress, 200, accuracy: 2)
        XCTAssertEqual(s.distanceToNextTurn ?? -1, 300, accuracy: 12)
        XCTAssertEqual(s.nextTurn?.direction, .right)
        XCTAssertEqual(s.remaining, route.length - 200, accuracy: 2)
        XCTAssertFalse(s.isOffRoute)
    }

    func testGPSJitterUnderFiftyMetresNeverWarns() {
        var nav = RouteNavigator(route: route)
        let events = ride(&nav, from: 0, to: 450, startT: 0, sideways: 30)
        XCTAssertFalse(events.contains { $0.event == .offRoute })
    }

    func testOffRouteAfterTenSecondsBeyondFiftyMetresThenBack() {
        var nav = RouteNavigator(route: route)
        _ = ride(&nav, from: 0, to: 200, startT: 0)                       // t 0...40
        // Drift 80 m west and stay there.
        var events: [(Double, RouteNavigator.Event)] = []
        for k in 0...15 {
            let c = offset(route.coordinate(at: 200), bearing: 270, meters: 80)
            for e in nav.update(c, at: t0.addingTimeInterval(41 + Double(k))) { events.append((41 + Double(k), e)) }
        }
        let warned = events.filter { $0.1 == .offRoute }
        XCTAssertEqual(warned.count, 1)
        XCTAssertEqual(warned.first?.0 ?? 0, 51, accuracy: 0.001, "exactly 10 s after first leaving")
        XCTAssertTrue(nav.state.isOffRoute)
        let back = ride(&nav, from: 205, to: 300, startT: 60)
        XCTAssertEqual(back.first?.event, .backOnRoute)
        XCTAssertFalse(nav.state.isOffRoute)
    }

    func testBriefExcursionUnderTenSecondsDoesNotWarn() {
        var nav = RouteNavigator(route: route)
        _ = ride(&nav, from: 0, to: 200, startT: 0)
        var warned = false
        for k in 0..<8 {
            let c = offset(route.coordinate(at: 200), bearing: 270, meters: 80)
            warned = warned || nav.update(c, at: t0.addingTimeInterval(41 + Double(k))).contains(.offRoute)
        }
        _ = ride(&nav, from: 205, to: 300, startT: 49)
        XCTAssertFalse(warned)
    }

    func testStartingMidRouteSkipsTurnsAlreadyPassed() {
        var nav = RouteNavigator(route: route)
        let events = ride(&nav, from: 700, to: 1500, startT: 0)
        let turnAlerts = events.filter { if case .turnAhead = $0.event { return true }; return false }
        XCTAssertEqual(turnAlerts.count, 1, "only the second turn, at 1000 m")
    }

    func testOutAndBackDoesNotJumpToTheReturnLeg() {
        // Out 600 m north, U-turn, back 600 m on the same road (4 m apart).
        let pts = path(legs: [(0, 600), (90, 4), (180, 600)], step: 4)
        let r = Route(name: "oab", points: pts)
        var nav = RouteNavigator(route: r)
        var d = 0.0, t = 0.0
        while d <= 400 {
            _ = nav.update(r.coordinate(at: d), at: t0.addingTimeInterval(t)); d += 5; t += 1
        }
        XCTAssertEqual(nav.state.progress, 400, accuracy: 5, "stays on the outbound leg")
        XCTAssertFalse(nav.state.isFinished)
    }

    func testClosedLoopStartNearTheFinishDoesNotEndTheRide() {
        // Winston's I4 (PR #13): a loop from home starts and ends at the same spot.
        // A first fix a few metres onto the finish segment must start the ride, not end it.
        let loop = Route(name: "loop", points: path(legs: [(0, 500), (90, 500), (180, 500), (270, 500)]))
        XCTAssertLessThan(Geo.distance(loop.points.first!, loop.points.last!), 1)
        var nav = RouteNavigator(route: loop)
        let nearFinish = offset(loop.coordinate(at: loop.length - 3), bearing: 0, meters: 1)
        let events = nav.update(nearFinish, at: t0)
        XCTAssertFalse(events.contains(.finished))
        XCTAssertFalse(nav.state.isFinished)
        XCTAssertLessThan(nav.state.progress, 10)
        // And it still finishes after the lap.
        var d = 5.0, t = 1.0, finished = false
        while d <= loop.length {
            finished = finished || nav.update(loop.coordinate(at: d), at: t0.addingTimeInterval(t)).contains(.finished)
            d += 5; t += 1
        }
        XCTAssertTrue(finished)
    }

    func testShortcutRejoinAheadAdvancesProgress() {
        // Cutting the corner: from 400 m on leg 1 straight to 700 m (200 m into leg 2).
        var nav = RouteNavigator(route: route)
        _ = ride(&nav, from: 0, to: 400, startT: 0)
        _ = nav.update(route.coordinate(at: 700), at: t0.addingTimeInterval(200))
        XCTAssertEqual(nav.state.progress, 700, accuracy: 5)
    }
}
