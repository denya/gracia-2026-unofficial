import CoreLocation
import Observation

@Observable
final class LocationController: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var authorizationStatus: CLAuthorizationStatus
    private(set) var latestLocation: CLLocation?
    var errorMessage: String?
    private var pendingLocate = false
    @ObservationIgnored private let simulatedAuthorizationStatus: CLAuthorizationStatus?

    override init() {
        let arguments = ProcessInfo.processInfo.arguments
        simulatedAuthorizationStatus = arguments.contains("-location-denied") ? .denied : nil
        authorizationStatus = simulatedAuthorizationStatus ?? manager.authorizationStatus
        if arguments.contains("-location-reduced") {
            latestLocation = CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 41.4026, longitude: 2.1575),
                altitude: 0,
                horizontalAccuracy: 100,
                verticalAccuracy: -1,
                timestamp: .now
            )
        }
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func locate() {
        guard CLLocationManager.locationServicesEnabled() else {
            latestLocation = nil
            errorMessage = "Location Services are turned off. The festival map still works without them."
            return
        }
        pendingLocate = true
        switch authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        case .denied, .restricted:
            pendingLocate = false
            latestLocation = nil
            errorMessage = "Location access is unavailable. You can enable it in Settings; browsing and saved streets still work."
        @unknown default:
            pendingLocate = false
            errorMessage = "Your location is unavailable right now."
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        updateAuthorization(simulatedAuthorizationStatus ?? manager.authorizationStatus)
    }

    func updateAuthorization(_ status: CLAuthorizationStatus) {
        authorizationStatus = status
        if status == .denied || status == .restricted { latestLocation = nil }
        if pendingLocate && (authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways) {
            manager.requestLocation()
        } else if pendingLocate && (authorizationStatus == .denied || authorizationStatus == .restricted) {
            pendingLocate = false
            errorMessage = "Location access is unavailable. You can enable it in Settings; browsing and saved streets still work."
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last(where: { Self.isUsable($0, at: .now) }) else {
            pendingLocate = false
            latestLocation = nil
            errorMessage = "Your location is too old or imprecise to use here. Try again outside or keep browsing the map."
            return
        }
        accept(location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .locationUnknown,
           currentLocation() != nil { return }
        pendingLocate = false
        latestLocation = nil
        errorMessage = "Your location could not be determined. Try again outside or keep browsing the map."
    }

    func accept(_ location: CLLocation, at now: Date = .now) {
        guard Self.isUsable(location, at: now) else {
            latestLocation = nil
            errorMessage = "Your location is too old or imprecise to use here. Try again outside or keep browsing the map."
            return
        }
        latestLocation = location
        pendingLocate = false
        errorMessage = nil
    }

    func currentLocation(at now: Date = .now) -> CLLocation? {
        latestLocation.flatMap { Self.isUsable($0, at: now) ? $0 : nil }
    }

    static func isUsable(_ location: CLLocation, at now: Date) -> Bool {
        abs(location.timestamp.timeIntervalSince(now)) < 30
            && CLLocationCoordinate2DIsValid(location.coordinate)
            && location.horizontalAccuracy >= 0
            && location.horizontalAccuracy <= 1_000
    }
}
