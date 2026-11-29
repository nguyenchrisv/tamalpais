import XCTest
@testable import Tamalpais

final class RideFormatTests: XCTestCase {
    func testSpeedMph() {
        XCTAssertEqual(RideFormat.speed(metersPerSecond: 10, unit: .mph), "22.4")
    }

    func testSpeedKph() {
        XCTAssertEqual(RideFormat.speed(metersPerSecond: 10, unit: .kph), "36.0")
    }

    func testSpeedRejectsNegativeAndNaN() {
        XCTAssertEqual(RideFormat.speed(metersPerSecond: -1, unit: .mph), "0.0")
        XCTAssertEqual(RideFormat.speed(metersPerSecond: .nan, unit: .mph), "0.0")
    }

    func testElapsed() {
        XCTAssertEqual(RideFormat.elapsed(seconds: 59.9), "0:59")
        XCTAssertEqual(RideFormat.elapsed(seconds: 3725), "1:02:05")
    }
}
