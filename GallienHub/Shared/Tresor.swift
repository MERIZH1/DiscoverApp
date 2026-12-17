import Foundation
import Security

/// Adressen des Hubs — für App, Widget und Kurzbefehle gleich.
enum HubAdresse {
    static let basis = URL(string: "https://gallien.tail24f6af.ts.net:8443/")!
    static let tailscaleHost = "gallien.tail24f6af.ts.net"
    static let lanHost = "192.168.2.14"
    static let lanBasis = URL(string: "http://192.168.2.14:1111/")!
    static let sitzungsCookie = "gallien_hub_session"

    static var anmeldung: URL { URL(string: "auth/mobile/start", relativeTo: basis)!.absoluteURL }

    static func austausch(_ code: String) -> URL? {
        var teile = URLComponents(url: URL(string: "auth/mobile/exchange", relativeTo: basis)!.absoluteURL, resolvingAgainstBaseURL: false)
        teile?.queryItems = [URLQueryItem(name: "code", value: code)]
        return teile?.url
    }

    static func pfad(_ wert: String) -> String {
        wert.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? wert
    }
}

/// Der iOS-Schlüsselbund. App und Widget sind mit demselben Profil signiert
/// und teilen sich deshalb dieselbe Zugriffsgruppe.
enum Tresor {
    private static let dienst = "com.gallien.hub"

    static func lesen(_ schluessel: String) -> Data? {
        var abfrage = basis(schluessel)
        abfrage[kSecReturnData as String] = true
        abfrage[kSecMatchLimit as String] = kSecMatchLimitOne
        var ergebnis: AnyObject?
        guard SecItemCopyMatching(abfrage as CFDictionary, &ergebnis) == errSecSuccess else { return nil }
        return ergebnis as? Data
    }

    @discardableResult
    static func schreiben(_ daten: Data, _ schluessel: String) -> Bool {
        let abfrage = basis(schluessel)
        // Nach dem ersten Entsperren lesbar — sonst sähe das Widget auf dem
        // Sperrbildschirm nichts. Bleibt auf diesem Gerät (kein iCloud-Abgleich).
        let werte: [String: Any] = [
            kSecValueData as String: daten,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(abfrage as CFDictionary, werte as CFDictionary)
        if status == errSecItemNotFound {
            let neu = abfrage.merging(werte) { $1 }
            return SecItemAdd(neu as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func loeschen(_ schluessel: String) {
        SecItemDelete(basis(schluessel) as CFDictionary)
    }

    private static func basis(_ schluessel: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: dienst,
            kSecAttrAccount as String: schluessel,
        ]
    }
}

/// Die Anmeldung beim Hub: das signierte Sitzungscookie, sicher verwahrt.
enum Sitzung {
    struct Gespeichert: Codable, Equatable {
        let wert: String
        let ablauf: Date?
        var gemerkt: Date = .now
    }

    private static let schluessel = "sitzung"
    /// Rückfall, falls der Schlüsselbund auf einem Gerät nicht mitspielt —
    /// dann bleibt es wenigstens beim bisherigen Schutz der App-Daten.
    private static let rueckfall = "gallienHub.sitzungRueckfall"

    static func laden() -> Gespeichert? {
        if let daten = Tresor.lesen(schluessel), let wert = try? JSONDecoder().decode(Gespeichert.self, from: daten) {
            return wert
        }
        if let daten = UserDefaults.standard.data(forKey: rueckfall) {
            return try? JSONDecoder().decode(Gespeichert.self, from: daten)
        }
        return nil
    }

    static func merken(_ wert: String, ablauf: Date?) {
        guard let daten = try? JSONEncoder().encode(Gespeichert(wert: wert, ablauf: ablauf)) else { return }
        if Tresor.schreiben(daten, schluessel) {
            UserDefaults.standard.removeObject(forKey: rueckfall)
        } else {
            UserDefaults.standard.set(daten, forKey: rueckfall)
        }
    }

    static func vergessen() {
        Tresor.loeschen(schluessel)
        UserDefaults.standard.removeObject(forKey: rueckfall)
    }

    /// Für Widget und Kurzbefehle, die ohne Cookie-Speicher anfragen.
    static var cookieKopf: String? {
        laden().map { "\(HubAdresse.sitzungsCookie)=\($0.wert)" }
    }
}
