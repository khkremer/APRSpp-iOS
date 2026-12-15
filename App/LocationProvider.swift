import CoreLocation
import Foundation

/// The phone's position, for the APRS-IS range filter and for beacons.
@MainActor @Observable
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var last: CLLocation?
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    var onUpdate: ((CLLocation) -> Void)?
    private var fast = false
    /// Held while the app should keep running in the background (blue location pill in the status bar).
    private var session: CLBackgroundActivitySession?
    private(set) var background = false

    override init() {
        super.init()
        manager.delegate = self
        setFast(false)
    }

    func start() {
        authorization = manager.authorizationStatus
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
    }

    /// Keeps location updates, and so the whole app (APRS-IS, beacons, message retries), running in the
    /// background. Works with "While Using" permission; it has to be switched on while the app is open.
    func setBackground(_ on: Bool) {
        guard on != background else { return }
        background = on
        manager.allowsBackgroundLocationUpdates = on
        manager.pausesLocationUpdatesAutomatically = !on
        manager.showsBackgroundLocationIndicator = on
        if on { session = CLBackgroundActivitySession() } else { session?.invalidate(); session = nil }
    }

    /// Smart beaconing wants every fix (speed and course for corner pegging); otherwise every 500 m is plenty
    /// (the range filter only cares about a couple of kilometres).
    func setFast(_ on: Bool) {
        fast = on
        manager.desiredAccuracy = on ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters
        manager.distanceFilter = on ? kCLDistanceFilterNone : 500
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            self.last = loc
            self.onUpdate?(loc)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            if status == .authorizedWhenInUse || status == .authorizedAlways { self.manager.startUpdatingLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

extension CLLocation {
    var speedMph: Double { speed >= 0 ? speed * 2.23694 : 0 }
    /// Course when actually moving (above 1 mph), as APRS++ does.
    var movingCourse: Double? { course >= 0 && speedMph > 1 ? course : nil }
    var knots: Int? { speed >= 0 ? Int((speed * 1.94384).rounded()) : nil }
}
