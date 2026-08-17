import CoreLocation
import Observation

@Observable
final class LocationController: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var authorizationStatus: CLAuthorizationStatus
    private(set) var latestLocation: CLLocation?
    var errorMessage: String?
    private var pendingLocate = false

    override init() {
        authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func locate() {
        guard CLLocationManager.locationServicesEnabled() else {
            errorMessage = "Location Services are turned off. The festival map still works without them."
            return
        }
        pendingLocate = true
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        case .denied, .restricted:
            pendingLocate = false
            errorMessage = "Location access is unavailable. You can enable it in Settings; browsing and saved streets still work."
        @unknown default:
            pendingLocate = false
            errorMessage = "Your location is unavailable right now."
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        if pendingLocate && (authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways) {
            manager.requestLocation()
        } else if pendingLocate && (authorizationStatus == .denied || authorizationStatus == .restricted) {
            pendingLocate = false
            errorMessage = "Location access is unavailable. You can enable it in Settings; browsing and saved streets still work."
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last(where: Self.isUsable) else {
            pendingLocate = false
            errorMessage = "Your location is too old or imprecise to use here. Try again outside or keep browsing the map."
            return
        }
        latestLocation = location
        pendingLocate = false
        errorMessage = nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .locationUnknown,
           latestLocation.map(Self.isUsable) == true { return }
        pendingLocate = false
        errorMessage = "Your location could not be determined. Try again outside or keep browsing the map."
    }

    private static func isUsable(_ location: CLLocation) -> Bool {
        abs(location.timestamp.timeIntervalSinceNow) < 30
            && CLLocationCoordinate2DIsValid(location.coordinate)
            && location.horizontalAccuracy >= 0
            && location.horizontalAccuracy <= 150
    }
}
