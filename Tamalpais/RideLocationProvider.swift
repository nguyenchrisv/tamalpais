import CoreLocation
import Foundation

/// Thin CoreLocation wrapper for route recording. All real logic lives
/// in the metrics engine (#3) and the pure state machine; this type only
/// forwards fixes and authorization changes. Fixes are never logged.
final class RideLocationProvider: NSObject, CLLocationManagerDelegate {
    /// Called on the main thread with each batch of fixes.
    var onFixes: (([CLLocation]) -> Void)?

    /// Called when the user denies or restricts location.
    var onDenied: (() -> Void)?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        // Battery is a feature: .fitness tunes the duty cycle for a ride,
        // and a 5 m distance filter avoids wake-ups while standing still.
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
    }

    func requestPermission() {
        manager.requestWhenInUseAuthorization()
    }

    func startUpdating() {
        manager.startUpdatingLocation()
    }

    func stopUpdating() {
        manager.stopUpdatingLocation()
    }

    // MARK: CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        onFixes?(locations)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .denied, .restricted:
            onDenied?()
        case .notDetermined:
            requestPermission()
        case .authorizedWhenInUse, .authorizedAlways:
            break
        @unknown default:
            break
        }
    }
}
