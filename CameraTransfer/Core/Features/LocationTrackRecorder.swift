import Foundation
import CoreLocation

// Thin Core Location recorder behind a protocol. Core Location works on the device itself (GPS); the
// app sends nothing anywhere. Opt-in only: nothing starts until the user turns geotagging on.
// Needs NSLocationWhenInUseUsageDescription in Info.plist before `start()` is wired to a screen.

protocol LocationTrackRecording: AnyObject {
    var isRecording: Bool { get }
    /// Asks for When-In-Use permission if needed and starts recording.
    func start()
    /// Stops and returns the recorded track.
    func stop() -> LocationTrack
}

final class CoreLocationTrackRecorder: NSObject, LocationTrackRecording, CLLocationManagerDelegate {
    private let manager: CLLocationManager
    private let lock = NSLock()
    private var track = LocationTrack()
    private(set) var isRecording = false
    /// Called on the main thread with each accepted point.
    var onPoint: ((LocationTrackPoint) -> Void)?

    override init() {
        manager = CLLocationManager()
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 10
        manager.activityType = .other
        manager.pausesLocationUpdatesAutomatically = true
    }

    func start() {
        guard !isRecording else { return }
        lock.lock()
        track = LocationTrack()
        lock.unlock()
        isRecording = true
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        manager.startUpdatingLocation()
    }

    func stop() -> LocationTrack {
        manager.stopUpdatingLocation()
        isRecording = false
        lock.lock()
        defer { lock.unlock() }
        return track
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for location in locations {
            let point = LocationTrackPoint(timestamp: location.timestamp,
                                           latitude: location.coordinate.latitude,
                                           longitude: location.coordinate.longitude,
                                           horizontalAccuracy: location.horizontalAccuracy,
                                           altitude: location.verticalAccuracy >= 0 ? location.altitude : nil)
            guard point.isValid else { continue }
            lock.lock()
            track.append(point)
            lock.unlock()
            onPoint?(point)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Errors such as a temporarily unknown location are not fatal; recording continues.
    }
}
