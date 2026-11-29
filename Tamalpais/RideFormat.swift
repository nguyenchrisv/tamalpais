import Foundation

/// Pure formatting helpers: no frameworks, so they are unit-tested in CI.
enum RideFormat {
    enum SpeedUnit { case mph, kph }

    static func speed(metersPerSecond: Double, unit: SpeedUnit) -> String {
        guard metersPerSecond.isFinite, metersPerSecond > 0 else { return "0.0" }
        let factor = unit == .mph ? 2.236936 : 3.6
        return String(format: "%.1f", metersPerSecond * factor)
    }

    /// Elapsed time as H:MM:SS, or M:SS under an hour.
    static func elapsed(seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
