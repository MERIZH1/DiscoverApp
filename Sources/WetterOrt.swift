import CoreLocation
import Foundation

/// Ungefährer Standort für das Wetter in „Für dich“ (22.12.2026, Wunsch Max). Standardmäßig aus; der Schalter steht in
/// den Einstellungen unter „Dieses Gerät“. Auf 0,1° (rund 10 km) gerundet, bevor er das iPhone verlässt, nur beim
/// Öffnen der App und höchstens alle 30 Minuten. Der Server behält nur den letzten Ort (Wiki `einfach-hoeren`, 13f).
@MainActor
final class WetterOrt: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WetterOrt()
    private static let key = "wetterOrt"

    @Published private(set) var an = UserDefaults.standard.bool(forKey: WetterOrt.key)
    @Published private(set) var abgelehnt = false
    private let manager = CLLocationManager()
    private var zuletzt = Date.distantPast

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        manager.delegate = self
    }

    func setzen(_ neu: Bool) {
        an = neu
        UserDefaults.standard.set(neu, forKey: Self.key)
        zuletzt = .distantPast
        guard neu else {
            Task { await DiscoverServices.app?.api.wetterOrt(["aus": true]) }
            return
        }
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()      // Antwort kommt über locationManagerDidChangeAuthorization
        } else {
            auffrischen()
        }
    }

    func auffrischen() {
        guard an else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            abgelehnt = false
            guard Date().timeIntervalSince(zuletzt) > 1800 else { return }
            zuletzt = Date()
            manager.requestLocation()                    // einmalig, keine laufende Ortung
        case .denied, .restricted:
            abgelehnt = true
            an = false
            UserDefaults.standard.set(false, forKey: Self.key)
        default:
            break
        }
    }

    private func senden(_ lat: Double, _ lon: Double) async {
        for _ in 0..<5 {                                 // beim Kaltstart kurz auf die Verbindung warten
            if let app = DiscoverServices.app, app.connected {
                await app.api.wetterOrt(["lat": lat, "lon": lon])
                return
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        zuletzt = .distantPast                           // beim nächsten Öffnen wieder
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.auffrischen() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        let lat = (c.latitude * 10).rounded() / 10, lon = (c.longitude * 10).rounded() / 10
        Task { @MainActor in await self.senden(lat, lon) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
