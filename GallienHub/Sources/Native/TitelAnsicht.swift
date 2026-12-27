import SwiftUI

// MARK: - Modell

/// Ziel für die Titel-Seite: ein Film in Radarr oder eine Serie in Sonarr.
struct TitelZiel: Hashable {
    let quelle: String
    let arrId: Int
    let titel: String
    var wunsch: MedienWunsch?
}

/// Was die Person in Jellyfin schon gesehen hat.
struct JellyfinStand: Decodable, Hashable {
    let id: String?
    let played: Bool?
    let started: Bool?
    let percent: Double?
}

struct TitelDaten: Decodable {
    struct Profil: Decodable, Identifiable, Hashable {
        let id: Int
        let name: String?
    }

    struct Datei: Decodable, Hashable {
        let id: Int?
        let path: String?
        let size: Int64?
        let quality: String?
        let resolution: Int?
        let languages: [String]?
        let needsUpgrade: Bool?
        let reasons: [String]?

        var kurz: String {
            [quality, size.map { Format.bytes($0) }].compactMap { $0 }.joined(separator: " · ")
        }
    }

    struct Folge: Decodable, Identifiable, Hashable {
        let id: Int
        let season: Int
        let episode: Int
        let title: String?
        let airDate: String?
        let aired: Bool?
        let hasFile: Bool?
        let monitored: Bool?
        let file: Datei?
        /// Gesetzt, wenn die Folge in Jellyfin liegt.
        let jellyfin: JellyfinStand?

        var kennung: String { "S\(season) E\(episode)" }
        var datum: Date? { Zeitpunkt.lesen(airDate) }
    }

    struct Staffel: Decodable, Identifiable, Hashable {
        let season: Int
        let label: String?
        let monitored: Bool?
        let aired: Int?
        let total: Int?
        let present: Int?
        let missing: Int?
        let upcoming: Int?
        let nextAirDate: String?
        let sizeBytes: Int64?
        let episodes: [Folge]?

        var id: Int { season }
        var name: String { label ?? "Staffel \(season)" }
        var startDatum: Date? { Zeitpunkt.lesen(nextAirDate) }
    }

    let source: String
    let arrId: Int
    let mediaType: String?
    let tmdbId: Int?
    let title: String?
    let year: Int?
    let overview: String?
    let runtime: Int?
    let genres: [String]?
    let network: String?
    let status: String?
    let monitored: Bool?
    let qualityProfileId: Int?
    let qualityProfiles: [Profil]?
    let sizeBytes: Int64?
    let poster: String?
    let fanart: String?
    let nextAiring: String?
    let jellyfin: JellyfinStand?
    let hasFile: Bool?
    let isAvailable: Bool?
    let file: Datei?
    let releaseDate: String?
    let seasons: [Staffel]?

    var istSerie: Bool { source == "sonarr" }
    var plakat: URL? { poster.flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil } }
    var hintergrund: URL? { fanart.flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil } }
}

@MainActor
@Observable
final class TitelModell {
    let ziel: TitelZiel
    var daten: TitelDaten?
    var fehler: String?

    init(ziel: TitelZiel) { self.ziel = ziel }

    var pfad: String { "/api/media/title/\(ziel.quelle)/\(ziel.arrId)" }

    /// `still`: Nachschauen im Hintergrund, ein Aussetzer dabei ist keine Meldung wert.
    func laden(_ hub: HubStore, still: Bool = false) async {
        do {
            daten = try await hub.laden(pfad)
            fehler = nil
        } catch {
            guard !error.istAbbruch else { return }
            fehler = error.localizedDescription
            if daten != nil, !still { hub.melde(error) }
        }
    }

    /// Radarr/Sonarr brauchen nach einem Befehl ein paar Sekunden.
    func spaeterNeu(_ hub: HubStore) {
        Task {
            for pause in [3, 10] {
                try? await Task.sleep(for: .seconds(pause))
                await laden(hub, still: true)
            }
        }
    }

    func befehl(_ hub: HubStore, _ aktion: String, staffel: Int? = nil, folgen: [Int]? = nil) async {
        var koerper: [String: Any] = ["action": aktion, "title": ziel.titel]
        if let staffel { koerper["season"] = staffel }
        if let folgen { koerper["episodes"] = folgen }
        if await hub.aktion("\(pfad)/command", body: koerper) { spaeterNeu(hub) }
    }

    func bearbeiten(_ hub: HubStore, _ werte: [String: Any]) async {
        var koerper = werte
        koerper["title"] = ziel.titel
        if await hub.aktion(pfad, methode: "PATCH", body: koerper) { await laden(hub) }
    }

    func folgen(_ hub: HubStore, _ aktion: String, _ folgen: [Int]) async {
        guard ziel.quelle == "sonarr", !folgen.isEmpty else { return }
        if await hub.aktion("/api/media/title/sonarr/\(ziel.arrId)/episodes",
                            body: ["action": aktion, "episodes": folgen, "title": ziel.titel]) {
            await laden(hub)
            spaeterNeu(hub)
        }
    }
}

/// Wunsch antippen: Liegt er schon in Radarr/Sonarr, die volle Titel-Seite.
struct WunschZiel: View {
    let wunsch: MedienWunsch

    var body: some View {
        if let quelle = wunsch.source, let id = wunsch.arrId, id > 0 {
            TitelDetail(ziel: TitelZiel(quelle: quelle, arrId: id, titel: wunsch.titel, wunsch: wunsch))
        } else {
            WunschDetail(wunsch: wunsch)
        }
    }
}

/// Aus der Suche: TMDB-Treffer, der schon in der Bibliothek liegt.
struct TitelNachTmdb: View {
    @Environment(HubStore.self) private var hub
    let fund: Fundstueck
    @State private var ziel: TitelZiel?
    @State private var fehler: String?

    private struct Treffer: Decodable { let source: String; let arrId: Int }

    var body: some View {
        Group {
            if let ziel {
                TitelDetail(ziel: ziel)
            } else {
                LadeStand(fehler: fehler) { await suchen() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle(fund.title ?? "Titel")
                    .kleinerTitel()
            }
        }
        .hubGrund()
        .task { if ziel == nil { await suchen() } }
    }

    private func suchen() async {
        fehler = nil
        let art = fund.istSerie ? "tv" : "movie"
        do {
            let treffer: Treffer = try await hub.laden("/api/media/title/lookup?media_type=\(art)&tmdb_id=\(fund.tmdbId)")
            ziel = TitelZiel(quelle: treffer.source, arrId: treffer.arrId, titel: fund.title ?? "Titel")
        } catch {
            if !error.istAbbruch { fehler = error.localizedDescription }
        }
    }
}

// MARK: - Titel-Seite

struct TitelDetail: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.dismiss) private var zurueck
    @State private var modell: TitelModell
    @State private var mehrText = false
    @State private var releases: [Suchziel]?
    @State private var loeschenFragen = false
    @State private var dateiFragen = false
    /// Gerade gewähltes Profil, bis der Server es bestätigt hat.
    @State private var neuesProfil: Int?

    init(ziel: TitelZiel) {
        _modell = State(initialValue: TitelModell(ziel: ziel))
    }

    private var daten: TitelDaten? { modell.daten }
    private var wunsch: MedienWunsch? {
        // Frischer Stand aus der Wunschliste, falls inzwischen neu geladen.
        guard let alt = modell.ziel.wunsch else { return nil }
        return hub.wuensche.first { $0.source == alt.source && $0.arrId == alt.arrId } ?? alt
    }

    var body: some View {
        List {
            kopf
            if let daten {
                ansehen(daten)
                if let wunsch, wunsch.fix != nil || wunsch.canRetry == true || !wunsch.fertig {
                    wunschStand(wunsch)
                }
                if daten.istSerie {
                    staffeln(daten)
                } else {
                    filmDatei(daten)
                }
                if hub.istAdmin {
                    bearbeiten(daten)
                    wartung(daten)
                    loeschen(daten)
                }
            } else {
                Section { LadeZeile(fehler: modell.fehler) { await modell.laden(hub) } }.glasZeile()
            }
        }
        .hubGrund()
        .titelBeimRollen(daten?.title ?? modell.ziel.titel)
        .refreshable { await modell.laden(hub) }
        .task { if daten == nil { await modell.laden(hub) } }
        .sheet(item: Binding(get: { releases.map { ReleaseZiele(ziele: $0) } }, set: { releases = $0?.ziele })) { auswahl in
            ReleaseAuswahl(titel: modell.ziel.titel, quelle: modell.ziel.quelle, arrId: modell.ziel.arrId, ziele: auswahl.ziele)
                .mitHinweisen()
        }
        .rueckfrage("„\(modell.ziel.titel)“ löschen?", isPresented: $loeschenFragen) {
            Button("Samt allen Dateien löschen", role: .destructive) {
                Task {
                    let art = daten?.istSerie == true ? "tv" : "movie"
                    if await hub.aktion("/api/media/library/\(modell.ziel.quelle)/\(modell.ziel.arrId)/delete",
                                        body: ["title": modell.ziel.titel, "tmdb_id": daten?.tmdbId ?? 0, "media_type": art]) {
                        await hub.ladeMedien(neu: true)
                        await hub.ladeQualitaet(neu: true)
                        zurueck()
                    }
                }
            }
        } message: {
            Text("\(modell.ziel.quelle == "radarr" ? "Radarr" : "Sonarr") löscht den Eintrag und \(Format.bytes(daten?.sizeBytes)) auf der Platte. Seerr vergisst den Titel, er lässt sich später neu anfragen. Das lässt sich nicht rückgängig machen.")
        }
        .rueckfrage("Filmdatei löschen?", isPresented: $dateiFragen) {
            Button("Löschen und neu herunterladen") { Task { await filmdatei(neu: true) } }
            Button("Nur löschen", role: .destructive) { Task { await filmdatei(neu: false) } }
        } message: {
            Text("„Nur löschen“ gibt \(Format.bytes(daten?.file?.size)) frei und hört auf, den Film zu überwachen. Der Eintrag bleibt in Radarr.")
        }
    }

    private func filmdatei(neu: Bool) async {
        if await hub.aktion("/api/media/title/radarr/\(modell.ziel.arrId)/file/delete",
                            body: ["replace": neu, "title": modell.ziel.titel]) {
            await modell.laden(hub)
        }
    }

    // MARK: Kopf

    private var kopf: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .bottom, spacing: 16) {
                    Plakat(adresse: daten?.plakat ?? modell.ziel.wunsch?.plakat, titel: modell.ziel.titel,
                           serie: modell.ziel.quelle == "sonarr", breite: 108)
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(daten?.title ?? modell.ziel.titel).font(.title2.weight(.bold)).lineLimit(3)
                        Text(eckdaten).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        if let stand = daten?.jellyfin, stand.started == true {
                            Label(stand.played == true ? "Gesehen" : "Angefangen · \(Int(stand.percent ?? 0)) %",
                                  systemImage: stand.played == true ? "checkmark.circle.fill" : "play.circle")
                                .labelStyle(.kompakt)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(HubFarbe.gruen)
                        } else if daten?.jellyfin?.id != nil {
                            Label("Noch nicht angesehen", systemImage: "sparkles")
                                .labelStyle(.kompakt)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(HubFarbe.akzent)
                        }
                    }
                }
                if let text = daten?.overview, !text.isEmpty {
                    Text(text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(mehrText ? nil : 4)
                        .onTapGesture { withAnimation(.smooth) { mehrText.toggle() } }
                }
            }
            .padding(.vertical, 4)
        }
        .listRowBackground(
            AsyncImage(url: daten?.hintergrund) { bild in
                bild.resizable().aspectRatio(contentMode: .fill).opacity(0.25).blur(radius: 2)
            } placeholder: { Color.clear }
        )
    }

    private var eckdaten: String {
        guard let daten else { return modell.ziel.quelle == "sonarr" ? "Serie" : "Film" }
        var teile: [String] = [daten.istSerie ? "Serie" : "Film"]
        if let jahr = daten.year { teile.append(String(jahr)) }
        if let minuten = daten.runtime { teile.append("\(minuten) Min.") }
        if let sender = daten.network { teile.append(sender) }
        if let genre = daten.genres?.first { teile.append(genre) }
        return teile.joined(separator: " · ")
    }

    // MARK: Ansehen

    @ViewBuilder
    private func ansehen(_ daten: TitelDaten) -> some View {
        Section {
            if let stand = daten.jellyfin, stand.id != nil {
                ArbeitsKnopf {
                    await hub.oeffneInJellyfin(stand, titel: daten.title ?? modell.ziel.titel)
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(stand.started == true && stand.played != true ? "In Jellyfin weiterschauen" : "In Jellyfin ansehen",
                              systemImage: "play.fill")
                            .font(.body.weight(.semibold))
                        if let anteil = stand.percent, anteil > 0, stand.played != true {
                            ProgressView(value: anteil / 100).tint(HubFarbe.gruen)
                        }
                    }
                }
            } else if daten.hasFile == true || (daten.seasons ?? []).contains(where: { ($0.present ?? 0) > 0 }) {
                Label("Liegt auf der Platte, Jellyfin hat es noch nicht eingelesen.", systemImage: "hourglass")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Label(daten.istSerie ? "Noch keine Folge da." : "Der Film ist noch nicht da.", systemImage: "tray")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .glasZeile()
    }

    // MARK: Wunsch

    @ViewBuilder
    private func wunschStand(_ wunsch: MedienWunsch) -> some View {
        let live = hub.live(wunsch)
        Section("Wunsch") {
            VStack(alignment: .leading, spacing: 4) {
                Label(live?.text ?? wunsch.stage?.label ?? "Unbekannt", systemImage: "circle.fill")
                    .labelStyle(PunktLabel())
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(HubFarbe.ton(wunsch.ton))
                if let anteil = live?.anteil {
                    LiveBalken(anteil: anteil)
                } else if let detail = wunsch.stage?.detail, !detail.isEmpty {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if let fix = wunsch.fix, let id = wunsch.requestId {
                ArbeitsKnopf {
                    if await hub.aktion("/api/media/requests/\(id)/fix") {
                        await hub.ladeMedien(neu: true)
                        hub.nachpruefen()
                        modell.spaeterNeu(hub)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(fix.label, systemImage: fix.symbol)
                        if let detail = fix.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } else if wunsch.canRetry == true, let id = wunsch.requestId {
                ArbeitsKnopf {
                    if await hub.aktion("/api/media/requests/\(id)/retry") { await hub.ladeMedien(neu: true) }
                } label: { Label("Erneut an \(modell.ziel.quelle == "radarr" ? "Radarr" : "Sonarr") senden", systemImage: "arrow.clockwise") }
            }
        }
        .glasZeile()
    }

    // MARK: Film

    @ViewBuilder
    private func filmDatei(_ daten: TitelDaten) -> some View {
        Section("Datei") {
            if let datei = daten.file {
                DateiZeile(datei: datei)
                if hub.istAdmin {
                    Button { releases = [Suchziel(id: "movie", label: "Film")] } label: {
                        Label("Andere Version auswählen", systemImage: "list.bullet.rectangle")
                    }
                    Button(role: .destructive) { dateiFragen = true } label: {
                        RotesLabel("Datei löschen …", symbol: "trash")
                    }
                    .tint(.red)
                }
            } else {
                Label(daten.isAvailable == false ? "Noch nicht erschienen" : "Fehlt", systemImage: "questionmark.folder")
                    .foregroundStyle(daten.isAvailable == false ? Color.secondary : HubFarbe.rot)
                if let datum = Zeitpunkt.lesen(daten.releaseDate) {
                    Text("Erscheint digital: \(datum.formatted(date: .long, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if hub.istAdmin {
                    ArbeitsKnopf { await modell.befehl(hub, "search") } label: { Label("Jetzt suchen", systemImage: "magnifyingglass") }
                    Button { releases = [Suchziel(id: "movie", label: "Film")] } label: {
                        Label("Release selbst auswählen", systemImage: "list.bullet.rectangle")
                    }
                }
            }
        }
        .glasZeile()
    }

    // MARK: Serie

    @ViewBuilder
    private func staffeln(_ daten: TitelDaten) -> some View {
        let liste = (daten.seasons ?? []).filter { $0.season > 0 || ($0.present ?? 0) > 0 }
        Section {
            ForEach(liste) { staffel in
                NavigationLink {
                    StaffelAnsicht(modell: modell, nummer: staffel.season)
                } label: {
                    StaffelZeile(staffel: staffel)
                }
            }
        } header: {
            Text("Staffeln")
        } footer: {
            if let start = Zeitpunkt.lesen(daten.nextAiring) {
                Text("Nächste Folge: \(start.formatted(date: .long, time: .omitted))")
            }
        }
        .glasZeile()
    }

    // MARK: Bearbeiten

    @ViewBuilder
    private func bearbeiten(_ daten: TitelDaten) -> some View {
        Section {
            SofortSchalter(an: daten.monitored ?? false) { wert in
                await modell.bearbeiten(hub, ["monitored": wert])
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Überwachen")
                    Text(daten.istSerie ? "Neue und fehlende Folgen automatisch laden" : "Fehlt der Film, lädt Radarr ihn automatisch")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .tint(HubFarbe.gruen)
            if let profile = daten.qualityProfiles, !profile.isEmpty {
                Picker("Qualitätsprofil", selection: Binding(get: { neuesProfil ?? daten.qualityProfileId ?? 0 }, set: { wert in
                    guard wert != neuesProfil ?? daten.qualityProfileId else { return }
                    neuesProfil = wert
                    Task {
                        await modell.bearbeiten(hub, ["quality_profile_id": wert])
                        if neuesProfil == wert { neuesProfil = nil }
                    }
                })) {
                    ForEach(profile) { Text($0.name ?? "Profil \($0.id)").tag($0.id) }
                }
            }
        } header: {
            Text("Einstellungen")
        } footer: {
            Text("Ein anderes Profil gilt für künftige Downloads.")
        }
        .glasZeile()
    }

    @ViewBuilder
    private func wartung(_ daten: TitelDaten) -> some View {
        Section("Wartung") {
            ArbeitsKnopf { await modell.befehl(hub, "search") } label: {
                Label(daten.istSerie ? "Alle fehlenden Folgen suchen" : "Film suchen", systemImage: "magnifyingglass")
            }
            ArbeitsKnopf { await modell.befehl(hub, "refresh") } label: {
                Label("Neu einlesen", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .glasZeile()
    }

    @ViewBuilder
    private func loeschen(_ daten: TitelDaten) -> some View {
        Section {
            Button(role: .destructive) { loeschenFragen = true } label: {
                RotesLabel(daten.istSerie ? "Serie löschen …" : "Film löschen …", symbol: "trash")
            }
            .tint(.red)
        } footer: {
            Text("Belegt \(Format.bytes(daten.sizeBytes)).")
        }
        .glasZeile()
    }
}

/// `sheet(item:)` braucht etwas Identifizierbares.
private struct ReleaseZiele: Identifiable {
    let ziele: [Suchziel]
    var id: String { ziele.map(\.id).joined(separator: ",") }
}

private struct DateiZeile: View {
    let datei: TitelDaten.Datei

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(datei.kurz.isEmpty ? "Datei vorhanden" : datei.kurz)
                    if let sprachen = datei.languages, !sprachen.isEmpty {
                        Text(sprachen.prefix(4).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(datei.reasons ?? [], id: \.self) { grund in
                        Text(grund).font(.caption).foregroundStyle(HubFarbe.bernstein)
                    }
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(HubFarbe.gruen)
            }
        }
    }
}

private struct StaffelZeile: View {
    let staffel: TitelDaten.Staffel
    /// Auf der Staffelseite steht der Name schon im Balken.
    var mitName = true

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(farbe)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                if mitName {
                    HStack(spacing: 6) {
                        Text(staffel.name).font(.body.weight(.semibold))
                        if staffel.monitored == false {
                            Image(systemName: "eye.slash").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text(unterzeile).font(mitName ? .caption : .body).foregroundStyle(mitName ? .secondary : .primary)
            }
        }
    }

    private var symbol: String {
        if (staffel.missing ?? 0) > 0 { return "exclamationmark.circle.fill" }
        if (staffel.aired ?? 0) == 0 { return "calendar" }
        if (staffel.upcoming ?? 0) > 0 { return "circle.lefthalf.filled" }
        return "checkmark.circle.fill"
    }

    private var farbe: Color {
        if (staffel.missing ?? 0) > 0 { return HubFarbe.rot }
        if (staffel.aired ?? 0) == 0 { return .secondary }
        return HubFarbe.gruen
    }

    private var unterzeile: String {
        if (staffel.aired ?? 0) == 0 {
            if let start = staffel.startDatum { return "Startet am \(start.formatted(date: .long, time: .omitted))" }
            return "Noch nicht gesendet"
        }
        var teile = ["\(staffel.present ?? 0) von \(Format.anzahl(staffel.aired ?? 0, "Folge", "Folgen"))"]
        if let fehlt = staffel.missing, fehlt > 0 { teile.append(Format.anzahl(fehlt, "fehlt", "fehlen")) }
        if let kommt = staffel.upcoming, kommt > 0 { teile.append(Format.anzahl(kommt, "kommt noch", "kommen noch")) }
        if let groesse = staffel.sizeBytes, groesse > 0 { teile.append(Format.bytes(groesse)) }
        return teile.joined(separator: " · ")
    }
}

// MARK: - Staffel

struct StaffelAnsicht: View {
    @Environment(HubStore.self) private var hub
    let modell: TitelModell
    let nummer: Int
    @State private var releases: [Suchziel]?
    @State private var loeschenFragen: [TitelDaten.Folge]?

    private var staffel: TitelDaten.Staffel? { modell.daten?.seasons?.first { $0.season == nummer } }
    private var folgen: [TitelDaten.Folge] { staffel?.episodes ?? [] }

    var body: some View {
        List {
            if let staffel {
                Section {
                    StaffelZeile(staffel: staffel, mitName: false)
                    if hub.istAdmin {
                        SofortSchalter("Staffel überwachen", an: staffel.monitored ?? false) { wert in
                            await modell.bearbeiten(hub, ["seasons": [String(nummer): wert]])
                        }
                        .tint(HubFarbe.gruen)
                    }
                }
                .glasZeile()

                if hub.istAdmin, (staffel.aired ?? 0) > 0 {
                    Section("Aktionen") {
                        if (staffel.missing ?? 0) > 0 {
                            ArbeitsKnopf { await modell.befehl(hub, "search", staffel: nummer) } label: {
                                Label(Format.anzahl(staffel.missing ?? 0, "fehlende Folge suchen", "fehlende Folgen suchen"), systemImage: "magnifyingglass")
                            }
                        }
                        Button { releases = [Suchziel(id: "season:\(nummer)", label: staffel.name)] } label: {
                            Label("Release für die ganze Staffel wählen", systemImage: "list.bullet.rectangle")
                        }
                        let mitDatei = folgen.filter { $0.hasFile == true }
                        if !mitDatei.isEmpty {
                            Button(role: .destructive) { loeschenFragen = mitDatei } label: {
                                RotesLabel(mitDatei.count == 1 ? "Datei der Staffel löschen …" : "Alle \(mitDatei.count) Dateien der Staffel löschen …", symbol: "trash")
                            }
                            .tint(.red)
                        }
                    }
                    .glasZeile()
                }

                Section("Folgen") {
                    ForEach(folgen) { folge in
                        FolgenZeile(folge: folge) { stand in await ansehen(folge, stand) }
                            .contextMenu {
                                if let stand = folge.jellyfin, stand.id != nil {
                                    Button { Task { await ansehen(folge, stand) } } label: { Label("In Jellyfin ansehen", systemImage: "play.fill") }
                                }
                                if hub.istAdmin { menue(folge) }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if hub.istAdmin, folge.aired == true {
                                    Button { Task { await modell.befehl(hub, "search", folgen: [folge.id]) } } label: {
                                        Label("Suchen", systemImage: "magnifyingglass")
                                    }
                                    .tint(HubFarbe.akzent)
                                }
                            }
                    }
                }
                .glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle(staffel?.name ?? "Staffel \(nummer)")
        .kleinerTitel()
        .refreshable { await modell.laden(hub) }
        .sheet(item: Binding(get: { releases.map { ReleaseZiele(ziele: $0) } }, set: { releases = $0?.ziele })) { auswahl in
            ReleaseAuswahl(titel: modell.ziel.titel, quelle: "sonarr", arrId: modell.ziel.arrId, ziele: auswahl.ziele)
                .mitHinweisen()
        }
        .rueckfrage(
            loeschenFragen?.count == 1 ? "Datei von \(loeschenFragen?.first?.kennung ?? "") löschen?" : "\(loeschenFragen?.count ?? 0) Dateien löschen?",
            isPresented: Binding(get: { loeschenFragen != nil }, set: { if !$0 { loeschenFragen = nil } }),
            presenting: loeschenFragen
        ) { auswahl in
            Button("Löschen und neu herunterladen") { Task { await modell.folgen(hub, "replace", auswahl.map(\.id)) } }
            Button("Nur löschen", role: .destructive) { Task { await modell.folgen(hub, "delete", auswahl.map(\.id)) } }
        } message: { auswahl in
            let groesse = auswahl.compactMap { $0.file?.size }.reduce(0, +)
            Text("Gibt \(Format.bytes(groesse)) frei. „Nur löschen“ hört auch auf, diese Folgen zu überwachen, sonst lädt Sonarr sie wieder.")
        }
    }

    private func ansehen(_ folge: TitelDaten.Folge, _ stand: JellyfinStand) async {
        await hub.oeffneInJellyfin(stand, titel: folge.title ?? folge.kennung)
    }

    @ViewBuilder
    private func menue(_ folge: TitelDaten.Folge) -> some View {
        if folge.aired == true {
            Button { Task { await modell.befehl(hub, "search", folgen: [folge.id]) } } label: {
                Label("Automatisch suchen", systemImage: "magnifyingglass")
            }
            Button { releases = [Suchziel(id: "episode:\(folge.id)", label: folge.kennung)] } label: {
                Label("Release selbst wählen", systemImage: "list.bullet.rectangle")
            }
        }
        Button {
            Task { await modell.folgen(hub, folge.monitored == true ? "unmonitor" : "monitor", [folge.id]) }
        } label: {
            Label(folge.monitored == true ? "Nicht mehr überwachen" : "Überwachen", systemImage: folge.monitored == true ? "eye.slash" : "eye")
        }
        if folge.hasFile == true {
            Button(role: .destructive) { loeschenFragen = [folge] } label: {
                Label("Datei löschen …", systemImage: "trash")
            }
        }
    }
}

private struct FolgenZeile: View {
    let folge: TitelDaten.Folge
    let ansehen: (JellyfinStand) async -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(folge.episode)")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                Text(folge.title?.isEmpty == false ? folge.title! : "Folge \(folge.episode)")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Text(unterzeile).font(.caption).foregroundStyle(farbe == HubFarbe.rot ? HubFarbe.rot : .secondary)
                if folge.hasFile == true, let datei = folge.file?.kurz, !datei.isEmpty {
                    Text(datei).font(.caption).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 6)
            if let stand = folge.jellyfin, stand.id != nil {
                ArbeitsKnopf(stil: .anstelle) {
                    await ansehen(stand)
                } label: {
                    Image(systemName: "play.fill").font(.footnote).frame(width: 22, height: 22)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("\(folge.kennung) in Jellyfin ansehen")
            } else {
                Image(systemName: symbol).foregroundStyle(farbe)
            }
        }
        .opacity(folge.monitored == false && folge.hasFile != true ? 0.55 : 1)
    }

    private var symbol: String {
        if folge.hasFile == true { return "checkmark.circle.fill" }
        if folge.aired != true { return "calendar" }
        return folge.monitored == true ? "xmark.circle.fill" : "eye.slash"
    }

    private var farbe: Color {
        if folge.hasFile == true { return HubFarbe.gruen }
        if folge.aired != true || folge.monitored != true { return .secondary }
        return HubFarbe.rot
    }

    private var unterzeile: String {
        let datum = folge.datum?.formatted(date: .abbreviated, time: .omitted)
        if folge.hasFile == true {
            let gesehen = folge.jellyfin?.played == true ? "Gesehen" : folge.jellyfin?.started == true ? "Angefangen" : nil
            return [gesehen, datum].compactMap { $0 }.joined(separator: " · ")
        }
        if folge.aired != true { return datum.map { "Kommt am \($0)" } ?? "Noch nicht gesendet" }
        return [datum, folge.monitored == true ? "Fehlt" : "Fehlt · nicht überwacht"].compactMap { $0 }.joined(separator: " · ")
    }
}
