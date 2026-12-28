import Foundation

// Alle Felder sind optional: Ein fehlendes oder neues Feld am Server darf
// die App nie zum Absturz bringen. Die berechneten Eigenschaften liefern
// sinnvolle Standardwerte für die Oberfläche.

/// Nimmt jeden JSON-Wert an, ohne ihn zu lesen. Für Felder, die mal `null`,
/// mal ein Objekt sind und nur als „vorhanden ja/nein" interessieren.
struct BeliebigerWert: Decodable, Hashable {
    init() {}
    init(from decoder: Decoder) throws {}
}

// MARK: - Anmeldung

struct Bootstrap: Decodable {
    struct Nutzer: Decodable {
        let name: String?
        let preferredUsername: String?
        let isAdmin: Bool?
    }
    struct Adressen: Decodable {
        let tailscale: String?
        let lan: String?
        let authentik: String?
    }
    let csrfToken: String?
    let isAdmin: Bool?
    let name: String?
    let user: Nutzer?
    let urls: Adressen?

    var anzeigename: String {
        let roh = user?.name ?? name ?? user?.preferredUsername ?? "du"
        return roh.split(separator: " ").first.map(String.init) ?? roh
    }

    /// Vorname für die Begrüßung — ohne den Platzhalter des Authentik-Verwalterkontos.
    var vorname: String? {
        let name = anzeigename
        let platzhalter = ["authentik", "akadmin", "du", "admin"]
        return platzhalter.contains(name.lowercased()) ? nil : name
    }
}

// MARK: - Container

struct Container: Decodable, Identifiable, Hashable {
    struct Port: Decodable, Hashable {
        let ip: String?
        let `private`: Int?
        let `public`: Int?
        let type: String?
    }
    let id: String
    let name: String?
    let displayName: String?
    let description: String?
    let category: String?
    let icon: String?
    let image: String?
    let project: String?
    let state: String?
    let status: String?
    let health: String?
    let canControl: Bool?
    let `protected`: Bool?
    let `internal`: Bool?
    let manuallyStopped: Bool?
    let launchPort: Int?
    let launchScheme: String?
    let launchPath: String?
    let launchUrl: String?
    let proxyPort: Int?
    let ports: [Port]?
    /// "seerr": Der Hub meldet beim Öffnen stellvertretend an.
    let sso: String?
    /// Geschützt, aber über den Server-Helfer neu startbar.
    let hostRestart: Bool?

    var titel: String { displayName ?? name ?? "Unbenannt" }
    var kategorie: String { category ?? "Sonstiges" }
    var laeuft: Bool { state == "running" }
    var ungesund: Bool { health == "unhealthy" }
    var steuerbar: Bool { (canControl ?? false) && !(`protected` ?? false) }
    /// Einmal-Job, der sauber mit Code 0 fertig wurde (Import, Ersteinrichtung).
    var beendet: Bool { state == "exited" && (status ?? "").hasPrefix("Exited (0)") }
    /// Absichtlich gestoppt (Liste im Hub) oder sauber fertig — kein Problem,
    /// nur ausgeblendet.
    var abgeschaltet: Bool { !laeuft && (manuallyStopped == true || beendet) }
    /// Läuft nicht oder ist krank, obwohl er laufen sollte.
    var gestoert: Bool { ungesund || (!laeuft && !abgeschaltet) }

    var zustandText: String {
        if ungesund { return "Gestört" }
        if laeuft { return health == "starting" ? "Startet" : "Läuft" }
        if manuallyStopped == true { return "Gestoppt" }
        if beendet { return "Erledigt" }
        switch state ?? "" {
        case "restarting": return "Startet neu"
        case "paused": return "Pausiert"
        case "created": return "Angelegt"
        default: return "Aus"
        }
    }

    /// Dieselbe Logik wie im Web: über Tailscale läuft jeder Dienst hinter
    /// dem Türsteher auf einem eigenen HTTPS-Port.
    func startAdresse(tailscale: Bool = true) -> URL? {
        if let launchUrl, let url = URL(string: launchUrl) { return url }
        guard let port = launchPort else { return nil }
        var pfad = launchPath ?? "/"
        if !pfad.hasPrefix("/") { pfad = "/" + pfad }
        if tailscale, let proxy = proxyPort {
            return URL(string: "https://\(HubAdresse.tailscaleHost):\(proxy)\(pfad)")
        }
        let schema = launchScheme ?? "http"
        let ohnePort = (schema == "https" && port == 443) || (schema == "http" && port == 80)
        return URL(string: "\(schema)://\(HubAdresse.lanHost)\(ohnePort ? "" : ":\(port)")\(pfad)")
    }
}

struct ContainerListe: Decodable {
    struct Zusammenfassung: Decodable {
        let total: Int?
        let running: Int?
        let stopped: Int?
        let unhealthy: Int?
    }
    let containers: [Container]
    let summary: Zusammenfassung?
}

struct ContainerStatistik: Decodable {
    let cpuPercent: Double?
    let memoryPercent: Double?
    let memoryUsage: Int64?
    let memoryLimit: Int64?
}

struct ContainerProtokoll: Decodable {
    let logs: String?
}

struct ZuletztGeoeffnet: Decodable {
    struct Eintrag: Decodable, Hashable {
        let containerName: String?
        let displayName: String?
        let ts: Int?
    }
    let entries: [Eintrag]
}

struct SeerrKonto: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
}

struct SeerrKonten: Decodable {
    let accounts: [SeerrKonto]
}

// MARK: - Messwerte

struct Datentraeger: Decodable, Hashable, Identifiable {
    let id: String?
    let name: String?
    let mount: String?
    let mounted: Bool?
    let percent: Double?
    let used: Int64?
    let free: Int64?
    let total: Int64?
    let filesystem: String?
    let source: String?

    var kennung: String { id ?? mount ?? name ?? UUID().uuidString }
    var titel: String { name ?? mount ?? "Datenträger" }
}

struct Messwerte: Decodable {
    struct Speicher: Decodable {
        let percent: Double?
        let used: Int64?
        let total: Int64?
        let available: Int64?
    }
    struct Platten: Decodable {
        let items: [Datentraeger]?
        let root: Datentraeger?
        let data: Datentraeger?
    }
    struct Netz: Decodable {
        let rxRate: Double?
        let txRate: Double?
        let rxBytes: Int64?
        let txBytes: Int64?
    }
    struct Rechner: Decodable {
        let hostname: String?
        let os: String?
        let cpuModel: String?
        let cpuCores: Int?
        let rebootRequired: Bool?
        let rebootPackages: [String]?

        /// Warum der Server neu starten möchte — in Worten statt Paketnamen.
        var neustartGrund: String? {
            guard rebootRequired == true else { return nil }
            var gruende: [String] = []
            var rest: [String] = []
            for paket in rebootPackages ?? [] {
                let grund: String? = switch paket {
                case let p where p.hasPrefix("linux-image") || p == "linux-base": "neuer Linux-Kernel"
                case "libc6": "Systembibliothek (libc)"
                case "dbus", "dbus-broker": "Systemdienst dbus"
                case let p where p.hasPrefix("systemd"): "systemd"
                case let p where p.hasPrefix("gnome") || p.hasPrefix("gdm"): nil // Desktop, auf dem Server ungenutzt
                default: paket
                }
                if let grund, !gruende.contains(grund), !rest.contains(grund) {
                    if grund == paket { rest.append(grund) } else { gruende.append(grund) }
                }
            }
            let alles = gruende + rest
            return alles.isEmpty ? "Systemaktualisierungen werden erst nach einem Neustart aktiv." : "Erst nach einem Neustart aktiv: " + alles.joined(separator: ", ") + "."
        }
    }
    struct Sensor: Decodable, Hashable {
        let label: String?
        let value: Double?
    }
    let ts: Int?
    let cpuPercent: Double?
    /// CPU-Paketleistung in Watt (RAPL).
    let powerWatts: Double?
    let load: [Double]?
    let memory: Speicher?
    let disks: Platten?
    let network: Netz?
    let host: Rechner?
    let temperature: Double?
    let temperatureSensors: [Sensor]?
    let uptime: Double?
}

struct Messverlauf: Decodable {
    struct Punkt: Decodable, Hashable {
        let ts: Int
        let cpu: Double?
        let memory: Double?
        let temperature: Double?
        let rxRate: Double?
        let txRate: Double?
        let diskData: Double?
        let diskRoot: Double?
        let cpuMax: Double?
        let memoryMax: Double?
        let temperatureMax: Double?
        let power: Double?
        let powerMax: Double?

        var zeit: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
    }
    let points: [Punkt]
    let range: String?
    /// Sekunden je Punkt.
    let bucket: Int?
}

/// Wer in einem Abschnitt des Verlaufs gerechnet und Speicher belegt hat.
struct LastFenster: Decodable, Hashable {
    struct Verbraucher: Decodable, Hashable {
        let name: String
        let container: String?
        /// Interner Name, wenn der verständliche davon abweicht.
        let detail: String?
        let cpu: Double?
        let peak: Double?
        let bytes: Double?
    }
    struct Werte: Decodable, Hashable {
        let cpuAvg: Double?
        let cpuMax: Double?
        let memoryAvg: Double?
        let memoryMax: Double?
        let temperatureAvg: Double?
        let temperatureMax: Double?
        let powerAvg: Double?
        let powerMax: Double?
    }
    let minutes: Int?
    let cpu: [Verbraucher]?
    let memory: [Verbraucher]?
    let summary: Werte?
}

// MARK: - Downloads

struct Downloads: Decodable {
    /// Titelseite, zu der ein Download gehört.
    struct Ziel: Decodable, Hashable {
        let source: String?
        let arrId: Int?
    }
    struct Auftrag: Decodable, Hashable {
        let id: String?
        let title: String?
        let subtitle: String?
        let poster: String?
        let target: Ziel?
        let name: String?
        let category: String?
        let status: String?
        let percentage: Double?
        let sizeLeft: String?
        let timeLeft: String?

        /// Woran die Liste einen Download wiedererkennt, wenn davor einer fertig wird.
        var kennung: String { id.flatMap { $0.isEmpty ? nil : $0 } ?? name ?? "" }
    }
    struct Warteschlange: Decodable {
        let count: Int?
        let speed: String?
        let speedKbps: Double?
        let timeLeft: String?
        let sizeLeft: String?
        let paused: Bool?
        let status: String?
        let diskFreeGb: Double?
        let jobs: [Auftrag]?
    }
    /// Fertig geladen, wird noch geprüft, entpackt oder einsortiert.
    struct Verarbeitung: Decodable, Hashable {
        let id: String?
        let title: String?
        let subtitle: String?
        let poster: String?
        let target: Ziel?
        let name: String?
        let phase: String?
        let label: String?
        let progress: Double?

        var kennung: String { id.flatMap { $0.isEmpty ? nil : $0 } ?? name ?? "" }
        /// Wartet auf eine Freigabe, statt von selbst weiterzulaufen.
        var haengt: Bool { phase == "blocked" }
    }
    struct Verlauf: Decodable, Hashable {
        let id: String?
        let title: String?
        let subtitle: String?
        let poster: String?
        let name: String?
        let status: String?
        let category: String?
        let size: String?
        let completed: Int?

        var kennung: String { id.flatMap { $0.isEmpty ? nil : $0 } ?? "\(name ?? "")-\(completed ?? 0)" }
    }
    let available: Bool?
    let configured: Bool?
    let queue: Warteschlange?
    let processing: [Verarbeitung]?
    let history: [Verlauf]?

    var verarbeitet: [Verarbeitung] { processing ?? [] }
    /// Reihenfolge auf der Seite, für weiche Übergänge.
    var aufbau: [String] {
        verarbeitet.map { "v\($0.kennung)" } + (queue?.jobs ?? []).map { "q\($0.kennung)" } + (history ?? []).map { "h\($0.kennung)" }
    }
    var aktiv: Int { (queue?.count ?? 0) + verarbeitet.count }
    /// Bewegt sich gerade etwas? Dann fragt die App jede Sekunde nach.
    var bewegt: Bool { ((queue?.count ?? 0) > 0 && queue?.paused != true) || verarbeitet.contains { !$0.haengt } }
    /// Welche Aufträge gerade unterwegs sind — ändert sich das, ändert sich auch die Wunschliste.
    var kennungen: Set<String> {
        Set((queue?.jobs ?? []).compactMap(\.id) + verarbeitet.map { "\($0.id ?? "")-\($0.phase ?? "")" })
    }
}

// MARK: - Zentrale

struct Ereignis: Decodable, Identifiable, Hashable {
    struct Aktion: Decodable, Hashable {
        let type: String?
        let label: String?
        let operation: String?
        let containerId: String?
    }
    let id: Int
    let severity: String?
    let title: String?
    let detail: String?
    let source: String?
    let state: String?
    let firstSeen: Int?
    let openedAt: Int?
    let lastSeen: Int?
    let occurrences: Int?
    let action: Aktion?

    var offen: Bool { state == "open" }
    var kritisch: Bool { severity == "critical" }
    var zuletzt: Date { Date(timeIntervalSince1970: TimeInterval(lastSeen ?? firstSeen ?? 0)) }
}

struct Ereignisse: Decodable {
    struct Zusammenfassung: Decodable {
        let open: Int?
        let critical: Int?
        let warning: Int?
        let info: Int?
        let acknowledged: Int?
    }
    struct Pruefung: Decodable {
        let lastRun: Double?
        let error: String?
    }
    let events: [Ereignis]
    let summary: Zusammenfassung?
    let engine: Pruefung?
}

struct AutopilotRegel: Decodable, Identifiable, Hashable {
    let id: String
    let name: String?
    let description: String?
    let automatic: Bool?
    let risk: String?
}

struct Autopilot: Decodable {
    let rules: [AutopilotRegel]
}

struct BefehlsPlan: Decodable {
    let kind: String?
    let title: String?
    let detail: String?
    let token: String?
    let confirmLabel: String?
    let view: String?
    let url: String?
}

struct Befehlsliste: Decodable {
    struct Gruppe: Decodable, Hashable {
        struct Eintrag: Decodable, Hashable {
            let befehl: String?
            let wirkung: String?
        }
        let gruppe: String?
        let hinweis: String?
        let eintraege: [Eintrag]?
    }
    let groups: [Gruppe]
}

// MARK: - Medien

struct MedienStufe: Decodable, Hashable {
    let key: String?
    let label: String?
    let detail: String?
    let tone: String?
    let step: Int?
}

struct Suchziel: Decodable, Hashable, Identifiable {
    let id: String
    let label: String?
}

struct MedienWunsch: Decodable, Identifiable, Hashable {
    let requestId: Int?
    let arrId: Int?
    let tmdbId: Int?
    let title: String?
    /// Name in Radarr/Sonarr und Originaltitel — zum Finden, nicht zum Anzeigen.
    let alias: String?
    let originalTitle: String?
    let year: Int?
    let mediaType: String?
    let source: String?
    let requestedBy: String?
    let requestedAt: Int?
    let canRetry: Bool?
    let canSearch: Bool?
    /// Fertig geladen, Radarr/Sonarr wollen den Import von Hand bestätigen.
    let canImport: Bool?
    /// Was der Hub hier selbst reparieren kann.
    let fix: Reparatur?
    let stage: MedienStufe?
    let targets: [Suchziel]?
    let poster: String?
    /// Gesehen-Stand der angemeldeten Person in Jellyfin.
    let jellyfin: JellyfinStand?

    var id: String { "\(source ?? "-")-\(arrId ?? 0)-\(requestId ?? 0)-\(title ?? "")" }
    var titel: String { title ?? "Unbekannt" }
    var namen: [String] { [title, alias, originalTitle].compactMap { $0 } }
    var istSerie: Bool { mediaType == "tv" }
    var ton: String { stage?.tone ?? "neutral" }
    var plakat: URL? { poster.flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil } }
    /// Echte Probleme (fehlgeschlagen, nichts gefunden) — nicht bloßes Warten.
    var problem: Bool { ton == "danger" }
    var inArbeit: Bool { ton == "active" || ton == "info" }
    var fertig: Bool { ton == "success" }
    /// Da, aber noch nicht angefangen — und nicht uralt.
    var neu: Bool {
        guard fertig, jellyfin?.started != true else { return false }
        guard let angefragt = requestedAt else { return true }
        return Date(timeIntervalSince1970: TimeInterval(angefragt)) > .now.addingTimeInterval(-45 * 24 * 3600)
    }
}

/// ntfy-Kanal des Servers, damit das Handy ihn abonnieren kann.
struct HandyKanal: Decodable, Equatable {
    let configured: Bool
    let server: String?
    let topic: String?
}

/// Macht aus „Leuchtfeuer.S03E04.German.DL.1080p.WEB.h264“
/// „Leuchtfeuer“ + „S3 E4“ + „1080p · Deutsch“.
struct ReleaseName: Hashable {
    let titel: String
    let folge: String?
    let jahr: String?
    let merkmale: [String]

    init(_ roh: String) {
        var name = roh
        for endung in [".mkv", ".mp4", ".avi", ".nzb"] where name.lowercased().hasSuffix(endung) {
            name = String(name.dropLast(endung.count))
        }
        let teile = name.split(whereSeparator: { $0 == "." || $0 == " " || $0 == "_" }).map(String.init)
        var titelTeile: [String] = []
        var folge: String?
        var jahr: String?
        for teil in teile {
            if let gefunden = Self.folge(teil) { folge = gefunden; break }
            if !titelTeile.isEmpty, Self.istJahr(teil) { jahr = teil; break }
            titelTeile.append(teil)
        }
        let gross = teile.map { $0.uppercased() }
        var merkmale: [String] = []
        if gross.contains("2160P") || gross.contains("UHD") { merkmale.append("4K") }
        else if gross.contains("1080P") { merkmale.append("1080p") }
        else if gross.contains("720P") { merkmale.append("720p") }
        if gross.contains("GERMAN") { merkmale.append("Deutsch") }
        // Ohne erkennbares Muster bleibt der Name, wie er ist.
        let erkannt = folge != nil || jahr != nil
        titel = erkannt && !titelTeile.isEmpty ? titelTeile.joined(separator: " ") : roh
        self.folge = folge
        self.jahr = jahr
        self.merkmale = erkannt ? merkmale : []
    }

    /// Zweite Zeile: „S3 E4 · 1080p · Deutsch“.
    var zusatz: String {
        ([folge ?? jahr].compactMap { $0 } + merkmale).joined(separator: " · ")
    }

    /// Zum Abgleich mit Wünschen: nur Buchstaben und Ziffern, klein.
    static func schluessel(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func ziffern(_ zeichen: [Character], ab start: inout Int) -> Int? {
        var wert = ""
        while start < zeichen.count, zeichen[start].isASCII, zeichen[start].isNumber {
            wert.append(zeichen[start]); start += 1
        }
        return wert.isEmpty || wert.count > 3 ? nil : Int(wert)
    }

    private static func folge(_ teil: String) -> String? {
        let zeichen = Array(teil.uppercased())
        guard zeichen.first == "S" else { return nil }
        var stelle = 1
        guard let staffel = ziffern(zeichen, ab: &stelle) else { return nil }
        if stelle == zeichen.count { return "Staffel \(staffel)" }
        guard zeichen[stelle] == "E" else { return nil }
        stelle += 1
        guard let episode = ziffern(zeichen, ab: &stelle) else { return nil }
        return "S\(staffel) E\(episode)"
    }

    private static func istJahr(_ teil: String) -> Bool {
        teil.count == 4 && teil.allSatisfy { $0.isASCII && $0.isNumber } && (teil.hasPrefix("19") || teil.hasPrefix("20"))
    }
}

struct MedienUebersicht: Decodable {
    struct Dienst: Decodable {
        let configured: Bool?
        let available: Bool?
        let error: String?
    }
    struct Zusammenfassung: Decodable {
        let total: Int?
        let attention: Int?
        let downloading: Int?
        let available: Int?
    }
    let items: [MedienWunsch]
    let services: [String: Dienst]?
    let summary: Zusammenfassung?
}

struct Fundstueck: Decodable, Identifiable, Hashable {
    let tmdbId: Int
    let mediaType: String?
    let title: String?
    let year: String?
    let overview: String?
    let poster: String?
    let known: Bool?

    var id: String { "\(mediaType ?? "x")-\(tmdbId)" }
    var istSerie: Bool { mediaType == "tv" }
    var posterAdresse: URL? {
        guard let poster, !poster.isEmpty else { return nil }
        if poster.hasPrefix("http") { return URL(string: poster) }
        return URL(string: "https://image.tmdb.org/t/p/w185\(poster)")
    }
}

struct Suchergebnis: Decodable {
    let results: [Fundstueck]
}

struct Staffeln: Decodable {
    struct Staffel: Decodable, Identifiable, Hashable {
        let number: Int
        let name: String?
        let episodes: Int?
        let status: String?
        var id: Int { number }
    }
    let title: String?
    let seasons: [Staffel]
}

struct Release: Decodable, Identifiable, Hashable {
    struct Qualitaet: Decodable, Hashable {
        let resolution: Int?
        let resolutionLabel: String?
        let source: String?
    }
    struct Sprache: Decodable, Hashable {
        let code: String?
        let label: String?
        let flag: String?
    }
    struct Merkmal: Decodable, Hashable {
        let kind: String?
        let label: String?
    }
    let token: String
    let title: String?
    let allowed: Bool?
    let recommended: Bool?
    let fullSeason: Bool?
    let seasonNumber: Int?
    let quality: Qualitaet?
    let languages: [Sprache]?
    let features: [Merkmal]?
    let customFormats: [String]?
    let rejections: [String]?
    let `protocol`: String?
    let seeders: Int?
    let size: Int64?
    let ageHours: Double?
    let indexer: String?
    let customFormatScore: Int?

    var id: String { token }
}

/// Feste Ziele im Navigationsweg der Startseite.
enum StartZiel: Hashable {
    case zentrale
}

struct Reparatur: Decodable, Hashable {
    let operation: String
    let label: String
    let detail: String?

    var symbol: String {
        switch operation {
        case "import": "square.and.arrow.down"
        case "replace": "arrow.triangle.2.circlepath"
        case "search": "magnifyingglass"
        case "approve": "checkmark.circle"
        case "rerequest": "arrow.uturn.backward.circle"
        default: "arrow.clockwise"
        }
    }
}

/// Bericht und Aufgaben des Server-Helfers (`/api/host`).
struct HostUebersicht: Decodable {
    struct Bericht: Decodable {
        struct Updates: Decodable {
            let count: Int?
            let security: Int?
        }
        struct Dienst: Decodable, Hashable {
            let name: String
            let state: String?
        }
        struct Platte: Decodable {
            let total: Int64?
            let used: Int64?
            let free: Int64?
        }
        struct DockerPlatz: Decodable {
            struct Art: Decodable {
                let size: String?
                let reclaimable: String?
            }
            let types: [String: Art]?
        }
        let ts: Int?
        let kernel: String?
        let uptime: Int?
        let rebootRequired: Bool?
        let rebootPackages: [String]?
        let updates: Updates?
        let services: [Dienst]?
        let failedUnits: [String]?
        let dataMounted: Bool?
        let rootDisk: Platte?
        let journal: String?
        let dockerSpace: DockerPlatz?
    }
    struct Auftrag: Decodable {
        let id: String?
        let task: String?
        let arg: String?
        let by: String?
        let started: Int?
        let ts: Int?
        let ok: Bool?
        let output: String?
        let finished: Int?
    }
    struct Aufgabe: Decodable, Identifiable {
        let id: String
        let label: String
        let needsArg: Bool?
    }
    let ready: Bool
    let status: Bericht?
    let running: Auftrag?
    let last: Auftrag?
    let tasks: [Aufgabe]?

    func bezeichnung(_ aufgabe: String?, _ argument: String? = nil) -> String {
        if let argument, !argument.isEmpty, aufgabe?.hasPrefix("restart-") == true { return "\(argument) neu starten" }
        return tasks?.first { $0.id == aufgabe }?.label ?? aufgabe ?? "Aufgabe"
    }
}

struct Releases: Decodable {
    /// Zuletzt gewählte Filter — gelten auf allen Geräten und im Web.
    struct Filter: Decodable {
        let language: String?
        let resolution: String?
        let allowedOnly: Bool?
    }
    let results: [Release]
    /// Treffer anderer Serien/Filme, die der Hub weggelassen hat.
    let hiddenForeign: Int?
    let settings: Filter?
    /// Staffeln, die schon aus Einzelfolgen zusammengestellt werden („serie:staffel“).
    let assembled: [String]?
}

struct QualitaetsUebersicht: Decodable {
    struct Fund: Decodable, Identifiable, Hashable {
        let key: String?
        let title: String?
        let year: Int?
        let mediaType: String?
        let source: String?
        let arrId: Int?
        let needsUpgrade: Bool?
        let missing: Bool?
        let partial: Bool?
        let reasons: [String]?
        let sizeBytes: Int64?
        let targets: [Suchziel]?
        var id: String { key ?? "\(source ?? "")-\(arrId ?? 0)" }
    }
    struct Einstellungen: Decodable {
        let minimumResolution: Int?
        let requireGerman: Bool?
    }
    struct Zusammenfassung: Decodable {
        let total: Int?
        let findings: Int?
        let upgrade: Int?
        let missing: Int?
        let partial: Int?
    }
    let items: [Fund]
    let settings: Einstellungen?
    let summary: Zusammenfassung?
}

// MARK: - Server-Verwaltung

struct Sicherungen: Decodable {
    struct Pruefstand: Decodable, Hashable {
        let status: String?
        let checkedAt: Int?
        let message: String?
    }
    struct Punkt: Decodable, Identifiable, Hashable {
        let id: String
        let name: String?
        let type: String?
        let path: String?
        let size: Int64?
        let ageSeconds: Double?
        let readable: Bool?
        let verification: Pruefstand?
    }
    struct Pruefung: Decodable, Hashable {
        let key: String?
        let label: String?
        let ok: Bool?
    }
    struct Zusammenfassung: Decodable {
        let score: Int?
        let status: String?
        let count: Int?
        let verified: Int?
        let checks: [Pruefung]?
    }
    struct Zeitplan: Decodable {
        let enabled: Bool?
        let intervalHours: Int?
        let retention: Int?
    }
    let points: [Punkt]
    let summary: Zusammenfassung?
    let schedule: Zeitplan?
}

struct Aktualisierungen: Decodable {
    struct Eintrag: Decodable, Identifiable, Hashable {
        let key: String?
        let name: String?
        let image: String?
        let project: String?
        let state: String?
        let available: Bool?
        let managed: Bool?
        let `protected`: Bool?
        let slug: String?
        let checkedAt: Int?
        let error: String?
        /// Compose-Dienste: Update über den Server-Helfer, mit Rückweg.
        let containerName: String?
        let hostUpdate: Bool?
        let auto: Bool?
        /// Warum Watchtower diesen Container nicht aktualisiert, und ob sich das hier ändern lässt.
        let autoReason: String?
        let autoSwitchable: Bool?
        let lastUpdate: LetztesUpdate?
        let watchtowerChange: FremdesUpdate?
        var id: String { key ?? name ?? image ?? UUID().uuidString }
    }
    struct FremdesUpdate: Decodable, Hashable {
        let ts: Int?
        let kept: Bool?
    }
    struct LetztesUpdate: Decodable, Hashable {
        let ts: Int?
        let old: String?
        let new: String?
        let backups: [String]?
    }
    struct Zeitplan: Decodable {
        let enabled: Bool?
        let intervalHours: Int?
        let lastScan: Int?
    }
    struct Zusammenfassung: Decodable {
        let total: Int?
        let available: Int?
        let managed: Int?
        let checked: Int?
    }
    let items: [Eintrag]
    let schedule: Zeitplan?
    let summary: Zusammenfassung?
}

struct Katalog: Decodable {
    struct App: Decodable, Identifiable, Hashable {
        let slug: String
        let name: String?
        let tagline: String?
        let description: String?
        let category: String?
        let icon: String?
        let image: String?
        let defaultPort: Int?
        let docs: String?
        let installed: BeliebigerWert?
        let present: BeliebigerWert?
        var id: String { slug }
        var installiert: Bool { installed != nil }
        var vorhanden: Bool { present != nil }
    }
    let apps: [App]
    let usedPorts: [Int]?
}

/// Antworten der Form {"job": {…}}.
struct AuftragsHuelle: Decodable {
    let job: Auftragsstand?
}

struct Auftragsstand: Decodable {
    let status: String?
    let state: String?
    let message: String?
    let error: String?
    let jobId: String?
    let id: String?

    var kennung: String? { jobId ?? id }
    var fertig: Bool {
        let wert = (status ?? state ?? "").lowercased()
        return ["done", "completed", "success", "succeeded", "failed", "error", "finished"].contains(wert)
    }
    var fehlgeschlagen: Bool {
        let wert = (status ?? state ?? "").lowercased()
        return ["failed", "error"].contains(wert) || error != nil
    }
}

struct Netzwerk: Decodable {
    struct Geraet: Decodable, Identifiable, Hashable {
        let ip: String
        let name: String?
        let host: String?
        let online: Bool?
        let queries: Int?
        let blocked: Int?
        let lastSeen: Int?
        let lastDomain: String?
        var id: String { ip }
        var titel: String { name ?? host ?? ip }
    }
    struct Plattform: Decodable, Identifiable, Hashable {
        let name: String
        let group: String?
        let count: Int?
        let blocked: Int?
        var id: String { name }
    }
    struct Vorfall: Decodable, Identifiable, Hashable {
        let ts: Int?
        let domain: String?
        let device: String?
        let service: String?
        let purpose: String?
        let kind: String?
        let reason: String?
        var id: String { "\(ts ?? 0)-\(domain ?? "")-\(device ?? "")" }
    }
    struct Zusammenfassung: Decodable {
        let devices: Int?
        let online: Int?
        let queries: Int?
        let blocked: Int?
    }
    struct Dienst: Decodable {
        let available: Bool?
        let configured: Bool?
        let error: String?
    }
    let devices: [Geraet]
    let platforms: [Plattform]?
    let timeline: [Vorfall]?
    let summary: Zusammenfassung?
    let adguard: Dienst?
}

struct Landkarte: Decodable {
    struct Knoten: Decodable, Identifiable, Hashable {
        let id: String
        let name: String?
        let category: String?
        let state: String?
        let health: String?
        let image: String?
        let project: String?
    }
    struct Kante: Decodable, Hashable {
        let source: String
        let target: String
        let kind: String?
        let label: String?
    }
    let nodes: [Knoten]
    let edges: [Kante]
}

struct Protokoll: Decodable {
    struct Eintrag: Decodable, Identifiable, Hashable {
        let id: Int
        let ts: Int?
        let username: String?
        let action: String?
        let target: String?
        let detail: String?
    }
    let entries: [Eintrag]
}
