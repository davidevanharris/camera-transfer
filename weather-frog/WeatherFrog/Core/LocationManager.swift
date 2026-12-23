import Foundation
import CoreLocation

/// Asks for the device location once per launch and names it.
final class LocationManager: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    var onLocation: (@MainActor (_ latitude: Double, _ longitude: Double, _ name: String, _ region: String) -> Void)?
    /// Called when there will be no location: the answer was "no", or every try failed.
    var onGaveUp: (@MainActor () -> Void)?
    private var retries = 0

    /// The name used when the place cannot be named (no internet, or nothing but open country).
    static let fallbackName = "My location"

    /// How long to wait before asking again after a failed try, or nil to stop asking.
    static func retryDelay(afterFailures failures: Int, denied: Bool) -> TimeInterval? {
        denied || failures > 3 ? nil : Double(failures) * 3
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var isDenied: Bool {
        manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted
    }

    func start() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            break
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.requestLocation()
        } else if isDenied {
            Task { @MainActor [weak self] in self?.onGaveUp?() }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        retries = 0
        let latitude = location.coordinate.latitude
        let longitude = location.coordinate.longitude
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            let mark = placemarks?.first
            // Never the placemark's own name: for a coordinate that is usually a street address.
            let name = mark?.locality ?? mark?.subAdministrativeArea ?? mark?.administrativeArea ?? LocationManager.fallbackName
            let region = [mark?.administrativeArea, mark?.country].compactMap { $0 }.joined(separator: ", ")
            Task { @MainActor in
                self?.onLocation?(latitude, longitude, name, region)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // No location is fine: the person can search for a place instead. But a first fix can simply be slow
        // (a cold start, indoors), so ask a few more times before giving up, unless the answer was "no".
        retries += 1
        guard let delay = Self.retryDelay(afterFailures: retries, denied: (error as? CLError)?.code == .denied || isDenied) else {
            Task { @MainActor [weak self] in self?.onGaveUp?() }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.isDenied else { return }
            self.manager.requestLocation()
        }
    }
}
