import Foundation
import CoreLocation

/// Asks for the device location once per launch and names it.
final class LocationManager: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    var onLocation: (@MainActor (_ latitude: Double, _ longitude: Double, _ name: String, _ region: String) -> Void)?
    private var retries = 0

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
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        retries = 0
        let latitude = location.coordinate.latitude
        let longitude = location.coordinate.longitude
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            let mark = placemarks?.first
            let name = mark?.locality ?? mark?.name ?? "My location"
            let region = [mark?.administrativeArea, mark?.country].compactMap { $0 }.joined(separator: ", ")
            Task { @MainActor in
                self?.onLocation?(latitude, longitude, name, region)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // No location is fine: the person can search for a place instead. But a first fix can simply be slow
        // (a cold start, indoors), so ask a few more times before giving up, unless the answer was "no".
        if (error as? CLError)?.code == .denied || retries >= 3 { return }
        retries += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(retries) * 3) { [weak self] in
            guard let self, !self.isDenied else { return }
            self.manager.requestLocation()
        }
    }
}
