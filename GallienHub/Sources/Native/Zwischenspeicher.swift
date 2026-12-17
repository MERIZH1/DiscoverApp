import Foundation

/// Letzter Stand jeder Ansicht auf dem Gerät. Ohne Verbindung zeigt die App
/// diesen Stand (mit Uhrzeit) statt leerer Seiten und Ladekreisel.
enum Zwischenspeicher {
    /// Nur Lesestände, die eine Ansicht tragen — keine Protokolle, keine Einmal-Tickets.
    private static let erlaubt = [
        "/api/bootstrap", "/api/containers", "/api/metrics/current", "/api/integrations/sabnzbd",
        "/api/control/events", "/api/media/pipeline", "/api/recent", "/api/updates", "/api/resilience",
        "/api/catalog", "/api/media/quality", "/api/control/autopilot",
    ]

    private static var ordner: URL? {
        guard let basis = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let ordner = basis.appendingPathComponent("hub-stand", isDirectory: true)
        try? FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        return ordner
    }

    private static func datei(_ pfad: String) -> URL? {
        let ohneAbfrage = pfad.split(separator: "?", maxSplits: 1).first.map(String.init) ?? pfad
        guard erlaubt.contains(ohneAbfrage) else { return nil }
        let name = ohneAbfrage.map { $0.isLetter || $0.isNumber ? $0 : "_" }
        return ordner?.appendingPathComponent(String(name) + ".json")
    }

    static func merken(_ daten: Data, fuer pfad: String) {
        guard let datei = datei(pfad) else { return }
        try? daten.write(to: datei, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func lesen(_ pfad: String) -> (daten: Data, zeit: Date)? {
        guard let datei = datei(pfad), let daten = try? Data(contentsOf: datei) else { return nil }
        let zeit = (try? datei.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        return (daten, zeit)
    }

    static func leeren() {
        guard let ordner else { return }
        try? FileManager.default.removeItem(at: ordner)
    }
}
