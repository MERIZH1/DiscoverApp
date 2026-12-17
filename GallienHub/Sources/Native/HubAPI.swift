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
        case .offline: "Der Server ist gerade nicht erreichbar. Ist Tailscale verbunden?"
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

struct NetzTransport: HubTransport {
    let basis: URL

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

    func senden(_ methode: String, _ pfad: String, body: Data?, csrf: String?) async throws -> Data {
        guard let url = URL(string: pfad, relativeTo: basis) else { throw HubFehler.unerwartet }
        var anfrage = URLRequest(url: url)
        anfrage.httpMethod = methode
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
