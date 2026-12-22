import AVKit
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Öffnen, teilen, umbenennen, bewegen, löschen

/// Führt aus, was man mit Dateien tun kann, und merkt sich, was dazu gerade offen ist.
@MainActor @Observable
final class DateiWerk {
    struct Ladung: Equatable {
        let name: String
        var anteil: Double
    }
    struct Geloescht: Equatable {
        let text: String
        let ids: [String]
    }
    struct Paket: Identifiable {
        let id = UUID()
        let dateien: [URL]
    }
    struct Umzug: Identifiable {
        let id = UUID()
        let eintraege: [DateiEintrag]
    }
    struct Film: Identifiable {
        let id = UUID()
        let titel: String
        let player: AVPlayer
    }

    var ladung: Ladung?
    var vorschau: URL?
    var paket: Paket?
    var film: Film?
    var umzug: Umzug?
    var umbenennen: DateiEintrag?
    var neuerName = ""
    var ohneVorschau: DateiEintrag?
    var loeschFrage: [DateiEintrag]?
    var geloescht: Geloescht?
    /// Zählt hoch, sobald sich etwas geändert hat. Die Seite lädt dann neu.
    private(set) var aenderungen = 0

    @ObservationIgnored private var arbeit: Task<Void, Never>?

    private func starte(_ schritte: @escaping @MainActor () async -> Void) {
        arbeit?.cancel()
        arbeit = Task { await schritte() }
    }

    func abbrechen() {
        arbeit?.cancel()
        ladung = nil
    }

    func oeffne(_ eintrag: DateiEintrag, _ hub: HubStore) {
        switch eintrag.oeffnung {
        case .abspielen:
            starte { await self.spiele(eintrag, hub) }
        case .vorschau:
            starte {
                guard let ort = await self.lade([eintrag], hub)?.first else { return }
                self.vorschau = DateiAblage.lesbar(ort, text: eintrag.kind == "text")
            }
        case .keine:
            ohneVorschau = eintrag
        }
    }

    func teile(_ eintraege: [DateiEintrag], _ hub: HubStore) {
        starte {
            if let orte = await self.lade(eintraege, hub) { self.paket = Paket(dateien: orte) }
        }
    }

    /// Spielt sofort ab, ohne die ganze Datei vorher zu laden.
    private func spiele(_ eintrag: DateiEintrag, _ hub: HubStore) async {
        guard !hub.demo,
              let url = URL(string: DateiWeg.api("/content", ["path": eintrag.path]), relativeTo: NetzTransport.aktuelleBasis)?.absoluteURL else { return }
        ladung = Ladung(name: eintrag.name, anteil: 0)
        let quelle = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: NetzTransport.speicher.cookies(for: url) ?? []])
        let geht = (try? await quelle.load(.isPlayable)) ?? false
        guard !Task.isCancelled else { return }
        ladung = nil
        guard geht else {
            ohneVorschau = eintrag
            return
        }
        // Ton auch dann, wenn das iPhone auf lautlos steht.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        film = Film(titel: eintrag.name, player: AVPlayer(playerItem: AVPlayerItem(asset: quelle)))
    }

    private func lade(_ eintraege: [DateiEintrag], _ hub: HubStore) async -> [URL]? {
        var orte: [URL] = []
        for eintrag in eintraege {
            ladung = Ladung(name: eintrag.name, anteil: 0)
            do {
                let ort = try await hub.herunterladen(DateiWeg.api("/content", ["path": eintrag.path]), als: eintrag.name) { anteil in
                    Task { @MainActor in self.fortschritt(eintrag.name, anteil) }
                }
                guard !Task.isCancelled else { return nil }
                orte.append(ort)
            } catch {
                // Beim Abbrechen hat `abbrechen` schon aufgeräumt — oder es läuft bereits das Nächste.
                guard !Task.isCancelled else { return nil }
                ladung = nil
                hub.zeige(error.localizedDescription, fehler: true)
                return nil
            }
        }
        ladung = nil
        return orte
    }

    private func fortschritt(_ name: String, _ anteil: Double) {
        if ladung?.name == name { ladung?.anteil = anteil }
    }

    /// Die Endung bleibt außen vor, damit sie niemand versehentlich löscht.
    func benenneUm(_ eintrag: DateiEintrag) {
        neuerName = eintrag.folder || eintrag.endung.isEmpty ? eintrag.name : (eintrag.name as NSString).deletingPathExtension
        umbenennen = eintrag
    }

    func speichereName(_ eintrag: DateiEintrag, _ hub: HubStore) async {
        let endung = eintrag.folder ? "" : (eintrag.name as NSString).pathExtension
        let stamm = neuerName.trimmingCharacters(in: .whitespaces)
        guard !stamm.isEmpty else { return }
        let name = endung.isEmpty ? stamm : "\(stamm).\(endung)"
        guard name != eintrag.name else { return }
        if await hub.aktion("/api/files/rename", body: ["path": eintrag.path, "name": name]) { aenderungen += 1 }
    }

    func bewege(_ eintraege: [DateiEintrag], nach ziel: String, _ hub: HubStore) async -> Bool {
        let gut = await hub.aktion("/api/files/move", body: ["paths": eintraege.map(\.path), "to": ziel])
        if gut { aenderungen += 1 }
        return gut
    }

    private struct Antwort: Decodable {
        let ids: [String]?
        let message: String?
    }

    /// Gelöscht wird ohne Rückfrage, dafür mit „Rückgängig“. Nur bei Filmen und
    /// Serien fragt die App nach, weil der Server sie sonst wieder besorgt.
    func loesche(_ eintraege: [DateiEintrag], _ hub: HubStore, gefragt: Bool = false) async {
        guard !eintraege.isEmpty else { return }
        if !gefragt, eintraege.contains(where: { DateiWeg.verwaltet($0.path) }) {
            loeschFrage = eintraege
            return
        }
        do {
            let antwort = try await hub.senden("/api/files/delete", body: ["paths": eintraege.map(\.path)], als: Antwort.self)
            geloescht = Geloescht(text: antwort.message ?? "Gelöscht", ids: antwort.ids ?? [])
            aenderungen += 1
        } catch {
            hub.zeige(error.localizedDescription, fehler: true)
        }
    }

    func zurueck(_ was: Geloescht, _ hub: HubStore) async {
        geloescht = nil
        if await hub.aktion("/api/files/trash/restore", body: ["ids": was.ids]) { aenderungen += 1 }
    }
}

/// Alle Fenster und Rückfragen rund um Dateien.
struct DateiDialoge: ViewModifier {
    @Environment(HubStore.self) private var hub
    @Bindable var werk: DateiWerk

    func body(content: Content) -> some View {
        content
            .quickLookPreview($werk.vorschau)
            .onChange(of: werk.vorschau) { alt, neu in
                if neu == nil, let alt { DateiAblage.weg(alt) }
            }
            .fullScreenCover(item: $werk.film) { FilmBlatt(film: $0) }
            .sheet(item: $werk.paket) { TeilenBlatt(dateien: $0.dateien).presentationDetents([.medium, .large]) }
            .sheet(item: $werk.umzug) { umzug in
                OrdnerWahl(eintraege: umzug.eintraege) { ziel in await werk.bewege(umzug.eintraege, nach: ziel, hub) }
            }
            .alert("Umbenennen", isPresented: offen($werk.umbenennen), presenting: werk.umbenennen) { eintrag in
                TextField("Name", text: $werk.neuerName)
                Button("Sichern") { Task { await werk.speichereName(eintrag, hub) } }
                Button("Abbrechen", role: .cancel) {}
            }
            .alert(werk.ohneVorschau?.name ?? "", isPresented: offen($werk.ohneVorschau), presenting: werk.ohneVorschau) { eintrag in
                Button("Teilen") { werk.teile([eintrag], hub) }
                Button("Abbrechen", role: .cancel) {}
            } message: { eintrag in
                Text(DateiWeg.verwaltet(eintrag.path) && eintrag.kind == "video"
                     ? "Zum Ansehen Jellyfin öffnen."
                     : "Das iPhone kann diese Datei nicht anzeigen.")
            }
            .alert("Wirklich hier löschen?", isPresented: offen($werk.loeschFrage), presenting: werk.loeschFrage) { eintraege in
                Button("Löschen", role: .destructive) { Task { await werk.loesche(eintraege, hub, gefragt: true) } }
                Button("Abbrechen", role: .cancel) {}
            } message: { _ in
                Text("Der Server lädt Filme und Serien sonst womöglich neu. Unter Medien gelöscht, bleiben sie weg.")
            }
    }

    private func offen<Wert: Sendable>(_ wert: Binding<Wert?>) -> Binding<Bool> {
        Binding(get: { wert.wrappedValue != nil }, set: { if !$0 { wert.wrappedValue = nil } })
    }
}

private struct FilmBlatt: View {
    @Environment(\.dismiss) private var schliessen
    let film: DateiWerk.Film

    var body: some View {
        NavigationStack {
            VideoPlayer(player: film.player)
                .background(.black)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(film.titel)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { schliessen() } }
                }
        }
        .onAppear { film.player.play() }
        .onDisappear { film.player.pause() }
    }
}

private struct TeilenBlatt: UIViewControllerRepresentable {
    let dateien: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: dateien, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Hochladen

/// Ein Foto oder Video aus der Mediathek, unverändert als Datei.
struct FotoDatei: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try FotoDatei(kopieVon: $0.file) }
        FileRepresentation(importedContentType: .image) { try FotoDatei(kopieVon: $0.file) }
    }

    init(kopieVon datei: URL) throws {
        url = try DateiAblage.neu().appendingPathComponent(datei.lastPathComponent)
        try FileManager.default.copyItem(at: datei, to: url)
    }
}

/// Lädt nacheinander hoch, in kleinen Stücken. Reißt die Verbindung ab, geht
/// es an derselben Stelle weiter. Läuft über Seitenwechsel hinweg.
@MainActor @Observable
final class DateiUpload {
    static let gemeinsam = DateiUpload()

    enum Quelle {
        case datei(URL)
        case foto(PhotosPickerItem)
    }

    private struct Posten {
        let quelle: Quelle
        let ordner: String
    }

    struct Stand: Decodable, Sendable {
        let id: String
        let received: Int64
        let done: Bool
        let chunk: Int?
    }

    private var offen: [Posten] = []
    private var gesamt = 0
    private var nummer = 0
    private var name = ""
    private(set) var anteil = 0.0
    private(set) var laeuft = false
    private(set) var wartet = false
    /// Zählt fertige Dateien. Offene Ordner laden dann neu.
    private(set) var stand = 0

    @ObservationIgnored private var arbeit: Task<Void, Never>?

    var zeile: String {
        if wartet { return "Warte auf Verbindung …" }
        let text = name.isEmpty ? "Wird vorbereitet …" : name
        return gesamt > 1 ? "\(nummer) von \(gesamt) · \(text)" : text
    }

    func dazu(_ quellen: [Quelle], nach ordner: String, _ hub: HubStore) {
        guard !quellen.isEmpty, !hub.demo else { return }
        offen += quellen.map { Posten(quelle: $0, ordner: ordner) }
        gesamt += quellen.count
        guard !laeuft else { return }
        laeuft = true
        arbeit = Task { await self.arbeite(hub) }
    }

    func abbrechen() {
        offen = []
        arbeit?.cancel()
    }

    private func arbeite(_ hub: HubStore) async {
        // Der Bildschirm bleibt an, und nach dem Wechsel in eine andere App läuft es kurz weiter.
        UIApplication.shared.isIdleTimerDisabled = true
        let frist = HintergrundFrist()
        var gut = 0
        while !offen.isEmpty, !Task.isCancelled {
            let posten = offen.removeFirst()
            nummer += 1
            name = ""
            anteil = 0
            do {
                try await lade(posten, hub)
                gut += 1
                stand += 1
            } catch {
                if !Task.isCancelled { hub.zeige("\(name.isEmpty ? "Datei" : name): \(error.localizedDescription)", fehler: true) }
            }
            wartet = false
        }
        frist.beenden()
        UIApplication.shared.isIdleTimerDisabled = false
        if gut == gesamt { hub.zeige(gut == 1 ? "Hochgeladen" : "\(gut) Dateien hochgeladen") }
        laeuft = false
        gesamt = 0
        nummer = 0
        offen = []
    }

    private func lade(_ posten: Posten, _ hub: HubStore) async throws {
        let ort: URL
        switch posten.quelle {
        case .datei(let url):
            ort = url
        case .foto(let foto):
            guard let kopie = try await foto.loadTransferable(type: FotoDatei.self) else {
                throw HubFehler.server("Das Foto lässt sich nicht laden.")
            }
            ort = kopie.url
        }
        let freigegeben = ort.startAccessingSecurityScopedResource()
        defer {
            if freigegeben { ort.stopAccessingSecurityScopedResource() }
            DateiAblage.weg(ort)
        }
        name = ort.lastPathComponent
        let werte = try ort.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let groesse = Int64(werte.fileSize ?? 0)
        var stand = try await hub.senden("/api/files/upload", body: [
            "path": posten.ordner, "name": name, "size": groesse,
            "modified": Int(werte.contentModificationDate?.timeIntervalSince1970 ?? 0),
        ], als: Stand.self)
        let laenge = stand.chunk ?? 4 * 1024 * 1024
        while !stand.done {
            try Task.checkCancellation()
            let stueck = try await Self.lies(ort, ab: stand.received, hoechstens: laenge)
            guard !stueck.isEmpty else { throw HubFehler.server("Die Datei hat sich währenddessen geändert.") }
            stand = try await schicke(stueck, stand, hub)
            anteil = groesse > 0 ? Double(stand.received) / Double(groesse) : 1
        }
    }

    /// Ohne Verbindung wartet der Upload bis zu zwei Minuten und versucht es weiter.
    private func schicke(_ stueck: Data, _ stand: Stand, _ hub: HubStore) async throws -> Stand {
        var pause = 2
        while true {
            do {
                let neu = try await hub.stueck("/api/files/upload/\(stand.id)?offset=\(stand.received)", stueck, als: Stand.self)
                wartet = false
                return neu
            } catch HubFehler.offline where pause <= 64 {
                try Task.checkCancellation()
                wartet = true
                try await Task.sleep(for: .seconds(pause))
                pause *= 2
            }
        }
    }

    private nonisolated static func lies(_ ort: URL, ab stelle: Int64, hoechstens: Int) async throws -> Data {
        let griff = try FileHandle(forReadingFrom: ort)
        defer { try? griff.close() }
        try griff.seek(toOffset: UInt64(stelle))
        return try griff.read(upToCount: hoechstens) ?? Data()
    }
}

/// Bittet iOS um etwas Zeit, wenn die App in den Hintergrund geht.
@MainActor
private final class HintergrundFrist {
    private var kennung = UIBackgroundTaskIdentifier.invalid

    init() {
        kennung = UIApplication.shared.beginBackgroundTask(withName: "Hochladen") { [weak self] in
            MainActor.assumeIsolated { self?.beenden() }
        }
    }

    func beenden() {
        guard kennung != .invalid else { return }
        UIApplication.shared.endBackgroundTask(kennung)
        kennung = .invalid
    }
}
