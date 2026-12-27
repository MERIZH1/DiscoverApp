import Foundation
import Testing
@testable import GallienHub

// MARK: - Release-Namen

@Suite("Release-Namen lesbar machen")
struct ReleaseNameTests {
    @Test func serienfolge() {
        let name = ReleaseName("Leuchtfeuer.S03E04.German.DL.1080p.WEB.h264")
        #expect(name.titel == "Leuchtfeuer")
        #expect(name.folge == "S3 E4")
        #expect(name.zusatz == "S3 E4 · 1080p · Deutsch")
    }

    @Test func filmMitJahrUnd4K() {
        let name = ReleaseName("Der.stille.Hafen.2025.German.DL.2160p.UHD.BluRay.x265")
        #expect(name.titel == "Der stille Hafen")
        #expect(name.jahr == "2025")
        #expect(name.merkmale == ["4K", "Deutsch"])
    }

    @Test func ganzeStaffel() {
        #expect(ReleaseName("Polarnacht.S02.German.720p.WEB").folge == "Staffel 2")
    }

    @Test func unbekanntesMusterBleibtWieEsIst() {
        let name = ReleaseName("irgendein_download")
        #expect(name.titel == "irgendein_download")
        #expect(name.zusatz.isEmpty)
    }

    @Test func abgleichMitWunschIgnoriertSchreibweise() {
        #expect(ReleaseName.schluessel("Der stille Hafen") == ReleaseName.schluessel(ReleaseName("Der.Stille.Hafen.2025.1080p").titel))
    }
}

// MARK: - Dienste

@Suite("Zustand von Diensten")
struct DienstTests {
    private func dienst(_ felder: String) throws -> Container {
        let json = #"{"id":"x","name":"x",\#(felder)}"#
        return try HubJSON.decoder.decode(Container.self, from: Data(json.utf8))
    }

    @Test func absichtlichGestopptIstAbgeschaltetNichtGestoert() throws {
        let d = try dienst(#""state":"exited","manually_stopped":true"#)
        #expect(d.abgeschaltet)
        #expect(!d.gestoert)
        #expect(d.zustandText == "Gestoppt")
    }

    @Test func sauberBeendeterEinmalJobIstKeinProblem() throws {
        let d = try dienst(#""state":"exited","status":"Exited (0) 4 months ago""#)
        #expect(d.abgeschaltet)
        #expect(!d.gestoert)
        #expect(d.zustandText == "Erledigt")
    }

    @Test func abgestuerztIstGestoert() throws {
        let d = try dienst(#""state":"exited","status":"Exited (137) 2 hours ago","manually_stopped":false"#)
        #expect(!d.abgeschaltet)
        #expect(d.gestoert)
    }

    @Test func ungesundIstGestoertObwohlErLaeuft() throws {
        let d = try dienst(#""state":"running","health":"unhealthy""#)
        #expect(d.laeuft)
        #expect(d.gestoert)
    }
}

// MARK: - Neustart

@Suite("Dienste in der App öffnen")
struct DienstBrowserTests {
    @Test func jellyfinBekommtDieAnmeldungNurFuerSeinenUrsprung() throws {
        let zugang = DienstZugang.Jellyfin(serverId: "server1", serverName: "Gallien", userId: "nutzer1", token: "abc\"'", deviceId: "geraet1")
        let ziel = try #require(URL(string: "http://gallien.example.ts.net:8096/"))
        let skript = OffenerDienst.jellyfinSkript(zugang, ursprung: ziel.ursprung)

        #expect(ziel.ursprung == "http://gallien.example.ts.net:8096")
        #expect(skript.contains("location.origin !== \"http:\\/\\/gallien.example.ts.net:8096\"") || skript.contains("location.origin !== \"http://gallien.example.ts.net:8096\""))
        #expect(skript.contains("jellyfin_credentials"))
        // Sonderzeichen im Schlüssel dürfen das Skript nicht aufbrechen.
        #expect(skript.contains(#"abc\"'"#))
    }

    @Test func seerrBekommtSeinCookieFuerDenRichtigenHost() throws {
        let ziel = try #require(URL(string: "http://gallien.example.ts.net:5055/"))
        let zugang = DienstZugang(kind: "seerr", url: ziel.absoluteString, path: nil, jellyfin: nil,
                                  cookie: .init(name: "connect.sid", value: "s%3Awert.sig"))
        let dienst = OffenerDienst(titel: "Seerr", url: ziel, zugang: zugang)

        #expect(dienst.keks?.domain == "gallien.example.ts.net")
        #expect(dienst.keks?.value == "s%3Awert.sig")
        #expect(dienst.skript == nil)
    }

    @Test func einmalAdresseWirdAnDenHubGehaengt() throws {
        let basis = try #require(URL(string: "https://hub.example:8443/"))
        let zugang = DienstZugang(kind: "web", url: nil, path: "/open/abc?ticket=x", jellyfin: nil, cookie: nil)
        #expect(zugang.ziel(basis: basis)?.absoluteString == "https://hub.example:8443/open/abc?ticket=x")
    }
}

@Suite("Neustart-Grund")
struct NeustartTests {
    private func rechner(_ pakete: [String]) throws -> Messwerte.Rechner {
        let json = try JSONSerialization.data(withJSONObject: ["reboot_required": true, "reboot_packages": pakete])
        return try HubJSON.decoder.decode(Messwerte.Rechner.self, from: json)
    }

    @Test func paketeWerdenZuWorten() throws {
        let grund = try rechner(["gnome-shell", "linux-image-6.8.0-155-generic", "linux-base", "libc6", "dbus", "dbus"]).neustartGrund
        #expect(grund == "Erst nach einem Neustart aktiv: neuer Linux-Kernel, Systembibliothek (libc), Systemdienst dbus.")
    }

    @Test func ohneNeustartKeinGrund() throws {
        let json = Data(#"{"reboot_required": false}"#.utf8)
        #expect(try HubJSON.decoder.decode(Messwerte.Rechner.self, from: json).neustartGrund == nil)
    }
}

// MARK: - Widget-Stand

@Suite("Widget-Stand")
struct WidgetStandTests {
    private let json = #"""
    {"updated_at": 1766000000, "services": {"running": 14, "active": 15, "disturbed": 1},
     "warnings": 2, "top_warning": "Bazarr braucht Aufmerksamkeit", "cpu": 12.4, "memory": 41.0, "disk": 71.2,
     "downloads": {"count": 2, "paused": false, "speed": "38.4 M", "time_left": "0:04:12",
                   "current": "Leuchtfeuer.S03E04.German.DL.1080p.WEB.h264", "progress": 64.0}}
    """#

    @Test func liestDieServerantwort() throws {
        let stand = try WidgetStand.decoder.decode(WidgetStand.self, from: Data(json.utf8))
        #expect(stand.lage == .stoerung)
        #expect(stand.titel == "Ein Dienst gestört")
        #expect(stand.diensteText == "14 von 15 laufen")
        #expect(stand.satz.contains("Bazarr"))
    }

    @Test func stromkostenSindFreiwillig() throws {
        let ohne = try WidgetStand.decoder.decode(WidgetStand.self, from: Data(json.utf8))
        #expect(ohne.energy == nil)
        let mit = json.replacingOccurrences(of: "\"warnings\": 2,", with: "\"warnings\": 2, \"energy\": {\"watts\": 12.6, \"today_kwh\": 0.06, \"today_eur\": 0.02, \"month_eur\": 0.11, \"month_forecast_eur\": null},")
        let stand = try WidgetStand.decoder.decode(WidgetStand.self, from: Data(mit.utf8))
        #expect(stand.energy?.watts == 12.6)
        #expect(stand.energy?.todayEur == 0.02)
        #expect(stand.energy?.monthForecastEur == nil)
    }

    @Test func allesGutOhneWarnungen() {
        #expect(WidgetStand.beispiel.lage == .gut)
        #expect(WidgetStand.beispiel.titel == "Alles läuft")
    }
}

// MARK: - Watchtower-Schalter

@Suite("Watchtower-Schalter")
struct WatchtowerWunschTests {
    private func stand(paused: Bool, keep: Bool, time: String) throws -> WatchtowerStand {
        let json = "{\"installed\": true, \"paused\": \(paused), \"keep_images\": \(keep), \"time\": \"\(time)\"}"
        return try HubJSON.decoder.decode(WatchtowerStand.self, from: Data(json.utf8))
    }

    @Test func sendetNurAbweichungen() throws {
        let jetzt = try stand(paused: false, keep: true, time: "04:00")
        #expect(WatchtowerWunsch().offen(gegen: jetzt).leer)
        #expect(WatchtowerWunsch(paused: false, keepImages: true, time: "04:00").offen(gegen: jetzt).leer)
        let offen = WatchtowerWunsch(paused: true, keepImages: true, time: "05:30").offen(gegen: jetzt)
        #expect(offen == WatchtowerWunsch(paused: true, keepImages: nil, time: "05:30"))
        #expect(offen.body.count == 2)
    }
}

// MARK: - Vorführdaten passen zu den Modellen

@Suite("Vorführdaten")
struct VorfuehrTests {
    private func laden<T: Decodable>(_ pfad: String, als typ: T.Type) async throws -> T {
        let daten = try await DemoTransport().senden("GET", pfad, body: nil, csrf: nil)
        return try HubJSON.decoder.decode(T.self, from: daten)
    }

    @Test func dockerSprichtDeutsch() {
        #expect(Format.dockerStatus("Up 3 days (healthy)") == "seit 3 Tagen")
        #expect(Format.dockerStatus("Up About an hour") == "seit einer Stunde")
        #expect(Format.dockerStatus("Up 1 second (health: starting)") == "seit 1 Sekunde")
        #expect(Format.dockerStatus("Exited (0) 2 weeks ago") == "vor 2 Wochen")
        #expect(Format.dockerStatus("Exited (137) 5 minutes ago") == "vor 5 Minuten · Fehlercode 137")
        #expect(Format.dockerStatus("Created") == nil)
        #expect(Format.dockerGroesse("6.2GB (33%)") == "6,2 GB (33 %)")
    }

    @Test func abgeloesteAnfragenSindKeineFehler() {
        #expect(CancellationError().istAbbruch)
        #expect(URLError(.cancelled).istAbbruch)
        #expect(!URLError(.timedOut).istAbbruch)
        #expect(!HubFehler.offline.istAbbruch)
    }

    @Test func zahlenVonSabnzbdAufDeutsch() {
        #expect(Format.deutsch("38.4 M") == "38,4 M")
        #expect(Format.deutsch("1.2 GB") == "1,2 GB")
        #expect(Format.deutsch(nil) == "–")
        #expect(Format.tempo("38.4 M") == "38,4 MB/s")
        #expect(Format.tempo("0") == "0 B/s")
        #expect(Format.tempo(nil) == "–")
    }

    @Test func einzahlUndMehrzahl() {
        #expect(Format.anzahl(1, "Folge", "Folgen") == "1 Folge")
        #expect(Format.anzahl(0, "Folge", "Folgen") == "0 Folgen")
        #expect(!Format.prozent(9.96).contains(","))
        #expect(Format.prozent(nil) == "–")
        #expect(Format.laufzeit(277_200) == "3 Tage, 5 Std.")
        #expect(Format.laufzeit(277_200, nachSeit: true) == "3 Tagen, 5 Std.")
        #expect(Format.laufzeit(90_000, nachSeit: true) == "1 Tag, 1 Std.")
    }

    @Test func langsameAbfragenBekommenZeit() {
        #expect(NetzTransport.dauertLange("/api/media/sonarr/7/releases?target=season:1"))
        #expect(NetzTransport.dauertLange("/api/files?path="))
        #expect(!NetzTransport.dauertLange("/api/containers"))
    }

    /// Bei Installationen heißt „running“, dass der Dienst läuft, bei Updates, dass noch gearbeitet wird.
    @Test func laufenderAuftragIstNichtFertig() throws {
        let roh = #"{"job":{"id":"a","status":"running","message":"Läuft"}}"#
        let huelle = try HubJSON.decoder.decode(AuftragsHuelle.self, from: Data(roh.utf8))
        #expect(huelle.job?.kennung == "a")
        #expect(huelle.job?.fertig == false)
        #expect(huelle.job?.fehlgeschlagen == false)
    }

    @Test func auftraegeAusDerVorfuehrungKommenAn() async throws {
        let demo = DemoTransport()
        for pfad in ["/api/catalog/mealie/install", "/api/updates/scan", "/api/updates/jellyfin/apply"] {
            let daten = try await demo.senden("POST", pfad, body: nil, csrf: nil)
            let huelle = try HubJSON.decoder.decode(AuftragsHuelle.self, from: daten)
            #expect(huelle.job?.kennung == "demo")
        }
        let fertig = try await laden("/api/updates/operations/demo", als: AuftragsHuelle.self)
        #expect(fertig.job?.fertig == true)
    }

    @Test func suchbegriffeKommenVollstaendigAn() {
        #expect(HubAdresse.wert("Tom & Jerry") == "Tom%20%26%20Jerry")
        #expect(HubAdresse.wert("Hör+mal") == "H%C3%B6r%2Bmal")
    }

    @Test func alleAnsichtenLassenSichLesen() async throws {
        _ = try await laden("/api/bootstrap", als: Bootstrap.self)
        let dienste = try await laden("/api/containers", als: ContainerListe.self)
        #expect(!dienste.containers.isEmpty)
        _ = try await laden("/api/metrics/current", als: Messwerte.self)
        let downloads = try await laden("/api/integrations/sabnzbd", als: Downloads.self)
        #expect(downloads.aktiv == 3 && downloads.bewegt)
        #expect(downloads.verarbeitet.first?.label == "Wird entpackt")
        let ideen = try await laden("/api/ideas", als: IdeenStand.self)
        #expect(ideen.ideas.filter { !$0.erledigt }.count == 3)
        let pc = try await laden("/api/pc", als: PCStand.self)
        #expect(pc.configured == true && pc.online == false)
        let serie = try await laden("/api/media/title/sonarr/7", als: TitelDaten.self)
        #expect(serie.seasons?.first?.episodes?.first?.jellyfin?.id != nil)
        _ = try await laden("/api/control/events", als: Ereignisse.self)
        let medien = try await laden("/api/media/pipeline", als: MedienUebersicht.self)
        #expect(!medien.items.isEmpty)
        _ = try await laden("/api/media/quality", als: QualitaetsUebersicht.self)
        _ = try await laden("/api/recent", als: ZuletztGeoeffnet.self)
        _ = try await laden("/api/resilience", als: Sicherungen.self)
        _ = try await laden("/api/updates", als: Aktualisierungen.self)
        _ = try await laden("/api/catalog", als: Katalog.self)
        let orte = try await laden(DateiWeg.api("", ["path": ""]), als: DateiOrdner.self)
        #expect(orte.entries.first?.main == true)
        let ordner = try await laden(DateiWeg.api("", ["path": DateiWeg.eigene]), als: DateiOrdner.self)
        #expect(ordner.writable == true && ordner.entries.contains { !$0.folder })
        let korb = try await laden("/api/files/trash", als: PapierkorbAnsicht.Stand.self)
        #expect(korb.entries.first?.daysLeft == 29)
    }
}

// MARK: - Dateien

@Suite("Dateien")
struct DateiTests {
    private func eintrag(_ pfad: String, art: String = "datei", ordner: Bool = false, groesse: Int64? = nil, zeit: Int? = nil) -> DateiEintrag {
        DateiEintrag(path: pfad, name: String(pfad.split(separator: "/").last ?? ""), title: nil, folder: ordner, size: groesse,
                     modified: zeit, kind: art, locked: false, main: nil, writable: nil)
    }

    @Test func sonderzeichenKommenHeilAn() {
        #expect(DateiWeg.api("/content", ["path": "musik/A & B + C #1.mp3"]) == "/api/files/content?path=musik/A%20%26%20B%20%2B%20C%20%231.mp3")
        #expect(DateiWeg.api("/search", ["q": "Öl", "path": ""]) == "/api/files/search?q=%C3%96l&path=")
    }

    @Test func ordnerStehenImmerOben() {
        let liste = [eintrag("a/Datei 10.txt", groesse: 5, zeit: 3), eintrag("a/Datei 2.txt", groesse: 9, zeit: 1),
                     eintrag("a/Zebra", art: "ordner", ordner: true)]
        #expect(DateiSortierung.name.sortiert(liste).map(\.name) == ["Zebra", "Datei 2.txt", "Datei 10.txt"])
        #expect(DateiSortierung.neueste.sortiert(liste).map(\.name) == ["Zebra", "Datei 10.txt", "Datei 2.txt"])
        #expect(DateiSortierung.groesste.sortiert(liste).map(\.name) == ["Zebra", "Datei 2.txt", "Datei 10.txt"])
    }

    @Test func oeffnetNurWasDasIPhoneKann() {
        #expect(eintrag("a/film.MP4", art: "video").oeffnung == .abspielen)
        #expect(eintrag("a/film.mkv", art: "video").oeffnung == .keine)
        #expect(eintrag("a/foto.heic", art: "bild").oeffnung == .vorschau)
        #expect(eintrag("a/brief.docx").oeffnung == .vorschau)
        #expect(eintrag("a/paket.zip", art: "archiv").oeffnung == .keine)
    }

    @Test func textBekommtEineLesbareEndung() throws {
        let ort = try DateiAblage.neu().appendingPathComponent("film.nfo")
        try Data("x".utf8).write(to: ort)
        let lesbar = DateiAblage.lesbar(ort, text: true)
        #expect(lesbar.lastPathComponent == "film.nfo.txt")
        #expect(FileManager.default.fileExists(atPath: lesbar.path))
        DateiAblage.weg(lesbar)
        #expect(!FileManager.default.fileExists(atPath: lesbar.path))
    }
}

// MARK: - Direktsprünge

@Suite("Direktsprünge")
@MainActor
struct DirektsprungTests {
    @Test func zentraleUndBereiche() async {
        let hub = HubStore(demo: true)
        await hub.starte()

        hub.oeffne(link: URL(string: "gallienhub://zentrale")!)
        #expect(hub.bereich == .start)
        #expect(hub.zentraleOffen)

        hub.oeffne(link: URL(string: "gallienhub://downloads")!)
        #expect(hub.bereich == .medien)
        #expect(hub.medienAbschnitt == 1)
        #expect(!hub.zentraleOffen)

        hub.oeffne(link: URL(string: "gallienhub://updates")!)
        #expect(hub.bereich == .dienste)
        #expect(hub.diensteAbschnitt == 2)
    }

    @Test func wunschZeigtDenDownloadLive() async {
        let hub = HubStore(demo: true)
        await hub.starte()
        let laedt = hub.wuensche.first { $0.titel == "Leuchtfeuer" }
        #expect(laedt.flatMap { hub.live($0) }?.text == "Lädt · 64 %")
        let entpackt = hub.wuensche.first { $0.titel == "Polarnacht" }
        #expect(entpackt.flatMap { hub.live($0) }?.text == "Wird entpackt · 62 %")
    }

    @Test func dienstLinkOeffnetDieDetailseite() async {
        let hub = HubStore(demo: true)
        await hub.starte()
        hub.oeffne(link: URL(string: "gallienhub://dienst/bazarr")!)
        #expect(hub.bereich == .dienste)
        #expect(hub.dienstePfad.count == 1)
    }

    @Test func downloadsBehaltenIhreKennung() throws {
        let roh = #"{"queue":{"count":2,"jobs":[{"id":"x","name":"A"},{"id":"","name":"B"}]},"history":[{"name":"C","completed":5}]}"#
        let stand = try HubJSON.decoder.decode(Downloads.self, from: Data(roh.utf8))
        #expect(stand.aufbau == ["qx", "qB", "hC-5"])
    }

    @Test func sprungSchliesstWasDarueberLiegt() async {
        let hub = HubStore(demo: true)
        await hub.starte()
        hub.ideenOffen = true
        hub.oeffne(link: URL(string: "gallienhub://downloads")!)
        #expect(!hub.ideenOffen)
        #expect(hub.offenerDienst == nil)
    }

    /// Nach einem Update hat der Container eine neue Kennung, der Name bleibt.
    @Test func dienstWirdAuchUeberDenNamenGefunden() async {
        let hub = HubStore(demo: true)
        await hub.starte()
        #expect(hub.dienst(id: "gibt-es-nicht-mehr", name: "bazarr")?.name == "bazarr")
        #expect(hub.dienst(id: "gibt-es-nicht-mehr", name: nil) == nil)
    }

    @Test func anmeldeRueckrufWirdIgnoriert() async {
        let hub = HubStore(demo: true)
        await hub.starte()
        hub.bereich = .server
        hub.oeffne(link: URL(string: "gallienhub://auth?code=abc")!)
        #expect(hub.bereich == .server)
    }
}
