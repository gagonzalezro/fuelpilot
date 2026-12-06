import CoreLocation
import Foundation
import UIKit

@MainActor
final class LocationManager: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var location: CLLocation?
    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var lastError: String?
    @Published private(set) var waiting = false
    @Published private(set) var approximate = false
    private var manager: CLLocationManager?
    private var timeout: Task<Void, Never>?
    #if DEBUG
    private let fixtureLocationDenied = ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_LOCATION_DENIED"] == "1"
    private let fixtureOrigin = ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_ORIGIN"] == "1"
    #endif

    override init() {
        let manager = CLLocationManager()
        authorizationStatus = manager.authorizationStatus
        super.init()
        #if DEBUG
        if fixtureLocationDenied { authorizationStatus = .denied }
        if fixtureOrigin, !fixtureLocationDenied {
            location = CLLocation(latitude: -35.2809, longitude: 149.13)
            authorizationStatus = .authorizedWhenInUse
        }
        #endif
    }

    static func valid(_ location: CLLocation, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(location.timestamp)
        return CLLocationCoordinate2DIsValid(location.coordinate) && location.horizontalAccuracy.isFinite && location.horizontalAccuracy >= 0 && age >= -5 && age <= 60
    }

    func cancel() {
        timeout?.cancel(); timeout = nil
        manager?.stopUpdatingLocation(); manager?.delegate = nil; manager = nil
        waiting = false
    }

    func start() {
        cancel(); lastError = nil; location = nil
        #if DEBUG
        if fixtureLocationDenied { authorizationStatus = .denied; lastError = "Ubicación no autorizada."; return }
        if fixtureOrigin {
            location = CLLocation(latitude: -35.2809, longitude: 149.13)
            authorizationStatus = .authorizedWhenInUse
            waiting = false
            return
        }
        #endif
        let request = CLLocationManager(); manager = request
        request.delegate = self; request.desiredAccuracy = kCLLocationAccuracyBest
        authorizationStatus = request.authorizationStatus
        switch authorizationStatus {
        case .notDetermined: waiting = true; request.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: beginUpdates(request)
        default: lastError = "Ubicación no autorizada."; cancel()
        }
    }
    private func beginUpdates(_ request: CLLocationManager) {
        guard manager === request, timeout == nil else { return }
        waiting = true; request.startUpdatingLocation()
        timeout = Task { [weak self, weak request] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, let request, self.manager === request else { return }
            self.lastError = "No se pudo obtener la ubicación a tiempo."
            self.cancel()
        }
    }
    func checkAuthorization() {
        #if DEBUG
        if fixtureLocationDenied { authorizationStatus = .denied; return }
        #endif
        authorizationStatus = CLLocationManager().authorizationStatus
    }
    func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
    func locationManagerDidChangeAuthorization(_ request: CLLocationManager) {
        guard manager === request else { return }
        authorizationStatus = request.authorizationStatus
        switch authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: beginUpdates(request)
        case .denied, .restricted: lastError = "Ubicación no autorizada."; cancel()
        default: break
        }
    }
    func locationManager(_ request: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard manager === request, request.authorizationStatus == .authorizedWhenInUse || request.authorizationStatus == .authorizedAlways, let value = locations.last(where: { Self.valid($0) }) else { return }
        approximate = request.accuracyAuthorization == .reducedAccuracy
        cancel(); location = value
    }
    func locationManager(_ request: CLLocationManager, didFailWithError error: Error) {
        guard manager === request else { return }
        if let error = error as? CLError, error.code == .locationUnknown { return }
        lastError = "GPS no disponible. Puedes buscar una zona manualmente."
        cancel()
    }
}
