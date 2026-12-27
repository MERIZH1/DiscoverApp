import Foundation
import Synchronization

/// Fehler, die die Oberfläche in Klartext zeigen kann.
enum HubFehler: LocalizedError, Equatable {
    case abgemeldet
    case server(String)
    case unerwartet
    case offline
    /// Verschickt, aber keine Antwort — es kann trotzdem geklappt haben.
    case keineAntwort

    var errorDescription: String? {
        switch self {
        case .abgemeldet: "Deine Anmeldung ist abgelaufen. Bitte melde dich neu an."
        case .server(let text): text
        case .unerwartet: "Der Server hat unerwartet geantwortet."
        case .offline: "Der Server ist gerade nicht erreichbar – weder über Tailscale noch im Heimnetz."
        case .keineAntwort: "Der Server hat nicht geantwortet. Schau kurz nach, ob es trotzdem geklappt hat."
        }
    }
}

extension Error {
    /// Abgelöst statt gescheitert: Seite verlassen, neue Suche, neu geladen.
    var istAbbruch: Bool { self is CancellationError || (self as? URLError)?.code == .cancelled }
}

private struct FehlerAntwort: Decodable {
    let error: String?
    let message: String?
}

/// Eine Antwort, die nur eine Meldung trägt („ok", „message").
struct Meldung: Decodable {
    let ok: Bool?
    let message: String?
}

/// Überträgt Anfragen an den Hub. Im Vorführmodus (Screenshots, Tests)
/// ersetzt `DemoTransport` den echten Server.
protocol HubTransport: Sendable {
    func senden(_ methode: String, _ pfad: String, body: Data?, typ: String, csrf: String?) async throws -> Data
    /// Lädt eine Datei in den temporären Ordner und meldet den Anteil (0…1).
    func herunterladen(_ pfad: String, als name: String, melden: @escaping @Sendable (Double) -> Void) async throws -> URL
}

extension HubTransport {
    func senden(_ methode: String, _ pfad: String, body: Data?, csrf: String?) async throws -> Data {
        try await senden(methode, pfad, body: body, typ: "application/json", csrf: csrf)
    }
}

/// Meldet den Fortschritt eines Downloads. Die async-Fassung von URLSession
/// ruft die üblichen Download-Rückmeldungen nicht auf, `progress` stimmt aber.
private final class LadeFortschritt: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let melden: @Sendable (Double) -> Void
    private var beobachter: NSKeyValueObservation?

    init(_ melden: @escaping @Sendable (Double) -> Void) { self.melden = melden }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let melden = melden
        beobachter = task.progress.observe(\.fractionCompleted) { stand, _ in melden(stand.fractionCompleted) }
    }
}

/// Spricht mit dem Hub über Tailscale und, wenn das nicht geht, direkt im
/// Heimnetz. Der zuletzt erfolgreiche Weg wird zuerst versucht.
struct NetzTransport: HubTransport {
    static let wege: [URL] = [HubAdresse.basis, HubAdresse.lanBasis]
    /// Zuletzt erfolgreicher Weg — von mehreren Anfragen gleichzeitig gelesen.
    private static let bevorzugterWeg = Mutex(0)
    static var bevorzugt: Int {
        get { bevorzugterWeg.withLock { $0 } }
        set { bevorzugterWeg.withLock { $0 = newValue } }
    }
    static var aktuelleBasis: URL { wege[bevorzugt] }

    /// Cookies nur im Arbeitsspeicher. Dauerhaft liegt die Anmeldung im
    /// Schlüsselbund (`Sitzung`) — nicht als Cookie-Datei im App-Ordner.
    static let konfiguration: URLSessionConfiguration = {
        let konfiguration = URLSessionConfiguration.ephemeral
        konfiguration.httpCookieAcceptPolicy = .always
        konfiguration.httpShouldSetCookies = true
        konfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        konfiguration.timeoutIntervalForRequest = 25
        konfiguration.waitsForConnectivity = false
        konfiguration.httpAdditionalHeaders = ["User-Agent": "GallienHub-iOS/2.0"]
        return konfiguration
    }()
    static var speicher: HTTPCookieStorage { konfiguration.httpCookieStorage ?? .shared }
    static let sitzung = URLSession(configuration: konfiguration)

    private static let sperre = NSLock()
    // Beide nur unter `sperre` gelesen und geschrieben.
    nonisolated(unsafe) private static var zuletztGemerkt: String?
    nonisolated(unsafe) private static var zuletztMerkzeit: Date?
    private static let einmalHergestellt: Void = stelleSitzungHer()

    /// Holt die Anmeldung aus dem Schlüsselbund in den Cookie-Speicher —
    /// für Tailscale und Heimnetz, denn das Cookie ist signiert, nicht an
    /// den Namen gebunden.
    private static func stelleSitzungHer() {
        // Umzug: Bis 2.0.11 lag das Cookie im gemeinsamen Speicher (als Datei).
        if speicher !== HTTPCookieStorage.shared {
            let alt = HTTPCookieStorage.shared.cookies?.filter { $0.name == HubAdresse.sitzungsCookie } ?? []
            if Sitzung.laden() == nil, let vorlage = alt.first {
                Sitzung.merken(vorlage.value, ablauf: vorlage.expiresDate)
            }
            alt.forEach(HTTPCookieStorage.shared.deleteCookie)
        }
        guard let gespeichert = Sitzung.laden() else { return }
        sperre.withLock { zuletztGemerkt = gespeichert.wert; zuletztMerkzeit = gespeichert.gemerkt }
        for basis in wege { setze(gespeichert.wert, ablauf: gespeichert.ablauf, fuer: basis) }
    }

    private static func setze(_ wert: String, ablauf: Date?, fuer ziel: URL) {
        guard let host = ziel.host else { return }
        var werte: [HTTPCookiePropertyKey: Any] = [
            .name: HubAdresse.sitzungsCookie, .value: wert, .domain: host, .path: "/",
        ]
        if let ablauf { werte[.expires] = ablauf }
        if ziel.scheme == "https" { werte[.secure] = "TRUE" }
        if let cookie = HTTPCookie(properties: werte) { speicher.setCookie(cookie) }
    }

    /// Nach der Anmeldung über Tailscale gilt das Cookie auch im Heimnetz —
    /// es muss nur für die andere Adresse hinterlegt sein.
    static func spiegleSitzung(nach ziel: URL) {
        guard let host = ziel.host else { return }
        let alle = speicher.cookies?.filter { $0.name == HubAdresse.sitzungsCookie } ?? []
        guard !alle.contains(where: { $0.domain == host }), let vorlage = alle.first else { return }
        setze(vorlage.value, ablauf: vorlage.expiresDate, fuer: ziel)
    }

    /// Schreibt die aktuelle Anmeldung in den Schlüsselbund. Flask signiert
    /// bei jeder Antwort neu, ein älteres Cookie bleibt aber gültig — darum
    /// nur alle paar Stunden, außer direkt nach der Anmeldung.
    static func merkeSitzung(sofort: Bool = false) {
        guard let aktuell = speicher.cookies?
            .filter({ $0.name == HubAdresse.sitzungsCookie })
            .max(by: { ($0.expiresDate ?? .distantPast) < ($1.expiresDate ?? .distantPast) }) else { return }
        let faellig = sperre.withLock { () -> Bool in
            guard aktuell.value != zuletztGemerkt else { return false }
            let alt = zuletztMerkzeit.map { Date.now.timeIntervalSince($0) } ?? .infinity
            guard sofort || alt > 6 * 3600 else { return false }
            zuletztGemerkt = aktuell.value
            zuletztMerkzeit = .now
            return true
        }
        if faellig { Sitzung.merken(aktuell.value, ablauf: aktuell.expiresDate) }
    }

    /// Abmelden: Cookie weg, Schlüsselbund leer, Widget ohne Stand.
    static func vergiss() {
        speicher.cookies?.forEach(speicher.deleteCookie)
        sperre.withLock { zuletztGemerkt = nil; zuletztMerkzeit = nil }
        Sitzung.vergessen()
        Tresor.loeschen("widget-stand")
    }

    func senden(_ methode: String, _ pfad: String, body: Data?, typ: String, csrf: String?) async throws -> Data {
        // Aktionen dürfen nur einmal ankommen, und manche Abfragen dauern lange.
        // Beides verträgt kein „nach fünf Sekunden den anderen Weg versuchen“:
        // erst nachsehen, welcher Weg steht, dann genau einmal mit Geduld senden.
        if methode != "GET" || Self.dauertLange(pfad) {
            let index = try await Self.erreichbarerWeg()
            let daten = try await senden(an: Self.wege[index], methode, pfad, body: body, typ: typ, csrf: csrf, frist: 100)
            Self.bevorzugt = index
            return daten
        }
        for index in Self.reihenfolge {
            do {
                let daten = try await senden(an: Self.wege[index], methode, pfad, body: body, typ: typ, csrf: csrf, frist: nil)
                Self.bevorzugt = index
                return daten
            } catch HubFehler.offline {
                continue
            }
        }
        throw HubFehler.offline
    }

    func herunterladen(_ pfad: String, als name: String, melden: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let index = try await Self.erreichbarerWeg()
        let ort = try await herunterladen(von: Self.wege[index], pfad, als: name, melden: melden)
        Self.bevorzugt = index
        return ort
    }

    /// Die Release-Suche fragt alle Quellen ab, die Datenplatte schläft
    /// manchmal und braucht gut zehn Sekunden zum Anlaufen.
    static func dauertLange(_ pfad: String) -> Bool {
        pfad.hasPrefix("/api/files") || pfad.contains("/releases?") || pfad.hasPrefix("/api/logs/search")
    }

    /// Der erste Weg, auf dem wirklich der Hub antwortet.
    private static func erreichbarerWeg() async throws -> Int {
        for index in reihenfolge {
            guard let url = URL(string: "/healthz", relativeTo: wege[index]) else { continue }
            var anfrage = URLRequest(url: url)
            anfrage.timeoutInterval = wege[index] == HubAdresse.lanBasis ? 4 : 12
            do {
                let (daten, antwort) = try await sitzung.data(for: anfrage)
                if (antwort as? HTTPURLResponse)?.statusCode == 200, daten.first == UInt8(ascii: "{") { return index }
            } catch let fehler as URLError where fehler.code != .cancelled {
                continue
            }
        }
        throw HubFehler.offline
    }

    private static var reihenfolge: [Int] {
        let zuerst = bevorzugt
        return [zuerst] + wege.indices.filter { $0 != zuerst }
    }

    private static func anfrage(an basis: URL, _ methode: String, _ pfad: String, frist: TimeInterval?) throws -> URLRequest {
        guard let url = URL(string: pfad, relativeTo: basis) else { throw HubFehler.unerwartet }
        _ = einmalHergestellt
        spiegleSitzung(nach: basis)
        var anfrage = URLRequest(url: url)
        anfrage.httpMethod = methode
        // Das Heimnetz ist entweder sofort da oder gar nicht.
        anfrage.timeoutInterval = frist ?? (basis == HubAdresse.lanBasis ? 6 : 20)
        anfrage.setValue("application/json", forHTTPHeaderField: "Accept")
        return anfrage
    }

    @discardableResult
    private static func pruefe(_ antwort: URLResponse, _ inhalt: () -> Data) throws -> HTTPURLResponse {
        guard let http = antwort as? HTTPURLResponse else { throw HubFehler.unerwartet }
        if http.statusCode == 401 { throw HubFehler.abgemeldet }
        guard (200..<300).contains(http.statusCode) else {
            if let fehler = try? JSONDecoder().decode(FehlerAntwort.self, from: inhalt()),
               let text = fehler.error ?? fehler.message {
                throw HubFehler.server(text)
            }
            // Nur Tailscale antwortet, der Hub dahinter ist weg (Neustart, Update).
            if (502...504).contains(http.statusCode) { throw HubFehler.offline }
            throw HubFehler.server("Der Server meldet Fehler \(http.statusCode).")
        }
        return http
    }

    private func herunterladen(von basis: URL, _ pfad: String, als name: String, melden: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let anfrage = try Self.anfrage(an: basis, "GET", pfad, frist: 100)
        let ort: URL
        let antwort: URLResponse
        do {
            (ort, antwort) = try await Self.sitzung.download(for: anfrage, delegate: LadeFortschritt(melden))
        } catch let fehler as URLError where fehler.code != .cancelled {
            throw HubFehler.offline
        }
        defer { try? FileManager.default.removeItem(at: ort) }
        try Self.pruefe(antwort) { (try? Data(contentsOf: ort)) ?? Data() }
        let ziel = try DateiAblage.neu().appendingPathComponent(name)
        try FileManager.default.moveItem(at: ort, to: ziel)
        return ziel
    }

    private func senden(an basis: URL, _ methode: String, _ pfad: String, body: Data?, typ: String, csrf: String?, frist: TimeInterval?) async throws -> Data {
        var anfrage = try Self.anfrage(an: basis, methode, pfad, frist: frist)
        if let body {
            anfrage.httpBody = body
            anfrage.setValue(typ, forHTTPHeaderField: "Content-Type")
        }
        if methode != "GET", let csrf {
            anfrage.setValue(csrf, forHTTPHeaderField: "X-CSRF-Token")
        }

        let daten: Data
        let antwort: URLResponse
        do {
            (daten, antwort) = try await Self.sitzung.data(for: anfrage)
        } catch let fehler as URLError where fehler.code != .cancelled {
            // Unterwegs abgerissen: Bei einer Aktion ist offen, ob sie ankam.
            if methode != "GET", [.timedOut, .networkConnectionLost].contains(fehler.code) { throw HubFehler.keineAntwort }
            throw HubFehler.offline
        }

        let http = try Self.pruefe(antwort) { daten }
        // Eine HTML-Seite statt JSON heißt fast immer: Anmeldung verlangt.
        let art = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if !art.contains("json"), daten.first == UInt8(ascii: "<") {
            throw HubFehler.abgemeldet
        }
        Self.merkeSitzung()
        return daten
    }
}

/// Suchbegriffe und andere Werte hinter dem Fragezeichen. `.urlQueryAllowed` lässt „&“ und „+“ stehen, aus
/// „Tom & Jerry“ würde dann „Tom “.
extension HubAdresse {
    private static let wertZeichen = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func wert(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: wertZeichen) ?? ""
    }
}

enum HubJSON {
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    static func daten(_ objekt: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: objekt)
    }
}
