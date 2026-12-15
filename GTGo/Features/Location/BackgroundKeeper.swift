import CoreLocation
import Foundation

// Keeps the process alive while a simulated location is active so the DVT
// session can stay open after the user switches apps. Requires "Always"
// location authorization; the UI surfaces this requirement.
@MainActor
final class BackgroundKeeper: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var authorization: CLAuthorizationStatus
    private let manager = CLLocationManager()
    private var active = false

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = false
    }

    var canRunInBackground: Bool { authorization == .authorizedAlways }

    var descriptionText: String {
        switch authorization {
        case .notDetermined: return "未授权"
        case .restricted, .denied: return "已拒绝"
        case .authorizedWhenInUse: return "仅使用期间"
        case .authorizedAlways: return "始终"
        @unknown default: return "未知"
        }
    }

    func start() {
        active = true
        if authorization == .notDetermined { manager.requestAlwaysAuthorization() }
        update()
    }

    func stop() {
        active = false
        manager.stopUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        update()
    }

    private func update() {
        guard active else { return }
        guard authorization == .authorizedAlways else {
            manager.stopUpdatingLocation()
            return
        }
        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
    }
}