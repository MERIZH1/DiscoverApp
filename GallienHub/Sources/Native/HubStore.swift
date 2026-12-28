import Foundation
import Observation
import SwiftUI
import UIKit
import WebKit
import WidgetKit

enum Bereich: Hashable {
    case start, medien, dienste, server, suche
}

enum Anmeldestand: Equatable {
    case pruefe
    case abgemeldet
    case bereit
}

/// Teile der App, die einzeln laden und einzeln scheitern können.
enum Teil: Hashable {
    case container, messwerte, verlauf, downloads, termine, ereignisse, autopilot, medien, qualitaet
    case sicherungen, updates, katalog, netzwerk, landkarte, protokoll
}

/// Kurze Rückmeldung am unteren Rand („Neustart ausgelöst").
struct Hinweis: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let fehler: Bool
}

/// Zentraler Zustand der App. Jede Ansicht liest von hier; jede Aktion
/// läuft hier durch, damit Fehler, Abmeldung und Rückmeldungen überall
/// gleich behandelt werden.
@MainActor
@Observable
final class HubStore {
    let demo: Bool
    private let transport: HubTransport

    var anmeldung: Anmeldestand = .pruefe
    var anmeldeFehler: String?
    var bereich: Bereich = .start
    /// Navigationsweg auf der Startseite. Die Zentrale hängt als fester Wert
    /// darin — `navigationDestination(isPresented:)` blieb nach einer
    /// Bestätigung auf der Startseite manchmal hängen, ein Tipp tat nichts.
    var startPfad = NavigationPath()
    var zentraleOffen: Bool {
        get { !startPfad.isEmpty }
        set { startPfad = newValue ? NavigationPath([StartZiel.zentrale]) : NavigationPath() }
    }
    /// Navigationsweg im Dienste-Bereich — damit Links direkt einen Dienst öffnen.
    var dienstePfad = NavigationPath()
    /// Rückfrage „Server neu starten?“ — hängt an der Wurzel, damit sie von
    /// überall zuverlässig erscheint (Startkarte wie Server-Seite).
    var neustartFragen = false
    /// Beim Öffnen festgehalten — die Messwerte laufen alle 5 s weiter und
    /// sollen die offene Rückfrage nicht umbauen.
    private(set) var neustartText = ""

    enum NeustartPhase { case herunter, hoch }
    /// Gesetzt, solange der Server neu startet — die App zeigt dann eine
    /// Anzeige mit kreisendem Pfeil, bis er wieder antwortet.
    var neustartSeit: Date?
    var neustartPhase = NeustartPhase.herunter
    var neustartVerdeckt = false

    func neustartAusloesen() async {
        guard await aktion("/api/system/reboot", erfolg: "Neustart angefordert.") else { return }
        let seit = Date.now
        neustartSeit = seit
        neustartPhase = .herunter
        neustartVerdeckt = false
        if demo {
            try? await Task.sleep(for: .seconds(6))
            neustartSeit = nil
            zeige("Server ist wieder da.")
            return
        }
        // Fertig erst, wenn er wirklich neu gebootet hat (Laufzeit kürzer als
        // seit der Anforderung) — nicht schon, solange er noch herunterfährt.
        while neustartSeit == seit, Date.now.timeIntervalSince(seit) < 600 {
            try? await Task.sleep(for: .seconds(3))
            guard let daten = try? await anfrage("GET", "/api/metrics/current"),
                  let werte = try? HubJSON.decoder.decode(Messwerte.self, from: daten) else {
                neustartPhase = .hoch
                continue
            }
            if let laufzeit = werte.uptime, laufzeit < Date.now.timeIntervalSince(seit) {
                let dauer = Int(Date.now.timeIntervalSince(seit))
                messwerte = werte
                neustartSeit = nil
                await allesLaden(erzwingen: true)
                zeige("Server ist wieder da – nach \(dauer / 60):\(String(format: "%02d", dauer % 60)) min.")
                return
            }
        }
        if neustartSeit == seit {
            neustartSeit = nil
            zeige("Der Server meldet sich noch nicht zurück.", fehler: true)
        }
    }

    func frageNachNeustart() {
        neustartText = [messwerte?.host?.neustartGrund,
                        "Alle Dienste sind ein bis zwei Minuten nicht erreichbar. Gestoppte Dienste bleiben gestoppt."]
            .compactMap { $0 }.joined(separator: "\n\n")
        neustartFragen = true
    }
    var hinweis: Hinweis?
    var medienAbschnitt = 0
    var ideenOffen = false
    var diensteAbschnitt = 0
    /// Gerade entfernte Dienste. Ihre Seite schließt sich, statt ins Leere zu zeigen.
    var entfernteDienste: Set<String> = []

    var bootstrap: Bootstrap?
    var container: [Container] = []
    var messwerte: Messwerte?
    /// Aufgezeichnete Messwerte je Zeitraum.
    var verlaeufe: [Zeitraum: [Messverlauf.Punkt]] = [:]
    var downloads: Downloads?
    /// Was in Jellyfin gerade läuft.
    var wiedergaben: [Wiedergabe] = []
    /// Angekündigte Folgen und Filme der nächsten Wochen.
    var termine: [Termin] = []
    var ereignisse: Ereignisse?
    var autopilot: [AutopilotRegel] = []
    var medien: MedienUebersicht?
    var qualitaet: QualitaetsUebersicht?
    var zuletzt: [ZuletztGeoeffnet.Eintrag] = []
    var sicherungen: Sicherungen?
    var aktualisierungen: Aktualisierungen?
    var katalog: Katalog?
    var netzwerk: Netzwerk?
    var landkarte: Landkarte?
    var protokoll: [Protokoll.Eintrag] = []
    var befehle: [Befehlsliste.Gruppe] = []
    var seerrKonten: [SeerrKonto] = []
    /// Warum ein Teil gerade nicht zu haben ist — leer, sobald das Laden wieder klappt.
    private(set) var ladeFehler: [Teil: String] = [:]
    /// Gesetzt, solange die App ohne Verbindung den gespeicherten Stand zeigt.
    var offlineStand: Date?
    /// Beim Start war der Server nicht zu erreichen; angemeldet ist man vielleicht noch.
    private(set) var startGescheitert = false
    /// Ein Direktsprung (gallienhub://…), der vor der Anmeldung kam.
    private var offenerLink: URL?
    var handyKanal: HandyKanal?

    var favoriten: Set<String>

    init(demo: Bool) {
        self.demo = demo
        if demo {
            self.transport = DemoTransport()
        } else {
            self.transport = NetzTransport()
        }
        let gemerkt = UserDefaults.standard.stringArray(forKey: "gallienHub.favoriten")
        self.favoriten = Set(gemerkt ?? (demo ? ["jellyfin", "seerr", "navidrome", "paperless"] : []))
    }

    var istAdmin: Bool { bootstrap?.isAdmin ?? bootstrap?.user?.isAdmin ?? false }
    var offeneEreignisse: [Ereignis] { (ereignisse?.events ?? []).filter(\.offen) }
    var laufend: Int { container.filter(\.laeuft).count }
    /// Ohne absichtlich gestoppte Dienste — die zählen nirgends mit.
    var aktiveDienste: [Container] { container.filter { !$0.abgeschaltet } }
    var gestoerteDienste: [Container] { container.filter(\.gestoert) }
    /// Nur Warnungen und Kritisches — Infos zählen nicht als „braucht dich“.
    var warnungen: [Ereignis] { offeneEreignisse.filter { $0.severity != "info" } }

    /// Bis zu welchem Öffnungszeitpunkt (Serveruhr) die Zentrale angesehen wurde.
    /// Glocke und Start-Abzeichen leuchten nur für Neues danach.
    var zentraleGesehenBis = UserDefaults.standard.integer(forKey: "gallienHub.zentraleGesehenBis")
    var ungesehen: [Ereignis] {
        warnungen.filter { ($0.openedAt ?? $0.firstSeen ?? 0) > zentraleGesehenBis }
    }

    func zentraleGesehen() {
        let neuestes = warnungen.compactMap { $0.openedAt ?? $0.firstSeen }.max() ?? 0
        guard neuestes > zentraleGesehenBis else { return }
        zentraleGesehenBis = neuestes
        UserDefaults.standard.set(neuestes, forKey: "gallienHub.zentraleGesehenBis")
    }
    var wuensche: [MedienWunsch] { medien?.items ?? [] }
    var medienProbleme: Int { wuensche.filter(\.problem).count }

    /// Passender Wunsch zu einem Download-Namen, für Plakat und Titel.
    func wunsch(zuRelease name: String) -> MedienWunsch? {
        let schluessel = ReleaseName.schluessel(ReleaseName(name).titel)
        guard !schluessel.isEmpty else { return nil }
        return wuensche.first { $0.namen.contains { ReleaseName.schluessel($0) == schluessel } }
    }

    /// Was ein Wunsch in dieser Sekunde macht: „Lädt · 42 %“, „Wird entpackt · 80 %“.
    func live(_ wunsch: MedienWunsch) -> (text: String, anteil: Double?)? {
        func passt(_ ziel: Downloads.Ziel?) -> Bool {
            ziel?.arrId != nil && ziel?.arrId == wunsch.arrId && ziel?.source == wunsch.source
        }
        if let auftrag = downloads?.queue?.jobs?.first(where: { passt($0.target) }) {
            let wort = downloads?.queue?.paused == true ? "Pausiert" : DownloadListe.status(auftrag.status)
            guard let prozent = auftrag.percentage, prozent > 0 else { return (wort, nil) }
            return ("\(wort) · \(Int(prozent)) %", prozent / 100)
        }
        if let arbeit = downloads?.verarbeitet.first(where: { passt($0.target) }) {
            let wort = arbeit.label ?? "Wird verarbeitet"
            guard let prozent = arbeit.progress else { return (wort, nil) }
            return ("\(wort) · \(Int(prozent)) %", prozent / 100)
        }
        return nil
    }

    // MARK: - Grundlagen

    private func anfrage(_ methode: String, _ pfad: String, _ body: [String: Any]? = nil) async throws -> Data {
        do {
            let daten = body.flatMap(HubJSON.daten)
            return try await transport.senden(methode, pfad, body: daten, csrf: bootstrap?.csrfToken)
        } catch HubFehler.abgemeldet {
            if anmeldung == .bereit { anmeldung = .abgemeldet }
            throw HubFehler.abgemeldet
        }
    }

    func laden<T: Decodable>(_ pfad: String, als typ: T.Type = T.self) async throws -> T {
        let daten: Data
        do {
            daten = try await anfrage("GET", pfad)
            if !demo {
                Zwischenspeicher.merken(daten, fuer: pfad)
                if offlineStand != nil { offlineStand = nil }
            }
        } catch HubFehler.offline where !demo {
            // Ohne Netz: der letzte Stand statt leerer Seiten.
            guard let alt = Zwischenspeicher.lesen(pfad) else { throw HubFehler.offline }
            offlineStand = min(offlineStand ?? alt.zeit, alt.zeit)
            daten = alt.daten
        }
        do {
            return try HubJSON.decoder.decode(T.self, from: daten)
        } catch {
            throw HubFehler.unerwartet
        }
    }

    /// Wie `laden`, aber ohne Zwischenspeicher — für Geheimes und Stände, die sofort veralten.
    func frisch<T: Decodable>(_ pfad: String, als typ: T.Type = T.self) async throws -> T {
        let daten = try await anfrage("GET", pfad)
        do {
            return try HubJSON.decoder.decode(T.self, from: daten)
        } catch {
            throw HubFehler.unerwartet
        }
    }

    /// Führt eine Aktion aus und zeigt die Rückmeldung des Servers.
    @discardableResult
    func aktion(_ pfad: String, methode: String = "POST", body: [String: Any]? = nil, erfolg: String? = nil) async -> Bool {
        do {
            let daten = try await anfrage(methode, pfad, body ?? [:])
            let meldung = try? HubJSON.decoder.decode(Meldung.self, from: daten)
            zeige(meldung?.message ?? erfolg ?? "Erledigt.")
            return true
        } catch {
            melde(error)
            return false
        }
    }

    /// Wie `aktion`, liefert aber die vollständige Antwort zurück.
    func senden<T: Decodable>(_ pfad: String, methode: String = "POST", body: [String: Any]? = nil, als typ: T.Type = T.self) async throws -> T {
        let daten = try await anfrage(methode, pfad, body ?? [:])
        do {
            return try HubJSON.decoder.decode(T.self, from: daten)
        } catch {
            throw HubFehler.unerwartet
        }
    }

    // MARK: - Dateien

    /// Seite unter „Dateien“, die gleich aufgehen soll ("" = Übersicht).
    var dateienZiel: String?

    private func mitAnmeldung<T>(_ arbeit: () async throws -> T) async throws -> T {
        do {
            return try await arbeit()
        } catch HubFehler.abgemeldet {
            if anmeldung == .bereit { anmeldung = .abgemeldet }
            throw HubFehler.abgemeldet
        }
    }

    func rohdaten(_ pfad: String) async throws -> Data {
        try await anfrage("GET", pfad)
    }

    func herunterladen(_ pfad: String, als name: String, melden: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await mitAnmeldung { try await transport.herunterladen(pfad, als: name, melden: melden) }
    }

    /// Schickt ein Stück einer Datei.
    func stueck<T: Decodable>(_ pfad: String, _ daten: Data, als typ: T.Type = T.self) async throws -> T {
        let antwort = try await mitAnmeldung {
            try await transport.senden("PUT", pfad, body: daten, typ: "application/octet-stream", csrf: bootstrap?.csrfToken)
        }
        do {
            return try HubJSON.decoder.decode(T.self, from: antwort)
        } catch {
            throw HubFehler.unerwartet
        }
    }

    /// Zeigt einen Fehler — außer die Anfrage wurde nur abgelöst.
    func melde(_ fehler: Error) {
        guard !fehler.istAbbruch else { return }
        zeige(fehler.localizedDescription, fehler: true)
    }

    func zeige(_ text: String, fehler: Bool = false) {
        withAnimation(.snappy) { hinweis = Hinweis(text: text, fehler: fehler) }
    }

    /// Lädt einen Teil im Hintergrund. Scheitert das, merkt sich `ladeFehler` den Grund.
    private func hole<T: Decodable>(_ teil: Teil, _ pfad: String, als typ: T.Type = T.self) async -> T? {
        do {
            let wert: T = try await laden(pfad)
            if ladeFehler[teil] != nil { ladeFehler[teil] = nil }
            return wert
        } catch {
            if !error.istAbbruch { ladeFehler[teil] = error.localizedDescription }
            return nil
        }
    }

    // MARK: - Anmeldung

    func starte() async {
        if demo {
            bootstrap = try? await laden("/api/bootstrap")
            anmeldung = .bereit
            // Gleich zum Ziel springen, nicht erst nach dem Laden — sonst
            // erwischt ein langsamer Simulator-Start noch die Startseite.
            vorfuehren(UserDefaults.standard.string(forKey: "screen"))
            await allesLaden()
            await ladeSeerrKonten()
            vorfuehren(UserDefaults.standard.string(forKey: "screen"))
            return
        }
        startGescheitert = false
        do {
            bootstrap = try await laden("/api/bootstrap")
            anmeldeFehler = nil
            anmeldung = .bereit
            if let link = offenerLink {
                offenerLink = nil
                oeffne(link: link)
            }
            await allesLaden()
            if istAdmin {
                await ladeSeerrKonten()
                await ladeHandyKanal()
            }
        } catch HubFehler.abgemeldet {
            anmeldung = .abgemeldet
        } catch {
            // Server nicht erreichbar: lieber die Anmeldung zeigen als
            // eine leere App. Die Meldung erklärt, woran es liegt.
            anmeldeFehler = error.localizedDescription
            startGescheitert = true
            anmeldung = .abgemeldet
        }
    }

    /// Noch einmal starten, wenn der Server vorhin nicht zu erreichen war.
    func nochmalStarten() async {
        guard startGescheitert, anmeldung == .abgemeldet else { return }
        anmeldeFehler = nil
        anmeldung = .pruefe
        await starte()
    }

    func anmeldenMitCode(_ code: String) async {
        guard let url = HubAdresse.austausch(code) else { return }
        anmeldeFehler = nil
        do {
            var anfrage = URLRequest(url: url)
            anfrage.setValue("text/html", forHTTPHeaderField: "Accept")
            let (_, antwort) = try await NetzTransport.sitzung.data(for: anfrage)
            if let http = antwort as? HTTPURLResponse, http.statusCode >= 400 {
                anmeldeFehler = "Das Anmeldeticket war ungültig oder abgelaufen. Bitte noch einmal versuchen."
                return
            }
            NetzTransport.merkeSitzung(sofort: true)
            anmeldung = .pruefe
            await starte()
        } catch {
            anmeldeFehler = HubFehler.offline.localizedDescription
        }
    }

    func abmelden() async {
        if !demo {
            _ = try? await anfrage("POST", "/auth/logout")
            NetzTransport.vergiss()
            Zwischenspeicher.leeren()
            await Spotlight.vergessen()
            // Auch Jellyfin, Seerr und Co. im Browser der App.
            await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            DownloadAnzeige.beendeAlle()
            WidgetCenter.shared.reloadAllTimelines()
        }
        vergissDaten()
        anmeldung = .abgemeldet
    }

    /// Wer sich danach anmeldet, soll nichts von der Person davor sehen.
    private func vergissDaten() {
        bootstrap = nil
        container = []
        messwerte = nil
        verlaeufe = [:]
        downloads = nil
        wiedergaben = []
        termine = []
        ereignisse = nil
        autopilot = []
        medien = nil
        qualitaet = nil
        zuletzt = []
        sicherungen = nil
        aktualisierungen = nil
        katalog = nil
        netzwerk = nil
        landkarte = nil
        protokoll = []
        befehle = []
        seerrKonten = []
        handyKanal = nil
        pc = nil
        ladeFehler = [:]
        offlineStand = nil
        spotlightAktuell = false
        zuletztGeladen = .distantPast
        bereich = .start
        startPfad = NavigationPath()
        dienstePfad = NavigationPath()
        offenerDienst = nil
        ideenOffen = false
    }

    // MARK: - Laden

    @ObservationIgnored private var ladeAuftrag: Task<Void, Never>?
    @ObservationIgnored private var zuletztGeladen = Date.distantPast

    /// Lädt alles Wichtige. Läuft schon ein Durchgang (App-Start und
    /// Vordergrund kommen oft gleichzeitig), wartet der zweite Aufruf darauf,
    /// statt jeden Datenpunkt doppelt abzufragen.
    func allesLaden(erzwingen: Bool = false) async {
        if let laufend = ladeAuftrag {
            await laufend.value
            return
        }
        guard erzwingen || Date.now.timeIntervalSince(zuletztGeladen) > 3 else { return }
        let auftrag = Task { await allesLadenJetzt() }
        ladeAuftrag = auftrag
        await auftrag.value
        ladeAuftrag = nil
        zuletztGeladen = .now
    }

    private func allesLadenJetzt() async {
        async let a: Void = ladeContainer()
        async let b: Void = ladeMesswerte()
        async let c: Void = ladeDownloads()
        async let d: Void = ladeEreignisse()
        async let e: Void = ladeMedien()
        async let f: Void = ladeZuletzt()
        async let g: Void = ladeWiedergaben()
        async let h: Void = ladeTermine()
        async let i: Void = ladePC()
        // Nach einer Offline-Phase auch die Sitzungsdaten (CSRF) erneuern.
        if offlineStand != nil, !demo, let frisch: Bootstrap = try? await laden("/api/bootstrap") {
            bootstrap = frisch
        }
        _ = await (a, b, c, d, e, f, g, h, i)
        await aktualisiereWidget()
        await sendeAbsturzberichte()
    }

    /// Schickt wartende MetricKit-Berichte an den Hub.
    func sendeAbsturzberichte() async {
        guard !demo, offlineStand == nil else { return }
        for datei in Absturzberichte.offene().prefix(10) {
            guard let daten = try? Data(contentsOf: datei) else { continue }
            do {
                _ = try await transport.senden("POST", "/api/mobile/diagnostics", body: daten, csrf: bootstrap?.csrfToken)
                try? FileManager.default.removeItem(at: datei)
            } catch HubFehler.server(_) {
                // Abgelehnt (etwa unlesbar): nicht ewig mitschleppen.
                try? FileManager.default.removeItem(at: datei)
            } catch {
                return
            }
        }
    }

    /// Gibt Widget und Sperrbildschirm den frischen Stand.
    func aktualisiereWidget() async {
        guard !demo, offlineStand == nil,
              let stand: WidgetStand = try? await laden("/api/mobile/widget") else { return }
        stand.merken()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func ladeHandyKanal() async {
        guard let kanal: HandyKanal = try? await laden("/api/notify/phone") else { return }
        handyKanal = kanal
        // Hat der Server einen ntfy-Kanal, kommen Warnungen von dort — die
        // App muss sie dann nicht noch einmal selbst melden.
        if handyKanal?.configured == true, UserDefaults.standard.object(forKey: HubNotificationCoordinator.ueberNtfyKey) == nil {
            UserDefaults.standard.set(true, forKey: HubNotificationCoordinator.ueberNtfyKey)
        }
    }

    // MARK: - Direktsprünge (gallienhub://…)

    /// Aus Mitteilungen, Widgets und Kurzbefehlen: gallienhub://zentrale,
    /// gallienhub://downloads, gallienhub://dienste …
    func oeffne(link: URL) {
        guard link.scheme == "gallienhub", let ziel = link.host?.lowercased(), ziel != "auth" else { return }
        guard anmeldung == .bereit else {
            offenerLink = link
            return
        }
        // Ein offener Dienst oder das Ideen-Blatt läge sonst über dem Ziel.
        offenerDienst = nil
        ideenOffen = false
        if ziel == "zentrale" {
            bereich = .start
            zentraleOffen = true
        } else if ziel == "dienst" {
            // gallienhub://dienst/<id oder name> — aus Spotlight und Siri.
            zentraleOffen = false
            bereich = .dienste
            diensteAbschnitt = 0
            let kennung = link.pathComponents.dropFirst().first ?? ""
            if let dienst = container.first(where: { $0.id == kennung || $0.name == kennung }) {
                dienstePfad = NavigationPath([dienst])
            } else {
                // Kaltstart aus Spotlight: Liste ist noch nicht da.
                wartenderDienst = kennung
            }
        } else {
            zentraleOffen = false
            vorfuehren(ziel == "start" ? "" : ziel)
            if ziel == "start" { bereich = .start }
        }
    }

    @ObservationIgnored private var spotlightAktuell = false
    @ObservationIgnored private var wartenderDienst: String?

    func ladeContainer() async {
        if let liste: ContainerListe = await hole(.container, "/api/containers") {
            container = liste.containers
            if let kennung = wartenderDienst,
               let dienst = liste.containers.first(where: { $0.id == kennung || $0.name == kennung }) {
                wartenderDienst = nil
                dienstePfad = NavigationPath([dienst])
            }
            if !demo, !spotlightAktuell {
                spotlightAktuell = true
                let dienste = liste.containers
                Task { await Spotlight.indizieren(dienste) }
            }
        }
    }

    func ladeMesswerte() async {
        if let werte: Messwerte = await hole(.messwerte, "/api/metrics/current") {
            messwerte = werte
        }
    }

    func ladeVerlauf(_ zeitraum: Zeitraum) async {
        if let werte: Messverlauf = await hole(.verlauf, "/api/metrics/history?range=\(zeitraum.rawValue)") {
            verlaeufe[zeitraum] = werte.points
        }
    }

    func ladeDownloads() async {
        if let werte: Downloads = await hole(.downloads, "/api/integrations/sabnzbd") {
            uebernehmen(werte)
        }
    }

    private func uebernehmen(_ werte: Downloads) {
        let vorher = downloads?.kennungen
        downloads = werte
        if !demo { DownloadAnzeige.aktualisiere(werte) }
        // Etwas kam dazu oder ist einen Schritt weiter: Wunschliste nachziehen.
        if let vorher, vorher != werte.kennungen { Task { await ladeMedien(neu: true) } }
    }

    /// Hält die Downloads aktuell, solange die App offen ist: jede Sekunde,
    /// wenn man sie gerade sieht und etwas läuft, sonst gemächlich.
    func verfolgeDownloads() async {
        while !Task.isCancelled {
            let sichtbar = bereich == .start || bereich == .medien
            let pause: Double = sichtbar ? (downloads?.bewegt == true ? 1 : 3) : 10
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled, !demo, anmeldung == .bereit else { continue }
            if let werte: Downloads = try? await frisch("/api/integrations/sabnzbd") { uebernehmen(werte) }
        }
    }

    // MARK: - PC

    var pc: PCStand?

    func ladePC() async {
        guard istAdmin else { return }
        if let stand: PCStand = try? await frisch("/api/pc") { pc = stand }
    }

    /// Weckt den PC und bleibt dran, bis er antwortet.
    func pcStarten() async {
        guard await aktion("/api/pc/wake") else { return }
        for _ in 0..<60 {
            await ladePC()
            if pc?.online == true {
                zeige("\(pc?.name ?? "PC") ist an.")
                return
            }
            try? await Task.sleep(for: .seconds(3))
            if Task.isCancelled { return }
        }
        zeige("\(pc?.name ?? "PC") hat nicht geantwortet.", fehler: true)
    }

    /// Ohne Zwischenspeicher: Eine alte „läuft gerade“-Liste wäre falsch.
    func ladeWiedergaben() async {
        do {
            let werte: Wiedergaben = try await frisch("/api/media/now-playing")
            wiedergaben = werte.sessions ?? []
        } catch HubFehler.offline {
            wiedergaben = []
        } catch {}
    }

    func ladeTermine() async {
        if let werte: Kalender = await hole(.termine, "/api/media/calendar?days=30") {
            termine = werte.items
        }
    }

    func ladeEreignisse() async {
        if let werte: Ereignisse = await hole(.ereignisse, "/api/control/events") {
            ereignisse = werte
            if !demo, offlineStand == nil {
                HubNotificationCoordinator.shared.abgleichen(offen: Set(warnungen.map { "\($0.id)-\($0.openedAt ?? $0.firstSeen ?? 0)" }))
            }
        }
    }

    func ladeAutopilot() async {
        if let werte: Autopilot = await hole(.autopilot, "/api/control/autopilot") {
            autopilot = werte.rules
        }
    }

    func ladeBefehle() async {
        guard befehle.isEmpty else { return }
        if let werte: Befehlsliste = try? await laden("/api/control/commands") {
            befehle = werte.groups
        }
    }

    func ladeMedien(neu: Bool = false) async {
        if let werte: MedienUebersicht = await hole(.medien, "/api/media/pipeline\(neu ? "?force=1" : "")") {
            medien = werte
        }
    }

    func ladeQualitaet(neu: Bool = false) async {
        if let werte: QualitaetsUebersicht = await hole(.qualitaet, "/api/media/quality\(neu ? "?force=1" : "")") {
            qualitaet = werte
        }
    }

    func ladeZuletzt() async {
        if let werte: ZuletztGeoeffnet = try? await laden("/api/recent") {
            zuletzt = werte.entries
        }
    }

    func ladeSicherungen() async {
        if let werte: Sicherungen = await hole(.sicherungen, "/api/resilience") {
            sicherungen = werte
        }
    }

    func ladeAktualisierungen() async {
        if let werte: Aktualisierungen = await hole(.updates, "/api/updates") {
            aktualisierungen = werte
        }
    }

    func ladeKatalog() async {
        if let werte: Katalog = await hole(.katalog, "/api/catalog") {
            katalog = werte
        }
    }

    func ladeNetzwerk() async {
        if let werte: Netzwerk = await hole(.netzwerk, "/api/network") {
            netzwerk = werte
        }
    }

    func ladeLandkarte() async {
        if let werte: Landkarte = await hole(.landkarte, "/api/topology") {
            landkarte = werte
        }
    }

    func ladeSeerrKonten() async {
        if let werte: SeerrKonten = try? await laden("/api/seerr/accounts") {
            seerrKonten = werte.accounts
        }
    }

    func ladeProtokoll() async {
        if let werte: Protokoll = await hole(.protokoll, "/api/audit") {
            protokoll = werte.entries
        }
    }

    // MARK: - Zentrale

    func vorschau(_ befehl: String) async -> BefehlsPlan? {
        do {
            return try await senden("/api/control/command/preview", body: ["command": befehl])
        } catch {
            melde(error)
            return nil
        }
    }

    func vorbereiten(_ ereignis: Ereignis) async -> BefehlsPlan? {
        do {
            return try await senden("/api/control/events/\(ereignis.id)/prepare")
        } catch {
            melde(error)
            return nil
        }
    }

    func ausfuehren(_ plan: BefehlsPlan) async {
        guard let token = plan.token else { return }
        if await aktion("/api/control/command/execute", body: ["token": token]) {
            await ladeEreignisse()
            await ladeContainer()
            nachpruefen()
        }
    }

    /// Nach einer Reparatur prüft der Hub selbst nach ein paar Sekunden neu —
    /// so lange bleibt eine erledigte Meldung sonst stehen.
    func nachpruefen() {
        Task { [weak self] in
            for pause in [5, 12, 30] {
                try? await Task.sleep(for: .seconds(pause))
                await self?.ladeEreignisse()
                await self?.ladeMedien(neu: true)
            }
        }
    }

    func erledigt(_ ereignis: Ereignis) async {
        if await aktion("/api/control/events/\(ereignis.id)/acknowledge", erfolg: "Als gesehen markiert.") {
            await ladeEreignisse()
        }
    }

    /// Springt zu einer Ansicht, die der Server mit ihrem Web-Namen nennt.
    func oeffne(ansicht: String?) {
        switch ansicht ?? "" {
        case "media": bereich = .medien; medienAbschnitt = 0
        case "operations": bereich = .medien; medienAbschnitt = 1
        case "quality": bereich = .medien; medienAbschnitt = 2
        case "services": bereich = .dienste; diensteAbschnitt = 0
        case "catalog": bereich = .dienste; diensteAbschnitt = 1
        case "updates": bereich = .dienste; diensteAbschnitt = 2
        case "hardware", "network", "resilience", "topology", "activity": bereich = .server
        case "control": bereich = .start; zentraleOffen = true
        default: bereich = .start
        }
    }

    /// Für Screenshots: `-screen medien` öffnet direkt den passenden Bereich.
    func vorfuehren(_ bildschirm: String?) {
        switch bildschirm ?? "" {
        case "medien": bereich = .medien; medienAbschnitt = 0
        case "downloads": bereich = .medien; medienAbschnitt = 1
        case "qualitaet": bereich = .medien; medienAbschnitt = 2
        case "dienste": bereich = .dienste; diensteAbschnitt = 0
        case "appstore": bereich = .dienste; diensteAbschnitt = 1
        case "updates": bereich = .dienste; diensteAbschnitt = 2
        case "server": bereich = .server
        case "suche": bereich = .suche
        case "dateien": bereich = .server; dateienZiel = ""
        case "ordner": bereich = .server; dateienZiel = DateiWeg.eigene
        case "papierkorb": bereich = .server; dateienZiel = DateiWeg.papierkorb
        case "zentrale": zentraleOffen = true
        case "ideen": bereich = .start; ideenOffen = true
        // Nur zum Vorführen — ein Link von außen darf das nicht auslösen.
        case "titel" where demo: bereich = .start; startPfad = NavigationPath([TitelZiel(quelle: "sonarr", arrId: 7, titel: "Leuchtfeuer")])
        case "neustart" where demo: neustartSeit = .now.addingTimeInterval(-47); neustartPhase = .hoch
        case "anmeldung" where demo: anmeldung = .abgemeldet
        default: break
        }
    }

    // MARK: - Dienste öffnen

    private struct AppSprung: Decodable { let url: String? }

    /// Öffnet einen Titel oder eine Folge in der Jellyfin-App. Swiftfin kennt
    /// Links auf Titel. Der offiziellen App sagt der Server, was sie zeigen
    /// soll, sobald sie sich meldet. Ohne App: im Browser des Hubs.
    func oeffneInJellyfin(_ stand: JellyfinStand, titel: String) async {
        guard let item = stand.id else { return }
        let app = JellyfinApp.gewaehlt
        if !demo, app != .hub {
            do {
                let sprung: AppSprung = try await senden("/api/media/jellyfin/show", body: ["item": item, "app": app.rawValue])
                if let url = sprung.url.flatMap({ URL(string: $0) }), await UIApplication.shared.open(url) { return }
            } catch {
                melde(error)
                return
            }
        }
        if container.isEmpty { await ladeContainer() }
        let kandidaten = container.filter { ($0.name ?? "").lowercased().contains("jellyfin") }
        guard let dienst = kandidaten.first(where: { $0.name?.lowercased() == "jellyfin" }) ?? kandidaten.first else {
            zeige("Jellyfin wurde unter den Diensten nicht gefunden.", fehler: true)
            return
        }
        do {
            let zugang: DienstZugang = try await senden("/api/open/\(HubAdresse.pfad(dienst.id))/session", body: ["item": item])
            guard let ziel = zugang.ziel(basis: NetzTransport.aktuelleBasis) else { return }
            offenerDienst = OffenerDienst(titel: titel, url: ziel, zugang: zugang)
        } catch {
            melde(error)
        }
    }

    private struct OeffnenTicket: Decodable { let path: String? }

    /// Der Dienst, der gerade im Browser der App offen ist.
    var offenerDienst: OffenerDienst?

    /// Öffnet einen Dienst im Browser der App. Der Hub gibt die Anmeldung
    /// mit (Jellyfin, Seerr) oder ein Einmal-Ticket für alle anderen. Weil
    /// die App einen eigenen, dauerhaften Speicher hat, bleibt man dort
    /// angemeldet — auch wenn Safari privat surft.
    func oeffne(_ dienst: Container, mit oeffner: OpenURLAction, als konto: SeerrKonto? = nil) async {
        let wunsch: [String: Any] = konto.map { ["als": $0.id] } ?? [:]
        if !demo,
           let zugang: DienstZugang = try? await senden("/api/open/\(HubAdresse.pfad(dienst.id))/session", body: wunsch),
           let ziel = zugang.ziel(basis: NetzTransport.aktuelleBasis) {
            offenerDienst = OffenerDienst(titel: dienst.titel, url: ziel, zugang: zugang)
            try? await Task.sleep(for: .seconds(2))
            await ladeZuletzt()
            return
        }
        // Älterer Hub ohne Sitzungs-Schnittstelle: wie bisher über Safari.
        if !demo,
           let ticket: OeffnenTicket = try? await senden("/api/open/\(HubAdresse.pfad(dienst.id))/ticket", body: wunsch),
           let pfad = ticket.path,
           let url = URL(string: pfad, relativeTo: NetzTransport.aktuelleBasis)?.absoluteURL {
            oeffner(url)
            try? await Task.sleep(for: .seconds(2))
            await ladeZuletzt()
            return
        }
        if let url = dienst.startAdresse() { oeffner(url) }
    }

    // MARK: - Container-Aktionen

    /// Laufende Arbeit an Diensten: Container-ID → „Startet neu …“.
    var dienstArbeit: [String: String] = [:]

    /// Startet, stoppt oder startet neu — und meldet sich erst, wenn Docker
    /// den neuen Zustand bestätigt (inklusive Gesundheitscheck).
    func steuere(_ dienst: Container, _ aktion: String) async {
        guard dienstArbeit[dienst.id] == nil else { return }
        dienstArbeit[dienst.id] = switch aktion {
        case "restart": "Startet neu …"
        case "stop": "Stoppt …"
        default: "Startet …"
        }
        defer { dienstArbeit[dienst.id] = nil }
        do {
            _ = try await anfrage("POST", "/api/containers/\(HubAdresse.pfad(dienst.id))/\(aktion)", [:])
        } catch {
            melde(error)
            return
        }
        let stoppen = aktion == "stop"
        for runde in 0..<40 {
            if runde > 0 { try? await Task.sleep(for: .seconds(1.5)) }
            await ladeContainer()
            guard let jetzt = self.dienst(id: dienst.id, name: dienst.name) else { continue }
            if stoppen, !jetzt.laeuft {
                zeige("\(dienst.titel) ist gestoppt.")
                return
            }
            if !stoppen, jetzt.laeuft, jetzt.health != "starting" {
                if jetzt.ungesund {
                    zeige("\(dienst.titel) läuft, meldet aber Probleme.", fehler: true)
                } else {
                    zeige(aktion == "restart" ? "\(dienst.titel) läuft wieder." : "\(dienst.titel) läuft.")
                }
                return
            }
            if !stoppen, jetzt.health == "starting" { dienstArbeit[dienst.id] = "Wird gesund …" }
        }
        zeige("\(dienst.titel) braucht länger als gedacht.", fehler: true)
    }

    /// Laufende Updates: Slug → letzte Meldung des Servers.
    var updateArbeit: [String: String] = [:]

    /// Wendet ein Update an und verfolgt den Auftrag bis zum Ende.
    func aktualisiere(slug: String, name: String) async {
        guard updateArbeit[slug] == nil else { return }
        updateArbeit[slug] = "Update startet …"
        defer { updateArbeit[slug] = nil }
        do {
            let start: AuftragsHuelle = try await senden("/api/updates/\(HubAdresse.pfad(slug))/apply")
            if let job = try await verfolge(start, unter: "/api/updates/operations/", stand: { updateArbeit[slug] = $0 }) {
                zeige(job.fehlgeschlagen ? (job.error ?? "Update von \(name) fehlgeschlagen.") : "\(name) ist aktualisiert.",
                      fehler: job.fehlgeschlagen)
            }
        } catch {
            melde(error)
        }
        await ladeAktualisierungen()
        await ladeContainer()
    }

    /// Fragt einen Auftrag ab, bis er fertig ist. Ein Aussetzer der Verbindung bricht nichts ab.
    /// `laeuftHeisstFertig`: Bei Installationen meint „running“ den Dienst, nicht den Auftrag.
    private func verfolge(_ start: AuftragsHuelle, unter pfad: String, laeuftHeisstFertig: Bool = false,
                          stand: (String) -> Void) async throws -> Auftragsstand? {
        guard let kennung = start.job?.kennung else { throw HubFehler.unerwartet }
        let ende = ContinuousClock.now + Duration.seconds(1_800)
        while ContinuousClock.now < ende {
            try await Task.sleep(for: .seconds(2))
            let huelle: AuftragsHuelle
            do {
                huelle = try await frisch(pfad + HubAdresse.pfad(kennung))
            } catch HubFehler.offline {
                continue
            } catch HubFehler.keineAntwort {
                continue
            }
            guard let job = huelle.job else { continue }
            if let text = job.message, !text.isEmpty { stand(text) }
            if job.fertig || (laeuftHeisstFertig && job.status == "running") { return job }
        }
        zeige("Das dauert länger als gedacht. Schau später noch einmal nach.", fehler: true)
        return nil
    }

    /// Läuft gerade eine Suche nach neuen Images? Dann steht hier, wie weit sie ist.
    private(set) var updateSuche: String?

    func sucheAktualisierungen() async {
        guard updateSuche == nil else { return }
        updateSuche = "Suche startet …"
        defer { updateSuche = nil }
        do {
            let start: AuftragsHuelle = try await senden("/api/updates/scan")
            if let job = try await verfolge(start, unter: "/api/updates/operations/", stand: { updateSuche = $0 }), job.fehlgeschlagen {
                zeige(job.error ?? "Die Suche nach Updates ist fehlgeschlagen.", fehler: true)
            }
        } catch {
            melde(error)
        }
        await ladeAktualisierungen()
    }

    /// Laufende Installationen aus dem App-Store: Slug → letzte Meldung.
    private(set) var installationen: [String: String] = [:]

    private struct Vorpruefung: Decodable { let ok: Bool?; let message: String? }

    func installiere(_ app: Katalog.App, port: Int) async {
        guard installationen[app.slug] == nil else { return }
        installationen[app.slug] = "Wird geprüft …"
        defer { installationen[app.slug] = nil }
        let pfad = "/api/catalog/\(HubAdresse.pfad(app.slug))"
        do {
            let pruefung: Vorpruefung = try await senden(pfad + "/preflight", body: ["port": port])
            guard pruefung.ok != false else {
                zeige(pruefung.message ?? "Dieser Port ist nicht frei.", fehler: true)
                return
            }
            installationen[app.slug] = "Installation startet …"
            let start: AuftragsHuelle = try await senden(pfad + "/install", body: ["port": port])
            if let job = try await verfolge(start, unter: "/api/catalog/jobs/", laeuftHeisstFertig: true,
                                              stand: { installationen[app.slug] = $0 }) {
                zeige(job.fehlgeschlagen ? (job.error ?? "Installation fehlgeschlagen.") : "\(app.name ?? app.slug) ist installiert.",
                      fehler: job.fehlgeschlagen)
            }
        } catch {
            melde(error)
        }
        await ladeKatalog()
        await ladeContainer()
    }

    func istFavorit(_ dienst: Container) -> Bool {
        favoriten.contains(dienst.name ?? dienst.id)
    }

    func umschaltenFavorit(_ dienst: Container) {
        let schluessel = dienst.name ?? dienst.id
        if favoriten.contains(schluessel) { favoriten.remove(schluessel) } else { favoriten.insert(schluessel) }
        UserDefaults.standard.set(Array(favoriten), forKey: "gallienHub.favoriten")
    }

    var favoritenListe: [Container] {
        container.filter { favoriten.contains($0.name ?? $0.id) }.sorted { $0.titel < $1.titel }
    }

    func dienst(namens name: String?) -> Container? {
        guard let name else { return nil }
        return container.first { $0.name == name }
    }

    /// Nach einem Update hat ein Dienst eine neue Kennung, aber denselben Namen.
    func dienst(id: String, name: String?) -> Container? {
        container.first { $0.id == id } ?? dienst(namens: name)
    }

    /// Dienst, für den gerade „Stoppen?“ gefragt wird.
    var stoppFrage: Container?
}
