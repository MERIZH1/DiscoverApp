import Foundation

/// Kompakter Serverstand aus `/api/mobile/widget` — für Widget, Kurzbefehle
/// und den Sperrbildschirm.
struct WidgetStand: Codable, Equatable {
    struct Dienste: Codable, Equatable {
        let running: Int
        let active: Int
        let disturbed: Int
    }

    struct Downloads: Codable, Equatable {
        let count: Int
        let paused: Bool
        let speed: String
        let timeLeft: String
        let current: String
        let progress: Double?
    }

    /// Ganzer Server (Messwert plus Zuschlag) und Kosten nach dem eingestellten Tarif.
    struct Energie: Codable, Equatable {
        let watts: Double?
        let todayKwh: Double?
        let todayEur: Double?
        let monthEur: Double?
        let monthForecastEur: Double?
    }

    let updatedAt: Int
    let services: Dienste
    let warnings: Int
    let topWarning: String
    let cpu: Double?
    let memory: Double?
    let disk: Double?
    /// CPU-Paketleistung in Watt (RAPL), wie im Taskleisten-Widget am PC.
    let power: Double?
    let temperature: Double?
    let downloads: Downloads
    /// Fehlt bei älteren Hub-Fassungen.
    var energy: Energie?

    var zeit: Date { Date(timeIntervalSince1970: TimeInterval(updatedAt)) }

    enum Lage { case gut, hinweis, stoerung }

    var lage: Lage {
        if services.disturbed > 0 { return .stoerung }
        if warnings > 0 { return .hinweis }
        return .gut
    }

    /// Eine Zeile, die zur Statuskarte in der App passt.
    var titel: String {
        if services.disturbed > 0 {
            return services.disturbed == 1 ? "Ein Dienst gestört" : "\(services.disturbed) Dienste gestört"
        }
        if warnings > 0 {
            return warnings == 1 ? "Ein Hinweis offen" : "\(warnings) Hinweise offen"
        }
        return "Alles läuft"
    }

    var diensteText: String {
        services.running == services.active ? "Alle \(services.active) Dienste laufen" : "\(services.running) von \(services.active) laufen"
    }

    /// „4,2 W“ unter 10 Watt, sonst ganze Watt.
    static func watt(_ wert: Double) -> String {
        let zahl = wert < 10 ? wert.formatted(.number.precision(.fractionLength(1))) : "\(Int(wert.rounded()))"
        return "\(zahl) W"
    }

    static func euro(_ wert: Double) -> String {
        wert.formatted(.currency(code: "EUR").locale(Locale(identifier: "de_DE")))
    }

    var downloadText: String {
        if downloads.count == 0 { return "Keine Downloads" }
        if downloads.paused { return "\(downloads.count) pausiert" }
        return "\(downloads.count) · \(tempo)"
    }

    /// „38.4 M“ von SABnzbd → „38,4 MB/s“.
    private var tempo: String {
        let zahl = downloads.speed.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ".", with: ",")
        return zahl + (zahl.last?.isLetter == true ? "B/s" : " B/s")
    }

    /// Ein Satz für Siri und Kurzbefehle.
    var satz: String {
        var teile = [titel + "."]
        teile.append(diensteText + ".")
        if let cpu { teile.append("Prozessor \(Int(cpu.rounded())) %.") }
        if let disk { teile.append("Platte \(Int(disk.rounded())) % belegt.") }
        if let power { teile.append("Der Prozessor zieht \(Self.watt(power)).") }
        if downloads.count > 0 {
            teile.append(downloads.paused ? "Downloads pausiert." : "\(downloads.count) Download\(downloads.count == 1 ? "" : "s") mit \(tempo).")
        }
        if !topWarning.isEmpty, services.disturbed + warnings > 0 { teile.append(topWarning + ".") }
        return teile.joined(separator: " ")
    }

    // MARK: Ablage und Abruf

    private static let schluessel = "widget-stand"

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    static func gemerkt() -> WidgetStand? {
        Tresor.lesen(schluessel).flatMap { try? decoder.decode(WidgetStand.self, from: $0) }
    }

    func merken() {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        if let daten = try? encoder.encode(self) { Tresor.schreiben(daten, Self.schluessel) }
    }

    /// Holt den Stand direkt vom Hub — erst über Tailscale, dann im Heimnetz.
    /// Ohne Anmeldung oder ohne Netz: nil.
    static func holen(zeitlimit: TimeInterval = 8) async -> WidgetStand? {
        guard let cookie = Sitzung.cookieKopf else { return nil }
        let konfiguration = URLSessionConfiguration.ephemeral
        konfiguration.httpShouldSetCookies = false
        konfiguration.timeoutIntervalForRequest = zeitlimit
        let sitzung = URLSession(configuration: konfiguration)
        for basis in [HubAdresse.basis, HubAdresse.lanBasis] {
            guard let url = URL(string: "api/mobile/widget", relativeTo: basis) else { continue }
            var anfrage = URLRequest(url: url)
            anfrage.setValue(cookie, forHTTPHeaderField: "Cookie")
            anfrage.setValue("application/json", forHTTPHeaderField: "Accept")
            anfrage.timeoutInterval = basis == HubAdresse.lanBasis ? 4 : zeitlimit
            guard let (daten, antwort) = try? await sitzung.data(for: anfrage),
                  (antwort as? HTTPURLResponse)?.statusCode == 200,
                  let stand = try? decoder.decode(WidgetStand.self, from: daten) else { continue }
            return stand
        }
        return nil
    }

    static let beispiel = WidgetStand(
        updatedAt: Int(Date.now.timeIntervalSince1970),
        services: Dienste(running: 15, active: 15, disturbed: 0),
        warnings: 0, topWarning: "", cpu: 12, memory: 42, disk: 71, power: 6.4, temperature: 47,
        downloads: Downloads(count: 2, paused: false, speed: "38.4 M", timeLeft: "0:04:12", current: "Leuchtfeuer.S03E04.German.DL.1080p.WEB.h264", progress: 64),
        energy: Energie(watts: 14.4, todayKwh: 0.21, todayEur: 0.07, monthEur: 1.86, monthForecastEur: 3.24)
    )
}
