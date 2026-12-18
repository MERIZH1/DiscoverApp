import AppIntents
import CoreSpotlight
import Foundation

/// Kurzbefehle, Siri und Spotlight. Laufen ohne die Oberfläche: Sie fragen
/// den Hub direkt, mit der Anmeldung aus dem Schlüsselbund.
enum HubDirekt {
    static func laden<T: Decodable>(_ pfad: String, als typ: T.Type = T.self) async throws -> T {
        let daten = try await NetzTransport().senden("GET", pfad, body: nil, csrf: nil)
        do {
            return try HubJSON.decoder.decode(T.self, from: daten)
        } catch {
            throw HubFehler.unerwartet
        }
    }

    /// Führt eine Aktion aus. Holt vorher den CSRF-Schlüssel, wie die App.
    static func ausfuehren(_ pfad: String) async throws -> String {
        let start: Bootstrap = try await laden("/api/bootstrap")
        let daten = try await NetzTransport().senden("POST", pfad, body: Data("{}".utf8), csrf: start.csrfToken)
        return (try? HubJSON.decoder.decode(Meldung.self, from: daten))?.message ?? "Erledigt."
    }
}

struct DienstEintrag: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Dienst"
    static let defaultQuery = DienstAbfrage()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

/// In Spotlight auffindbar: „Jellyfin“ suchen, Treffer antippen, Dienst offen.
extension DienstEintrag: IndexedEntity {
    init(_ dienst: Container) {
        self.init(id: dienst.id, name: dienst.titel)
    }

    static func indizieren(_ dienste: [Container]) async {
        let eintraege = dienste.filter { !$0.abgeschaltet }.map(DienstEintrag.init)
        try? await CSSearchableIndex.default().indexAppEntities(eintraege)
    }

    static func vergessen() async {
        try? await CSSearchableIndex.default().deleteAllSearchableItems()
    }
}

struct DienstOeffnen: OpenIntent {
    static let title: LocalizedStringResource = "Dienst öffnen"
    static let description = IntentDescription("Öffnet einen Dienst in Gallien Hub.")

    @Parameter(title: "Dienst")
    var target: DienstEintrag

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "gallienhub://dienst/\(target.id)")!))
    }
}

struct DienstAbfrage: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [DienstEintrag] {
        try await alle().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [DienstEintrag] {
        try await alle()
    }

    private func alle() async throws -> [DienstEintrag] {
        let liste: ContainerListe = try await HubDirekt.laden("/api/containers")
        return liste.containers
            .filter { $0.steuerbar && !$0.abgeschaltet }
            .map(DienstEintrag.init)
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }
}

struct ServerStatusAbfragen: AppIntent {
    static let title: LocalizedStringResource = "Serverstatus"
    static let description = IntentDescription("Sagt, wie es dem Gallienserver gerade geht.")

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let stand: WidgetStand = try await HubDirekt.laden("/api/mobile/widget")
        stand.merken()
        return .result(value: stand.titel, dialog: "\(stand.satz)")
    }
}

struct DienstNeuStarten: AppIntent {
    static let title: LocalizedStringResource = "Dienst neu starten"
    static let description = IntentDescription("Startet einen Dienst auf dem Gallienserver sicher neu.")

    @Parameter(title: "Dienst")
    var dienst: DienstEintrag

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$dienst) neu starten")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = try await HubDirekt.ausfuehren("/api/containers/\(HubAdresse.pfad(dienst.id))/restart")
        return .result(dialog: "\(text)")
    }
}

struct DownloadsPausieren: AppIntent {
    static let title: LocalizedStringResource = "Downloads pausieren"
    static let description = IntentDescription("Hält alle Downloads in SABnzbd an.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = try await HubDirekt.ausfuehren("/api/integrations/sabnzbd/pause")
        return .result(dialog: "\(text)")
    }
}

struct DownloadsFortsetzen: AppIntent {
    static let title: LocalizedStringResource = "Downloads fortsetzen"
    static let description = IntentDescription("Setzt die Downloads in SABnzbd fort.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = try await HubDirekt.ausfuehren("/api/integrations/sabnzbd/resume")
        return .result(dialog: "\(text)")
    }
}

struct ZentraleOeffnen: AppIntent {
    static let title: LocalizedStringResource = "Zentrale öffnen"
    static let description = IntentDescription("Öffnet die offenen Hinweise in Gallien Hub.")

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "gallienhub://zentrale")!))
    }
}

struct GallienKurzbefehle: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ServerStatusAbfragen(),
            phrases: ["Wie geht es dem Server in \(.applicationName)", "Serverstatus in \(.applicationName)"],
            shortTitle: "Serverstatus",
            systemImageName: "server.rack"
        )
        AppShortcut(
            intent: DienstNeuStarten(),
            phrases: ["Starte \(\.$dienst) in \(.applicationName) neu", "Dienst in \(.applicationName) neu starten"],
            shortTitle: "Dienst neu starten",
            systemImageName: "arrow.clockwise"
        )
        AppShortcut(
            intent: DownloadsPausieren(),
            phrases: ["Pausiere die Downloads in \(.applicationName)"],
            shortTitle: "Downloads pausieren",
            systemImageName: "pause.circle"
        )
        AppShortcut(
            intent: DownloadsFortsetzen(),
            phrases: ["Setze die Downloads in \(.applicationName) fort"],
            shortTitle: "Downloads fortsetzen",
            systemImageName: "play.circle"
        )
        AppShortcut(
            intent: ZentraleOeffnen(),
            phrases: ["Öffne die Zentrale in \(.applicationName)"],
            shortTitle: "Zentrale",
            systemImageName: "bell.badge"
        )
    }
}
