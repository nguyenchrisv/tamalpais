import XCTest

/// Pins the Info.plist properties issue #2 requires, by reading the
/// generated-from source of truth (project.yml) right out of the checkout.
final class ProjectConfigTests: XCTestCase {
    private var projectYML: String {
        // Test sources live in <checkout>/TamalpaisTests; project.yml is
        // two levels up.
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // TamalpaisTests/
            .deletingLastPathComponent() // checkout root
            .appendingPathComponent("project.yml")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    func testHealthUsageStringsPresent() {
        XCTAssertTrue(projectYML.contains("NSHealthShareUsageDescription:"))
        XCTAssertTrue(projectYML.contains("NSHealthUpdateUsageDescription:"))
    }

    func testLocationUsageStringPresent() {
        XCTAssertTrue(projectYML.contains("NSLocationWhenInUseUsageDescription:"))
    }

    func testWorkoutProcessingBackgroundModePresent() {
        // Rides must keep recording with the screen off.
        XCTAssertTrue(
            projectYML.contains("WKBackgroundModes") && projectYML.contains("workout-processing"),
            "WKBackgroundModes must include workout-processing so the ride keeps recording with the screen off"
        )
    }
}
