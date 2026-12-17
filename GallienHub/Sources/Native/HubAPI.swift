import Foundation

/// Fehler, die die Oberfläche in Klartext zeigen kann.
enum HubFehler: LocalizedError, Equatable {
    case abgemeldet
    case server(String)
    case unerwartet
    case offline

    var errorDescription: String? {
        switch self {
        case .abgemeldet: "Deine Anmeldung ist abgelaufen. Bitte melde dich neu an."
        case .server(let text): text
        case .unerwartet: "Der Server hat unerwartet geantwortet."
        case .offline: "Der Server ist gerade nicht erreichbar – weder über Tailscale noch im Heimnetz."
        }
    }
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
    func senden(_ methode: String, _ pfad: String, body: Data?, csrf: String?) async throws -> Data
}

/// Spricht mit dem Hub über Tailscale und, wenn das nicht geht, direkt im
/// Heimnetz. Der zuletzt erfolgreiche Weg wird zuerst versucht.
struct NetzTransport: HubTransport {
    static let wege: [URL] = [HubAdresse.basis, HubAdresse.lanBasis]
    static var bevorzugt = 0
    static var aktuelleBasis: URL { wege[bevorzugt] }

    /// Eigene Sitzung mit dem gemeinsamen Cookie-Speicher: Das Sitzungscookie
    /// aus der Anmeldung gilt damit für alle weiteren Anfragen und übersteht
    /// einen Neustart der App.
    static let sitzung: URLSession = {
        let konfiguration = URLSessionConfiguration.default
        konfiguration.httpCookieStorage = .shared
        konfiguration.httpCookieAcceptPolicy = .always
        konfiguration.httpShouldSetCookies = true
        konfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        konfiguration.timeoutIntervalForRequest = 25
        konfiguration.waitsForConnectivity = false
        konfiguration.httpAdditionalHeaders = ["User-Agent": "GallienHub-iOS/2.0"]
        return URLSession(configuration: konfiguration)
    }()

    /// Das Sitzungscookie des Hubs ist signiert, nicht an den Namen gebunden.
    /// Nach der Anmeldung über Tailscale gilt es deshalb auch im Heimnetz —
    /// es muss nur für die andere Adresse hinterlegt sein.
    static func spiegleSitzung(nach ziel: URL) {
        guard let host = ziel.host else { return }
        let speicher = HTTPCookieStorage.shared
        let alle = speicher.cookies ?? []
        guard !alle.contains(where: { $0.name == HubAdresse.sitzungsCookie && $0.domain == host }),
              let vorlage = alle.first(where: { $0.name == HubAdresse.sitzungsCookie }) else { return }
        var werte: [HTTPCookiePropertyKey: Any] = [
            .name: vorlage.name, .value: vorlage.value, .domain: host, .path: "/",
        ]
        if let ablauf = vorlage.expiresDate { werte[.expires] = ablauf }
        if ziel.scheme == "https" { werte[.secure] = "TRUE" }
        if let kopie = HTTPCookie(properties: werte) { speicher.setCookie(kopie) }
    }

    func senden(_ methode: String, _ pfad: String, body: Data?, csrf: String?) async throws -> Data {
        let reihenfolge = [Self.bevorzugt] + Self.wege.indices.filter { $0 != Self.bevorzugt }
        for index in reihenfolge {
            do {
                let daten = try await senden(an: Self.wege[index], methode, pfad, body: body, csrf: csrf)
                Self.bevorzugt = index
                return daten
            } catch HubFehler.offline {
                continue
            }
        }
        throw HubFehler.offline
    }

    private func senden(an basis: URL, _ methode: String, _ pfad: String, body: Data?, csrf: String?) async throws -> Data {
        guard let url = URL(string: pfad, relativeTo: basis) else { throw HubFehler.unerwartet }
        Self.spiegleSitzung(nach: basis)
        var anfrage = URLRequest(url: url)
        anfrage.httpMethod = methode
        // Das Heimnetz ist entweder sofort da oder gar nicht.
        anfrage.timeoutInterval = basis == HubAdresse.lanBasis ? 5 : 20
        anfrage.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            anfrage.httpBody = body
            anfrage.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if methode != "GET", let csrf {
            anfrage.setValue(csrf, forHTTPHeaderField: "X-CSRF-Token")
        }

        let daten: Data
        let antwort: URLResponse
        do {
            (daten, antwort) = try await Self.sitzung.data(for: anfrage)
        } catch let fehler as URLError where fehler.code != .cancelled {
            throw HubFehler.offline
        }

        guard let http = antwort as? HTTPURLResponse else { throw HubFehler.unerwartet }
        if http.statusCode == 401 { throw HubFehler.abgemeldet }
        guard (200..<300).contains(http.statusCode) else {
            if let fehler = try? JSONDecoder().decode(FehlerAntwort.self, from: daten),
               let text = fehler.error ?? fehler.message {
                throw HubFehler.server(text)
            }
            throw HubFehler.server("Der Server meldet Fehler \(http.statusCode).")
        }
        // Eine HTML-Seite statt JSON heißt fast immer: Anmeldung verlangt.
        let typ = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if !typ.contains("json"), daten.first == UInt8(ascii: "<") {
            throw HubFehler.abgemeldet
        }
        return daten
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
