import SwiftUI
import UIKit

struct MedienAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var anfrageOffen = false
    @State private var kalenderOffen = false
    @State private var aufraeumenOffen = false

    var body: some View {
        @Bindable var hub = hub
        NavigationStack {
            Group {
                switch hub.medienAbschnitt {
                case 1: DownloadListe()
                case 2: QualitaetsListe()
                default: WunschListe()
                }
            }
            .contentMargins(.top, 10, for: .scrollContent)
            .hubGrund()
            .navigationTitle("Medien")
            .toolbarTitleDisplayMode(.inlineLarge)
            .safeAreaBar(edge: .top, spacing: 0) {
                Picker("Ansicht", selection: $hub.medienAbschnitt) {
                    Text("Wünsche").tag(0)
                    Text("Downloads").tag(1)
                    Text("Qualität").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { kalenderOffen = true } label: { Label("Demnächst", systemImage: "calendar") }
                        if hub.istAdmin {
                            Button { aufraeumenOffen = true } label: { Label("Speicher aufräumen", systemImage: "sparkles") }
                        }
                    } label: {
                        Label("Mehr", systemImage: "ellipsis")
                    }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { anfrageOffen = true } label: { Label("Neu anfragen", systemImage: "plus") }
                }
            }
            .navigationDestination(isPresented: $kalenderOffen) { KalenderAnsicht() }
            .navigationDestination(isPresented: $aufraeumenOffen) { AufraeumenAnsicht() }
            .sheet(isPresented: $anfrageOffen) { AnfrageAnsicht().mitHinweisen() }
            .navigationDestination(for: MedienWunsch.self) { WunschZiel(wunsch: $0) }
            .navigationDestination(for: TitelZiel.self) { TitelDetail(ziel: $0) }
        }
    }
}

// MARK: - Wünsche

struct WunschListe: View {
    @Environment(HubStore.self) private var hub
    @State private var filter = "alle"

    private var eintraege: [MedienWunsch] {
        (hub.medien?.items ?? []).filter { wunsch in
            switch filter {
            case "probleme": wunsch.problem
            case "arbeit": wunsch.inArbeit
            case "wartet": wunsch.ton == "warning"
            case "fertig": wunsch.fertig
            case "filme": !wunsch.istSerie
            case "serien": wunsch.istSerie
            default: true
            }
        }
    }

    var body: some View {
        List {
            if hub.medien != nil {
                let alle = hub.wuensche
                Section {
                    HStack(spacing: 14) {
                        Kennzahl(wert: "\(alle.count)", titel: "Wünsche")
                        Kennzahl(wert: "\(hub.medienProbleme)", titel: "Probleme",
                                 farbe: hub.medienProbleme > 0 ? HubFarbe.rot : .secondary)
                        Kennzahl(wert: "\(alle.filter(\.inArbeit).count)", titel: "in Arbeit", farbe: HubFarbe.akzent)
                        Kennzahl(wert: "\(alle.filter(\.fertig).count)", titel: "fertig", farbe: HubFarbe.gruen)
                    }
                    .padding(.vertical, 4)
                    if let dienste = hub.medien?.services {
                        let gestoert = dienste.filter { $0.value.configured == true && $0.value.available == false }.map(\.key)
                        if !gestoert.isEmpty {
                            Label("\(gestoert.map { $0.capitalized }.joined(separator: ", ")) nicht erreichbar", systemImage: "exclamationmark.triangle.fill")
                                .labelStyle(.kompakt)
                                .font(.caption)
                                .foregroundStyle(HubFarbe.bernstein)
                        }
                    }
                }
                .glasZeile()
            }

            Section {
                ForEach(eintraege) { wunsch in
                    NavigationLink(value: wunsch) {
                        WunschZeile(wunsch: wunsch)
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        if let fix = wunsch.fix, let id = wunsch.requestId {
                            Button {
                                Task {
                                    if await hub.aktion("/api/media/requests/\(id)/fix") { await hub.ladeMedien(neu: true); hub.nachpruefen() }
                                }
                            } label: { Label(fix.label, systemImage: fix.symbol) }
                            .tint(HubFarbe.gruen)
                        } else if wunsch.canRetry == true, let id = wunsch.requestId {
                            Button {
                                Task {
                                    hub.zeige("Wird erneut gesendet …")
                                    if await hub.aktion("/api/media/requests/\(id)/retry") { await hub.ladeMedien(neu: true) }
                                }
                            } label: { Label("Erneut", systemImage: "arrow.clockwise") }
                            .tint(HubFarbe.akzent)
                        }
                    }
                }
                if eintraege.isEmpty, hub.medien != nil {
                    LeerHinweis(titel: "Keine Wünsche", symbol: "film.stack", text: "Tippe auf +, um einen Film oder eine Serie anzufragen.")
                        .listRowBackground(Color.clear)
                }
            }
            .glasZeile()
        }
        .animation(.snappy, value: eintraege.map(\.id))
        .refreshable { await hub.ladeMedien(neu: true) }
        .overlay { if hub.medien == nil { ProgressView() } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Filter", selection: $filter) {
                        Label("Alle", systemImage: "square.stack").tag("alle")
                        Label("Probleme", systemImage: "exclamationmark.triangle").tag("probleme")
                        Label("In Arbeit", systemImage: "arrow.down.circle").tag("arbeit")
                        Label("Warten auf Release", systemImage: "clock").tag("wartet")
                        Label("Fertig", systemImage: "checkmark.circle").tag("fertig")
                        Divider()
                        Label("Filme", systemImage: "film").tag("filme")
                        Label("Serien", systemImage: "tv").tag("serien")
                    }
                } label: {
                    Image(systemName: filter == "alle" ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityLabel("Filter")
            }
        }
    }
}

/// Fortschritt, der zwischen zwei Abfragen gleichmäßig weiterläuft.
struct LiveBalken: View {
    let anteil: Double

    var body: some View {
        ProgressView(value: min(max(anteil, 0), 1))
            .tint(HubFarbe.akzent)
            .animation(.linear(duration: 1), value: anteil)
    }
}

struct WunschZeile: View {
    @Environment(HubStore.self) private var hub
    let wunsch: MedienWunsch

    var body: some View {
        let live = hub.live(wunsch)
        HStack(spacing: 12) {
            Plakat(adresse: wunsch.plakat, titel: wunsch.titel, serie: wunsch.istSerie, breite: 42)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(wunsch.titel).font(.body.weight(.semibold)).lineLimit(1)
                    if let jahr = wunsch.year { Text(String(jahr)).font(.caption).foregroundStyle(.secondary) }
                }
                Text(live?.text ?? wunsch.stage?.label ?? "Unbekannt")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(HubFarbe.ton(wunsch.ton))
                if let anteil = live?.anteil {
                    LiveBalken(anteil: anteil).frame(maxWidth: 160)
                } else {
                    StufenLeiste(schritt: wunsch.stage?.step ?? 0, farbe: HubFarbe.ton(wunsch.ton))
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/// Fünf Stufen: angefragt → gesucht → geladen → importiert → in Jellyfin.
struct StufenLeiste: View {
    let schritt: Int
    let farbe: Color

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { stufe in
                Capsule()
                    .fill(stufe <= schritt ? farbe : Color.white.opacity(0.12))
                    .frame(height: 4)
            }
        }
        .frame(maxWidth: 160)
        .accessibilityElement()
        .accessibilityLabel("Schritt \(schritt) von 5")
    }
}

struct WunschDetail: View {
    @Environment(HubStore.self) private var hub
    let wunsch: MedienWunsch
    @State private var releasesOffen = false

    private let stufen = ["Angefragt", "Gesucht", "Wird geladen", "Importiert", "Bereit"]

    var body: some View {
        List {
            Section {
                HStack(alignment: .bottom, spacing: 16) {
                    Plakat(adresse: wunsch.plakat, titel: wunsch.titel, serie: wunsch.istSerie, breite: 108)
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(wunsch.titel).font(.title2.weight(.bold)).lineLimit(3)
                        Text([wunsch.istSerie ? "Serie" : "Film", wunsch.year.map { String($0) }].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let wer = wunsch.requestedBy {
                            Text("Gewünscht von \(wer)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
            }

            Section("Stand") {
                VStack(alignment: .leading, spacing: 6) {
                    Label(wunsch.stage?.label ?? "Unbekannt", systemImage: "circle.fill")
                        .font(.headline)
                        .foregroundStyle(HubFarbe.ton(wunsch.ton))
                        .labelStyle(PunktLabel())
                    if let detail = wunsch.stage?.detail, !detail.isEmpty {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                ForEach(Array(stufen.enumerated()), id: \.offset) { index, name in
                    let erreicht = index + 1 <= (wunsch.stage?.step ?? 0)
                    Label(name, systemImage: erreicht ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(erreicht ? HubFarbe.ton(wunsch.ton) : .secondary)
                }
            }
            .glasZeile()

            Section("Aktionen") {
                if let fix = wunsch.fix, let id = wunsch.requestId {
                    ArbeitsKnopf {
                        if await hub.aktion("/api/media/requests/\(id)/fix") { await hub.ladeMedien(neu: true); hub.nachpruefen() }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(fix.label, systemImage: fix.symbol)
                            if let detail = fix.detail {
                                Text(detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if wunsch.canSearch == true, !(wunsch.targets ?? []).isEmpty {
                    Button { releasesOffen = true } label: { Label("Release selbst auswählen", systemImage: "list.bullet.rectangle") }
                }
                if wunsch.fix == nil, wunsch.canRetry == true, let id = wunsch.requestId {
                    ArbeitsKnopf {
                        if await hub.aktion("/api/media/requests/\(id)/retry") { await hub.ladeMedien(neu: true) }
                    } label: { Label("Erneut an Radarr/Sonarr senden", systemImage: "arrow.clockwise") }
                }
                if wunsch.canSearch != true && wunsch.canRetry != true && wunsch.fix == nil {
                    Text("Gerade ist nichts zu tun – der Wunsch läuft von selbst weiter.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .glasZeile()
        }
        .hubGrund()
        .navigationTitle(wunsch.titel)
        .kleinerTitel()
        .sheet(isPresented: $releasesOffen) {
            ReleaseAuswahl(titel: wunsch.titel, quelle: wunsch.source ?? "radarr", arrId: wunsch.arrId ?? 0, ziele: wunsch.targets ?? [])
                .mitHinweisen()
        }
    }
}

struct PunktLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.font(.system(size: 8))
            configuration.title
        }
    }
}

// MARK: - Release-Auswahl

struct ReleaseAuswahl: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.dismiss) private var schliessen
    let titel: String
    let quelle: String
    let arrId: Int
    let ziele: [Suchziel]

    @State private var ziel = ""
    @State private var treffer: [Release]?
    @State private var nurPassende = true
    @State private var sprache = "all"
    @State private var aufloesung = "all"
    @State private var filterGeladen = false
    @State private var zusammengestellt: Set<String> = []
    @State private var zusammenstellenFragen = false
    @State private var auswahl: Release?
    @State private var fremd = 0

    private var sichtbar: [Release] {
        (treffer ?? []).filter { release in
            (!nurPassende || release.allowed == true)
                && (sprache == "all" || (release.languages ?? []).contains { $0.code == sprache })
                && (aufloesung == "all" || release.quality?.resolution.map(String.init) == aufloesung)
        }
    }

    struct Wahl: Hashable {
        let wert: String
        let label: String
    }

    /// Sprachen und Auflösungen, die in den Treffern wirklich vorkommen.
    private var sprachen: [Wahl] {
        var gesehen: [String: String] = [:]
        for sprache in (treffer ?? []).flatMap({ $0.languages ?? [] }) {
            if let code = sprache.code { gesehen[code] = sprache.label ?? code }
        }
        return gesehen.map { Wahl(wert: $0.key, label: $0.value) }.sorted { $0.label < $1.label }
    }

    private var aufloesungen: [Wahl] {
        var gesehen: [Int: String] = [:]
        for release in treffer ?? [] {
            if let wert = release.quality?.resolution, wert > 0 { gesehen[wert] = release.quality?.resolutionLabel ?? "\(wert)p" }
        }
        return gesehen.sorted { $0.key > $1.key }.map { Wahl(wert: String($0.key), label: $0.value) }
    }

    /// Staffelnummer, wenn eine ganze Staffel einer Serie gesucht wird.
    private var staffel: Int? {
        guard quelle == "sonarr", ziel.hasPrefix("season:") else { return nil }
        return Int(ziel.dropFirst("season:".count))
    }

    var body: some View {
        NavigationStack {
            List {
                if ziele.count > 1 {
                    Section {
                        Picker("Suchziel", selection: $ziel) {
                            ForEach(ziele) { Text($0.label ?? $0.id).tag($0.id) }
                        }
                    }
                    .glasZeile()
                }
                Section {
                    Toggle("Nur Treffer, die zum Profil passen", isOn: $nurPassende).tint(HubFarbe.gruen)
                    Picker("Sprache", selection: $sprache) {
                        Text("Alle Sprachen").tag("all")
                        ForEach(sprachen, id: \.wert) { Text($0.label).tag($0.wert) }
                        if sprache != "all", !sprachen.contains(where: { $0.wert == sprache }) {
                            Text(sprache.uppercased()).tag(sprache)
                        }
                    }
                    Picker("Auflösung", selection: $aufloesung) {
                        Text("Alle Auflösungen").tag("all")
                        ForEach(aufloesungen, id: \.wert) { Text($0.label).tag($0.wert) }
                        if aufloesung != "all", !aufloesungen.contains(where: { $0.wert == aufloesung }) {
                            Text("\(aufloesung)p").tag(aufloesung)
                        }
                    }
                }
                .glasZeile()
                .onChange(of: [nurPassende ? "1" : "0", sprache, aufloesung]) { speichereFilter() }

                if let staffel {
                    let marke = "\(arrId):\(staffel)"
                    Section {
                        Button { zusammenstellenFragen = true } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Staffel aus Einzelfolgen zusammenstellen").font(.body.weight(.medium))
                                    Text(zusammengestellt.contains(marke)
                                         ? "Bereits beauftragt — läuft im Hintergrund"
                                         : "Wenn es kein Staffelpaket gibt: Sonarr sucht jede fehlende Folge einzeln.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: zusammengestellt.contains(marke) ? "checkmark.circle.fill" : "sparkles")
                                    .foregroundStyle(zusammengestellt.contains(marke) ? HubFarbe.gruen : HubFarbe.akzent)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .glasZeile()
                }

                Section {
                    if treffer == nil {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Indexer werden durchsucht …").foregroundStyle(.secondary)
                        }
                    } else if sichtbar.isEmpty {
                        Text(treffer?.isEmpty == true ? "Keine passenden Treffer bei den Indexern." : "Alle Treffer sind ausgeblendet.")
                            .foregroundStyle(.secondary)
                    }
                    if fremd > 0 {
                        Text(fremd == 1 ? "1 Treffer einer anderen Serie ausgeblendet." : "\(fremd) Treffer anderer Serien oder Filme ausgeblendet.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    ForEach(sichtbar) { release in
                        Button { auswahl = release } label: { ReleaseZeile(release: release) }
                            .buttonStyle(.plain)
                    }
                } header: {
                    if let treffer { Text("\(sichtbar.count) von \(treffer.count) Treffern") }
                }
                .glasZeile()
            }
            .hubGrund()
            .navigationTitle(titel)
            .kleinerTitel()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Schließen") { schliessen() } }
            }
            .task(id: ziel) { await suchen() }
            .confirmationDialog("Staffel \(staffel ?? 0) zusammenstellen?", isPresented: $zusammenstellenFragen, titleVisibility: .visible) {
                Button("Zusammenstellen") {
                    guard let staffel else { return }
                    Task {
                        if await hub.aktion("/api/media/sonarr/\(arrId)/season/\(staffel)/assemble") {
                            zusammengestellt.insert("\(arrId):\(staffel)")
                            await hub.ladeMedien(neu: true)
                        }
                    }
                }
            } message: {
                Text("Sonarr sucht für jede fehlende Folge einzeln den besten Treffer. Das dauert einige Minuten und kann viele Downloads auf einmal auslösen.")
            }
            .onAppear { if ziel.isEmpty { ziel = ziele.first?.id ?? "" } }
            .confirmationDialog(auswahl?.title ?? "Release wählen",
                                isPresented: Binding(get: { auswahl != nil }, set: { if !$0 { auswahl = nil } }),
                                titleVisibility: .visible, presenting: auswahl) { release in
                Button(release.allowed == true ? "Herunterladen" : "Trotzdem herunterladen") {
                        Task {
                            let ok = await hub.aktion("/api/media/releases/grab",
                                                      body: ["token": release.token, "force": release.allowed != true])
                            if ok {
                                await hub.ladeMedien(neu: true)
                                schliessen()
                            }
                        }
                }
            } message: { release in
                Text(release.allowed == true ? "Radarr/Sonarr lädt genau diesen Release." : "Dieser Release passt nicht zu deinem Profil.")
            }
        }
    }

    private func suchen() async {
        guard !ziel.isEmpty || ziele.isEmpty else { return }
        treffer = nil
        let pfad = "/api/media/\(quelle)/\(arrId)/releases?target=\(HubAdresse.wert(ziel))"
        do {
            let antwort: Releases = try await hub.laden(pfad)
            if !filterGeladen, let filter = antwort.settings {
                nurPassende = filter.allowedOnly ?? nurPassende
                sprache = filter.language ?? "all"
                aufloesung = filter.resolution ?? "all"
            }
            filterGeladen = true
            zusammengestellt = Set(antwort.assembled ?? [])
            fremd = antwort.hiddenForeign ?? 0
            treffer = antwort.results
        } catch {
            // Neues Suchziel gewählt: Die nächste Suche läuft schon.
            guard !error.istAbbruch else { return }
            treffer = []
            hub.melde(error)
        }
    }
}

extension ReleaseAuswahl {
    /// Merkt sich die Filter auf dem Hub — kurz verzögert, damit nicht jeder
    /// Zwischenschritt gespeichert wird.
    fileprivate func speichereFilter() {
        guard filterGeladen else { return }
        let werte: [String: Any] = ["language": sprache, "resolution": aufloesung, "allowed_only": nurPassende]
        Task {
            _ = try? await hub.senden("/api/media/release-settings", methode: "PATCH", body: werte, als: Leer.self)
        }
    }
}

private struct Leer: Decodable {}

struct ReleaseZeile: View {
    let release: Release

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                // An Punkten umbrechen statt mitten im Wort zu trennen.
                Text((release.title ?? "Release").replacingOccurrences(of: ".", with: ".\u{200B}"))
                    .font(.footnote.weight(.semibold))
                    .lineLimit(3)
                Spacer(minLength: 6)
                if release.recommended == true {
                    Text("Empfehlung")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(HubFarbe.akzent.opacity(0.2), in: .capsule)
                        .foregroundStyle(HubFarbe.akzent)
                }
            }
            HStack(spacing: 6) {
                Merkmal(text: release.quality?.resolutionLabel ?? "Auflösung ?", farbe: HubFarbe.akzent)
                if let quelle = release.quality?.source { Merkmal(text: quelle, farbe: .secondary) }
                ForEach(release.languages ?? [], id: \.self) { sprache in
                    Merkmal(text: "\(sprache.flag ?? "") \(sprache.code ?? "")", farbe: .secondary)
                }
            }
            HStack(spacing: 14) {
                Label(Format.bytes(release.size), systemImage: "externaldrive")
                Label(Format.alter(stunden: release.ageHours), systemImage: "clock")
                Label(release.indexer ?? "–", systemImage: "magnifyingglass")
            }
            .labelStyle(.kompakt)
            .lineLimit(1)
            .font(.caption2)
            .foregroundStyle(.secondary)
            if release.allowed != true, let gruende = release.rejections, !gruende.isEmpty {
                Text(gruende.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(HubFarbe.bernstein)
            }
        }
        .padding(.vertical, 4)
        .opacity(release.allowed == true ? 1 : 0.75)
        .contentShape(.rect)
    }
}

struct Merkmal: View {
    let text: String
    let farbe: Color
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.white.opacity(0.08), in: .capsule)
            .foregroundStyle(farbe)
    }
}

// MARK: - Anfragen

struct AnfrageAnsicht: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.dismiss) private var schliessen
    @State private var suche = ""
    @State private var treffer: [Fundstueck] = []
    @State private var sucht = false
    @State private var angefragt: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(treffer) { fund in
                    if fund.known == true {
                        NavigationLink { TitelNachTmdb(fund: fund) } label: { FundZeile(fund: fund, angefragt: false) }
                    } else if fund.istSerie {
                        NavigationLink {
                            StaffelAuswahl(fund: fund) { angefragt.insert(fund.id) }
                        } label: {
                            FundZeile(fund: fund, angefragt: angefragt.contains(fund.id))
                        }
                        .disabled(fund.known == true || angefragt.contains(fund.id))
                    } else {
                        Button {
                            Task {
                                let ok = await hub.aktion("/api/media/request",
                                                          body: ["tmdb_id": fund.tmdbId, "media_type": "movie", "title": fund.title ?? ""])
                                if ok {
                                    angefragt.insert(fund.id)
                                    await hub.ladeMedien(neu: true)
                                }
                            }
                        } label: {
                            FundZeile(fund: fund, angefragt: angefragt.contains(fund.id))
                        }
                        .buttonStyle(.plain)
                        .disabled(fund.known == true || angefragt.contains(fund.id))
                    }
                }
                .glasZeile()
            }
            .animation(.snappy, value: treffer.map(\.id))
            .hubGrund()
            .overlay {
                if sucht {
                    ProgressView()
                } else if treffer.isEmpty {
                    LeerHinweis(titel: suche.count < 2 ? "Was möchtest du sehen?" : "Nichts gefunden",
                                symbol: suche.count < 2 ? "popcorn" : "magnifyingglass")
                }
            }
            .navigationTitle("Anfragen")
            .kleinerTitel()
            .searchable(text: $suche, placement: .navigationBarDrawer(displayMode: .always), prompt: "Film oder Serie")
            .task(id: suche) {
                let text = suche.trimmingCharacters(in: .whitespaces)
                guard text.count >= 2 else { treffer = []; return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                sucht = true
                defer { sucht = false }
                let pfad = "/api/media/discover?q=\(HubAdresse.wert(text))"
                if let antwort: Suchergebnis = try? await hub.laden(pfad) { treffer = antwort.results }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fertig") { schliessen() } }
            }
        }
    }
}

struct FundZeile: View {
    let fund: Fundstueck
    let angefragt: Bool

    var body: some View {
        HStack(spacing: 12) {
            Plakat(adresse: fund.posterAdresse, titel: fund.title ?? "", serie: fund.istSerie, breite: 50)
            VStack(alignment: .leading, spacing: 4) {
                Text(fund.title ?? "Unbekannt").font(.body.weight(.semibold)).lineLimit(2)
                Text("\(fund.istSerie ? "Serie" : "Film")\(fund.year.map { " · \($0)" } ?? "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let text = fund.overview, !text.isEmpty {
                    Text(text).font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
                }
            }
            Spacer(minLength: 6)
            if fund.known == true || angefragt {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(HubFarbe.gruen)
            } else {
                Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(HubFarbe.akzent)
            }
        }
        .contentShape(.rect)
    }
}

struct StaffelAuswahl: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.dismiss) private var zurueck
    let fund: Fundstueck
    let erledigt: () -> Void
    @State private var staffeln: [Staffeln.Staffel]?
    @State private var gewaehlt: Set<Int> = []

    var body: some View {
        List {
            Section {
                ForEach(staffeln ?? []) { staffel in
                    let vorhanden = staffel.status == "available" || staffel.status == "requested"
                    Button {
                        if gewaehlt.contains(staffel.number) { gewaehlt.remove(staffel.number) } else { gewaehlt.insert(staffel.number) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(staffel.name ?? "Staffel \(staffel.number)").font(.body.weight(.medium))
                                Text("\(staffel.episodes ?? 0) Folgen\(vorhanden ? " · schon da" : "")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: gewaehlt.contains(staffel.number) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(gewaehlt.contains(staffel.number) ? HubFarbe.akzent : .secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(vorhanden)
                }
            } header: {
                if let staffeln {
                    HStack {
                        Text("\(staffeln.count) Staffeln")
                        Spacer()
                        Button(gewaehlt.count == staffeln.count ? "Keine" : "Alle") {
                            gewaehlt = gewaehlt.count == staffeln.count ? [] : Set(staffeln.map(\.number))
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
            }
            .glasZeile()
        }
        .hubGrund()
        .overlay { if staffeln == nil { ProgressView() } }
        .navigationTitle(fund.title ?? "Staffeln")
        .kleinerTitel()
        .safeAreaInset(edge: .bottom) {
            Button {
                Task {
                    let ok = await hub.aktion("/api/media/request",
                                              body: ["tmdb_id": fund.tmdbId, "media_type": "tv", "title": fund.title ?? "",
                                                     "seasons": gewaehlt.sorted()])
                    if ok {
                        erledigt()
                        await hub.ladeMedien(neu: true)
                        zurueck()
                    }
                }
            } label: {
                Text(gewaehlt.isEmpty ? "Staffeln wählen" : gewaehlt.count == 1 ? "1 Staffel anfragen" : "\(gewaehlt.count) Staffeln anfragen")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(.white)
            .foregroundStyle(.black)
            .controlSize(.large)
            .disabled(gewaehlt.isEmpty)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
        .task {
            let antwort: Staffeln? = try? await hub.laden("/api/media/seasons/\(fund.tmdbId)")
            staffeln = antwort?.seasons ?? []
        }
    }
}

// MARK: - Downloads

struct DownloadListe: View {
    @Environment(HubStore.self) private var hub
    @State private var abbrechen: Downloads.Auftrag?

    /// Dieselben Handgriffe beim Wischen und beim langen Drücken.
    @ViewBuilder private func handgriffe(_ auftrag: Downloads.Auftrag, erster: Bool, pausiert: Bool) -> some View {
        if hub.istAdmin, auftrag.id?.isEmpty == false {
            Button("Abbrechen", systemImage: "xmark") { abbrechen = auftrag }.tint(.red)
            if !erster {
                Button("Zuerst", systemImage: "arrow.up.to.line") { sende(auftrag, "top") }.tint(HubFarbe.akzent)
            }
            if !pausiert {
                let steht = auftrag.status?.lowercased() == "paused"
                Button(steht ? "Fortsetzen" : "Anhalten", systemImage: steht ? "play.fill" : "pause.fill") {
                    sende(auftrag, steht ? "resume" : "pause")
                }
                .tint(steht ? HubFarbe.gruen : HubFarbe.bernstein)
            }
        }
    }

    private func sende(_ auftrag: Downloads.Auftrag, _ was: String) {
        Task {
            let name = auftrag.title ?? auftrag.name ?? ""
            if await hub.aktion("/api/integrations/sabnzbd/jobs/\(HubAdresse.pfad(auftrag.id ?? ""))/\(was)", body: ["name": name]) {
                await hub.ladeDownloads()
            }
        }
    }

    var body: some View {
        let queue = hub.downloads?.queue
        let pausiert = queue?.paused == true
        let verarbeitet = hub.downloads?.verarbeitet ?? []
        let nurVerarbeitung = (queue?.count ?? 0) == 0 && !verarbeitet.isEmpty
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(nurVerarbeitung ? (verarbeitet.first?.label ?? "Wird entpackt") : pausiert ? "Pausiert"
                             : (queue?.count ?? 0) == 0 ? "Alles geladen" : "\(Format.deutsch(queue?.speed ?? "0 "))B/s")
                            .font((nurVerarbeitung ? Font.title : .largeTitle).weight(.bold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .contentTransition(.numericText())
                            .animation(.snappy, value: queue?.speed)
                        Spacer()
                        ArbeitsKnopf(stil: .anstelle) {
                            if await hub.aktion("/api/integrations/sabnzbd/\(pausiert ? "resume" : "pause")") { await hub.ladeDownloads() }
                        } label: {
                            Image(systemName: pausiert ? "play.fill" : "pause.fill")
                                .font(.title3)
                                .frame(width: 30, height: 30)
                        }
                        .accessibilityLabel(pausiert ? "Downloads fortsetzen" : "Downloads pausieren")
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                    }
                    HStack(spacing: 18) {
                        Kennzahl(wert: "\(queue?.count ?? 0)", titel: "in der Schlange")
                        Kennzahl(wert: queue?.timeLeft ?? "–", titel: "Restzeit")
                        Kennzahl(wert: Format.bytes(queue?.diskFreeGb.map { Int64($0 * 1_073_741_824) }), titel: "frei")
                    }
                }
                .padding(.vertical, 6)
            }
            .glasZeile()

            if !verarbeitet.isEmpty {
                Section("Entpacken & Einsortieren") {
                    ForEach(verarbeitet, id: \.kennung) { arbeit in
                        DownloadZeile(name: arbeit.name ?? "Download", titel: arbeit.title, unter: arbeit.subtitle, plakat: arbeit.poster) {
                            VStack(alignment: .leading, spacing: 5) {
                                if let prozent = arbeit.progress { LiveBalken(anteil: prozent / 100) }
                                HStack(spacing: 6) {
                                    if arbeit.haengt {
                                        Image(systemName: "hand.raised.fill").foregroundStyle(HubFarbe.bernstein)
                                    } else if arbeit.progress == nil {
                                        ProgressView().controlSize(.mini)
                                    }
                                    Text(arbeit.label ?? "Wird verarbeitet")
                                    Spacer()
                                    if let prozent = arbeit.progress { Text("\(Int(prozent)) %").monospacedDigit() }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .glasZeile()
            }

            if let jobs = queue?.jobs, !jobs.isEmpty {
                Section("Warteschlange") {
                    ForEach(jobs, id: \.kennung) { auftrag in
                        let erster = auftrag.kennung == jobs.first?.kennung
                        DownloadZeile(name: auftrag.name ?? "Download", titel: auftrag.title, unter: auftrag.subtitle, plakat: auftrag.poster,
                                      menue: AnyView(handgriffe(auftrag, erster: erster, pausiert: pausiert))) {
                            VStack(alignment: .leading, spacing: 5) {
                                LiveBalken(anteil: (auftrag.percentage ?? 0) / 100)
                                HStack {
                                    Text(Self.status(auftrag.status))
                                    Spacer()
                                    Text(((auftrag.percentage ?? 0) > 0 ? "\((auftrag.percentage ?? 0).formatted(.number.precision(.fractionLength(1)))) % · " : "") + "noch \(Format.deutsch(auftrag.sizeLeft))")
                                        .monospacedDigit()
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            handgriffe(auftrag, erster: erster, pausiert: pausiert)
                        }
                    }
                }
                .glasZeile()
            }

            if let verlauf = hub.downloads?.history, !verlauf.isEmpty {
                Section("Zuletzt fertig") {
                    ForEach(verlauf.prefix(15), id: \.kennung) { eintrag in
                        let geklappt = eintrag.status == "Completed"
                        DownloadZeile(name: eintrag.name ?? "Download", titel: eintrag.title, unter: eintrag.subtitle, plakat: eintrag.poster, klein: true) {
                            Label {
                                Text(geklappt ? "\(Format.deutsch(eintrag.size)) · \(Format.vor(eintrag.completed))" : "Fehlgeschlagen · \(Format.vor(eintrag.completed))")
                            } icon: {
                                Image(systemName: geklappt ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                    .foregroundStyle(geklappt ? HubFarbe.gruen : HubFarbe.rot)
                            }
                            .labelStyle(.kompakt)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                .glasZeile()
            }

            if hub.downloads?.configured == false {
                LeerHinweis(titel: "SABnzbd nicht verbunden", symbol: "arrow.down.circle", text: "Der Hub findet keinen Zugang zu SABnzbd.")
                    .listRowBackground(Color.clear)
            }
        }
        .animation(.snappy, value: hub.downloads?.aufbau)
        .refreshable { await hub.ladeDownloads() }
        .task { await hub.ladeDownloads() }
        .alert("Download abbrechen?", isPresented: Binding(get: { abbrechen != nil }, set: { if !$0 { abbrechen = nil } }),
               presenting: abbrechen) { auftrag in
            Button("Download abbrechen", role: .destructive) { sende(auftrag, "delete") }
            Button("Weiterladen", role: .cancel) {}
        } message: { auftrag in
            Text(auftrag.title ?? ReleaseName(auftrag.name ?? "").titel)
        }
    }
}

extension DownloadListe {
    /// SABnzbd meldet englische Zustände.
    static func status(_ wert: String?) -> String {
        switch (wert ?? "").lowercased() {
        case "downloading": "Lädt"
        case "queued": "Wartet"
        case "paused": "Pausiert"
        case "fetching", "grabbing": "Holt Infos"
        case "verifying", "quickcheck": "Prüft"
        case "repairing": "Repariert"
        case "extracting": "Entpackt"
        case "moving", "running": "Sortiert ein"
        case "completed": "Fertig"
        case "failed": "Fehlgeschlagen"
        default: wert ?? ""
        }
    }
}

/// Ein Download mit lesbarem Titel statt Release-Namen, dazu das Plakat
/// des passenden Wunsches. Der rohe Name bleibt per langem Drücken erreichbar.
struct DownloadZeile<Unten: View>: View {
    @Environment(HubStore.self) private var hub
    let name: String
    /// Vom Server, sobald Radarr/Sonarr den Auftrag kennen.
    var titel: String?
    var unter: String?
    var plakat: String?
    var klein = false
    var menue: AnyView?
    @ViewBuilder let unten: Unten

    private func zweiteZeile(_ release: ReleaseName) -> String {
        guard let unter, !unter.isEmpty else { return release.zusatz }
        return ([unter] + release.merkmale).joined(separator: " · ")
    }

    var body: some View {
        let release = ReleaseName(name)
        let wunsch = hub.wunsch(zuRelease: name)
        let anzeige = titel ?? wunsch?.titel ?? release.titel
        let zusatz = zweiteZeile(release)
        HStack(spacing: 12) {
            Plakat(adresse: plakat.flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil } ?? wunsch?.plakat,
                   titel: anzeige, serie: release.folge != nil, breite: klein ? 30 : 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(anzeige)
                    .font(klein ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(1)
                if !zusatz.isEmpty {
                    Text(zusatz)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                unten
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            menue
            Button { UIPasteboard.general.string = name } label: { Label("Release-Namen kopieren", systemImage: "doc.on.doc") }
        } preview: {
            Text(name).font(.footnote.monospaced()).padding()
        }
    }
}

// MARK: - Qualität

struct QualitaetsListe: View {
    @Environment(HubStore.self) private var hub
    @State private var mindestens = 1080
    @State private var deutsch = true
    @State private var bereit = false

    var body: some View {
        List {
            Section {
                Picker("Mindestens", selection: $mindestens) {
                    Text("720p").tag(720)
                    Text("1080p").tag(1080)
                    Text("4K").tag(2160)
                }
                Toggle("Deutsche Tonspur verlangen", isOn: $deutsch).tint(HubFarbe.gruen)
            } header: {
                Text("Vorgaben")
            } footer: {
                Text("Titel unter diesen Vorgaben tauchen unten als Fund auf.")
            }
            .glasZeile()

            Section {
                ForEach(hub.qualitaet?.items ?? []) { fund in
                    NavigationLink(value: TitelZiel(quelle: fund.source ?? "radarr", arrId: fund.arrId ?? 0, titel: fund.title ?? "Titel")) {
                        HStack(spacing: 12) {
                            Image(systemName: fund.missing == true ? "questionmark.folder.fill" : fund.partial == true ? "circle.lefthalf.filled" : "arrow.up.circle.fill")
                                .font(.title3)
                                .foregroundStyle(fund.missing == true ? HubFarbe.rot : HubFarbe.bernstein)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(fund.title ?? "Titel").font(.subheadline.weight(.semibold))
                                Text((fund.reasons ?? []).joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .contentShape(.rect)
                    }
                }
                if let qualitaet = hub.qualitaet, qualitaet.items.isEmpty {
                    Label("Alles erfüllt deine Vorgaben.", systemImage: "checkmark.seal.fill").foregroundStyle(HubFarbe.gruen)
                }
            } header: {
                Text("Funde · \(hub.qualitaet?.summary?.findings ?? hub.qualitaet?.items.count ?? 0)")
            }
            .glasZeile()
        }
        .refreshable { await hub.ladeQualitaet(neu: true) }
        .overlay { if hub.qualitaet == nil { ProgressView() } }
        .task {
            await hub.ladeQualitaet()
            mindestens = hub.qualitaet?.settings?.minimumResolution ?? 1080
            deutsch = hub.qualitaet?.settings?.requireGerman ?? true
            bereit = true
        }
        .onChange(of: mindestens) { _, _ in speichern() }
        .onChange(of: deutsch) { _, _ in speichern() }
    }

    private func speichern() {
        guard bereit else { return }
        Task {
            if await hub.aktion("/api/media/quality/settings", methode: "PATCH",
                                body: ["minimum_resolution": mindestens, "require_german": deutsch], erfolg: "Vorgaben gespeichert.") {
                await hub.ladeQualitaet(neu: true)
            }
        }
    }
}
