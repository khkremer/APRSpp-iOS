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
    private var still = StillFilter()
    /// Held while the app should keep running in the background (blue location pill in the status bar).
    private var session: CLBackgroundActivitySession?
    private(set) var background = false

    override init() {
        super.init()
        manager.delegate = self
        setFast(false)
    }

    /// False after [stop] (Quit), so a permission change doesn't start updates again.
    private var running = false

    func start() {
        running = true
        authorization = manager.authorizationStatus
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
    }

    /// Quit: no more updates, and the background session ends (the blue location pill goes away).
    func stop() {
        running = false
        manager.stopUpdatingLocation()
        setBackground(false)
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
        guard let raw = locations.last else { return }
        Task { @MainActor in
            let loc = self.still.filter(raw)
            self.last = loc
            self.onUpdate?(loc)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            if self.running && (status == .authorizedWhenInUse || status == .authorizedAlways) { self.manager.startUpdatingLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

/// Standing still: GPS reports a little "speed" from position jitter while the phone sits on a desk, which smart
/// beaconing took for walking. Until we've moved clearly outside the error circle around where we stopped, speed
/// counts as zero; once moving, we stay moving until we've been inside one circle for a minute. (APRS++ 1.0.7.)
struct StillFilter {
    private var anchor: CLLocation?
    private var moving = false

    mutating func filter(_ loc: CLLocation) -> CLLocation {
        let radius = max(25, 2 * (loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : 20))
        if anchor.map({ $0.distance(from: loc) > radius }) ?? true {
            if anchor != nil { moving = true }
            anchor = loc
            return loc
        }
        if moving, let a = anchor, loc.timestamp.timeIntervalSince(a.timestamp) < 60 { return loc }
        moving = false
        return CLLocation(coordinate: loc.coordinate, altitude: loc.altitude, horizontalAccuracy: loc.horizontalAccuracy,
                          verticalAccuracy: loc.verticalAccuracy, course: -1, speed: 0, timestamp: loc.timestamp)
    }
}

extension CLLocation {
    var speedMph: Double { speed >= 0 ? speed * 2.23694 : 0 }
    /// Course when actually moving (above 1 mph), as APRS++ does.
    var movingCourse: Double? { course >= 0 && speedMph > 1 ? course : nil }
    var knots: Int? { speed >= 0 ? Int((speed * 1.94384).rounded()) : nil }
}
