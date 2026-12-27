import SwiftUI

// MARK: - Modelle

enum Zeitpunkt {
    /// ISO-8601 aus Sonarr, Radarr und dem Hub — mit und ohne Sekundenbruch.
    static func lesen(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime]
        if let zeit = format.date(from: text) { return zeit }
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.date(from: text)
    }
}

struct Wiedergaben: Decodable {
    let available: Bool?
    let sessions: [Wiedergabe]?
}

/// Eine laufende Wiedergabe in Jellyfin.
struct Wiedergabe: Decodable, Identifiable, Hashable {
    struct Umwandlung: Decodable, Hashable {
        let video: String?
        let audio: String?
        let hardware: String?
        let bitrate: Int?
        let reasons: [String]?
    }

    struct Ziel: Decodable, Hashable {
        let source: String
        let arrId: Int
    }

    let id: String
    let user: String?
    let device: String?
    let client: String?
    let kind: String?
    let title: String?
    let subtitle: String?
    let poster: String?
    let target: Ziel?
    let progress: Double?
    let paused: Bool?
    let endsAt: String?
    let method: String?
    /// Navidrome-Wiedergaben lassen sich vom Hub aus nicht beenden.
    let stoppable: Bool?
    let transcode: Umwandlung?

    var plakat: URL? { poster.flatMap(URL.init(string:)) }
    var ende: Date? { Zeitpunkt.lesen(endsAt) }
    var pausiert: Bool { paused == true }
    var titelZiel: TitelZiel? {
        target.map { TitelZiel(quelle: $0.source, arrId: $0.arrId, titel: title ?? "") }
    }
}

struct Aufraeumen: Decodable {
    struct Eintrag: Decodable, Identifiable, Hashable {
        let source: String
        let arrId: Int
        let tmdbId: Int
        let mediaType: String
        let title: String
        let year: Int?
        let sizeBytes: Int64
        let poster: String?
        let watchedBy: [String]?
        let startedBy: [String]?
        let lastPlayed: String?
        let inJellyfin: Bool?
        let added: String?
        let suggestion: String?

        var id: String { "\(source)-\(arrId)" }
        var plakat: URL? { poster.flatMap(URL.init(string:)) }
        var istSerie: Bool { mediaType == "tv" }
        var ziel: TitelZiel { TitelZiel(quelle: source, arrId: arrId, titel: title) }

        var grund: String {
            let gesehen = watchedBy ?? []
            let schauen = startedBy ?? []
            if suggestion == "watched" { return "Gesehen von \(gesehen.joined(separator: ", "))" }
            if suggestion == "stale" {
                if let seit = Zeitpunkt.lesen(added) {
                    let monate = Calendar.current.dateComponents([.month], from: seit, to: .now).month ?? 0
                    return "Seit \(monate) Monaten da, niemand hat reingeschaut"
                }
                return "Lange da, niemand hat reingeschaut"
            }
            if !schauen.isEmpty { return "\(schauen.joined(separator: ", ")) \(schauen.count == 1 ? "schaut" : "schauen") noch" }
            if inJellyfin == false { return "Noch nicht in Jellyfin" }
            return "Noch ungesehen"
        }
    }

    struct Summe: Decodable {
        let totalBytes: Int64
        let suggestedBytes: Int64
        let suggested: Int
    }

    let users: [String]?
    let items: [Eintrag]
    let summary: Summe?
}

struct Kalender: Decodable {
    let items: [Termin]
}

/// Eine angekündigte Folge oder ein Film-Erscheinungstermin.
struct Termin: Decodable, Identifiable, Hashable {
    let date: String
    let kind: String?
    let title: String?
    let subtitle: String?
    let premiere: Bool?
    let hasFile: Bool?
    let source: String
    let arrId: Int
    let poster: String?

    var id: String { "\(source)-\(arrId)-\(date)-\(subtitle ?? "")" }
    var zeit: Date? { Zeitpunkt.lesen(date) }
    var plakat: URL? { poster.flatMap(URL.init(string:)) }
    var istFolge: Bool { kind == "episode" }
    var ziel: TitelZiel { TitelZiel(quelle: source, arrId: arrId, titel: title ?? "") }
}

struct MedienMelden: Decodable {
    let enabled: Bool
    let configured: Bool
}

struct KalenderZiel: Hashable {}
struct AufraeumenZiel: Hashable {}

// MARK: - Läuft gerade

struct LaeuftGeradeAbschnitt: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AbschnittsTitel(titel: "Läuft gerade")
            VStack(spacing: 10) {
                ForEach(hub.wiedergaben) { WiedergabeKarte(wiedergabe: $0) }
            }
        }
    }
}

struct WiedergabeKarte: View {
    @Environment(HubStore.self) private var hub
    let wiedergabe: Wiedergabe
    @State private var stoppen = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let ziel = wiedergabe.titelZiel {
                NavigationLink(value: ziel) { inhalt }
                    .buttonStyle(.druck)
            } else {
                inhalt
            }
            if hub.istAdmin, wiedergabe.stoppable != false {
                Button { stoppen = true } label: {
                    Image(systemName: "stop.fill")
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Wiedergabe beenden")
            }
        }
        .glasKarte()
        .confirmationDialog("Wiedergabe von \(wiedergabe.user ?? "dieser Person") beenden?", isPresented: $stoppen, titleVisibility: .visible) {
            Button("Beenden", role: .destructive) {
                Task {
                    if await hub.aktion("/api/media/now-playing/\(wiedergabe.id)/stop", erfolg: "Wiedergabe beendet.") {
                        await hub.ladeWiedergaben()
                    }
                }
            }
        } message: {
            Text("Auf \(wiedergabe.device ?? "dem Gerät") stoppt „\(wiedergabe.title ?? "")“ sofort.")
        }
    }

    private var inhalt: some View {
        HStack(alignment: .top, spacing: 12) {
            Plakat(adresse: wiedergabe.plakat, titel: wiedergabe.title ?? "", serie: wiedergabe.kind == "episode", breite: 52,
                   symbol: wiedergabe.kind == "audio" ? "music.note" : nil)
            VStack(alignment: .leading, spacing: 5) {
                Text(wiedergabe.title ?? "Unbekannt")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let unter = wiedergabe.subtitle, !unter.isEmpty {
                    Text(unter)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Label("\(wiedergabe.user ?? "Jemand") · \(wiedergabe.device ?? wiedergabe.client ?? "Gerät")",
                      systemImage: wiedergabe.pausiert ? "pause.fill" : "play.fill")
                    .labelStyle(.kompakt)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let anteil = wiedergabe.progress {
                    ProgressView(value: min(max(anteil / 100, 0), 1))
                        .tint(wiedergabe.pausiert ? Color.secondary : HubFarbe.akzent)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    WiedergabeArt(wiedergabe: wiedergabe)
                    Spacer(minLength: 0)
                    if let ende = wiedergabe.ende, !wiedergabe.pausiert {
                        Text("bis \(ende.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if wiedergabe.method == "Transcode", let gruende = wiedergabe.transcode?.reasons, !gruende.isEmpty {
                    Text(gruende.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(.rect)
    }
}

/// Direkt abgespielt oder vom Server umgewandelt — und warum.
struct WiedergabeArt: View {
    let wiedergabe: Wiedergabe

    var body: some View {
        switch wiedergabe.method {
        case "Transcode":
            VStack(alignment: .leading, spacing: 2) {
                Label(wiedergabe.transcode?.hardware.map { "Umwandlung · \($0.uppercased())" } ?? "Umwandlung ohne Grafikchip",
                      systemImage: "cpu")
                    .labelStyle(.kompakt)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(HubFarbe.bernstein)
            }
        case "DirectStream":
            Label("Direkt, nur umverpackt", systemImage: "shippingbox")
                .labelStyle(.kompakt)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(HubFarbe.tuerkis)
        default:
            Label("Direkt", systemImage: "checkmark.seal.fill")
                .labelStyle(.kompakt)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(HubFarbe.gruen)
        }
    }
}

// MARK: - Demnächst

struct DemnaechstRegal: View {
    @Environment(HubStore.self) private var hub

    struct Kachel: Identifiable {
        let termin: Termin
        var anzahl: Int
        var id: String { termin.id }
    }

    /// Je Titel und Tag nur ein Plakat — drei Folgen am selben Abend sind eine Kachel.
    static func eintraege(_ termine: [Termin]) -> [Kachel] {
        let heute = Calendar.current.startOfDay(for: .now)
        var gesehen: [String: Int] = [:]
        var liste: [Kachel] = []
        for termin in termine {
            guard let zeit = termin.zeit, zeit >= heute else { continue }
            let schluessel = "\(termin.source)-\(termin.arrId)-\(Calendar.current.startOfDay(for: zeit).timeIntervalSince1970)"
            if let stelle = gesehen[schluessel] {
                liste[stelle].anzahl += 1
            } else {
                gesehen[schluessel] = liste.count
                liste.append(Kachel(termin: termin, anzahl: 1))
            }
        }
        return Array(liste.prefix(14))
    }

    var body: some View {
        let eintraege = Self.eintraege(hub.termine)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                AbschnittsTitel(titel: "Demnächst")
                Spacer()
                Button("Kalender") { hub.startPfad.append(KalenderZiel()) }
                    .font(.subheadline.weight(.semibold))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(eintraege) { eintrag in
                        NavigationLink(value: eintrag.termin.ziel) {
                            VStack(alignment: .leading, spacing: 6) {
                                Plakat(adresse: eintrag.termin.plakat, titel: eintrag.termin.title ?? "", serie: eintrag.termin.istFolge, breite: 104)
                                Text(eintrag.termin.title ?? "")
                                    .font(.footnote.weight(.semibold))
                                    .lineLimit(1)
                                Text(Self.unterzeile(eintrag.termin, anzahl: eintrag.anzahl))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(eintrag.termin.premiere == true ? HubFarbe.violett : HubFarbe.akzent)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .frame(width: 104, alignment: .leading)
                        }
                        .buttonStyle(.druck)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }

    static func unterzeile(_ termin: Termin, anzahl: Int) -> String {
        let tag = termin.zeit.map(KalenderAnsicht.kurzerTag) ?? ""
        if !termin.istFolge { return "\(tag) · \(termin.subtitle ?? "")" }
        if termin.premiere == true { return "\(tag) · Neue Staffel" }
        return anzahl > 1 ? "\(tag) · \(anzahl) Folgen" : tag
    }
}

struct KalenderAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var geladen = false

    private struct Tag: Identifiable {
        let tag: Date
        let termine: [Termin]
        var id: Date { tag }
    }

    private var tage: [Tag] {
        let kalender = Calendar.current
        let heute = kalender.startOfDay(for: .now)
        var gruppen: [Date: [Termin]] = [:]
        for termin in hub.termine {
            guard let zeit = termin.zeit, zeit >= heute else { continue }
            gruppen[kalender.startOfDay(for: zeit), default: []].append(termin)
        }
        return gruppen.keys.sorted().map { tag in
            Tag(tag: tag, termine: (gruppen[tag] ?? []).sorted { ($0.zeit ?? .distantPast) < ($1.zeit ?? .distantPast) })
        }
    }

    var body: some View {
        List {
            ForEach(tage) { tag in
                Section(Self.langerTag(tag.tag)) {
                    ForEach(tag.termine) { termin in
                        NavigationLink {
                            TitelDetail(ziel: termin.ziel)
                        } label: {
                            TerminZeile(termin: termin)
                        }
                    }
                }
                .glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Demnächst")
        .overlay {
            if tage.isEmpty {
                if geladen {
                    LeerHinweis(titel: "Nichts angekündigt", symbol: "calendar",
                                text: "In den nächsten 30 Tagen erscheint nichts, was Sonarr oder Radarr beobachten.")
                } else {
                    ProgressView()
                }
            }
        }
        .task {
            await hub.ladeTermine()
            geladen = true
        }
        .refreshable { await hub.ladeTermine() }
    }

    static func langerTag(_ tag: Date) -> String {
        let kalender = Calendar.current
        if kalender.isDateInToday(tag) { return "Heute" }
        if kalender.isDateInTomorrow(tag) { return "Morgen" }
        return tag.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    static func kurzerTag(_ zeit: Date) -> String {
        let kalender = Calendar.current
        if kalender.isDateInToday(zeit) { return "Heute" }
        if kalender.isDateInTomorrow(zeit) { return "Morgen" }
        if let tage = kalender.dateComponents([.day], from: kalender.startOfDay(for: .now), to: kalender.startOfDay(for: zeit)).day, tage < 7 {
            return zeit.formatted(.dateTime.weekday(.abbreviated))
        }
        return zeit.formatted(.dateTime.day().month(.abbreviated))
    }
}

struct TerminZeile: View {
    let termin: Termin

    var body: some View {
        HStack(spacing: 12) {
            Plakat(adresse: termin.plakat, titel: termin.title ?? "", serie: termin.istFolge, breite: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(termin.title ?? "")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(termin.subtitle ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                if termin.istFolge, let zeit = termin.zeit {
                    Text(zeit.formatted(date: .omitted, time: .shortened))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if termin.hasFile == true {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(HubFarbe.gruen)
                        .accessibilityLabel("Schon da")
                } else if termin.premiere == true {
                    Text("Neue Staffel")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(HubFarbe.violett)
                }
            }
        }
    }
}

// MARK: - Speicher aufräumen

struct AufraeumenAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var daten: Aufraeumen?
    @State private var fehler: String?
    @State private var filter = "vorschlaege"
    @State private var loeschen: Aufraeumen.Eintrag?
    @State private var entfernt: Set<String> = []

    private var eintraege: [Aufraeumen.Eintrag] {
        let alle = (daten?.items ?? []).filter { !entfernt.contains($0.id) }
        switch filter {
        case "vorschlaege": return alle.filter { $0.suggestion != nil }
        case "filme": return alle.filter { !$0.istSerie }.sorted { $0.sizeBytes > $1.sizeBytes }
        case "serien": return alle.filter(\.istSerie).sorted { $0.sizeBytes > $1.sizeBytes }
        default: return alle.sorted { $0.sizeBytes > $1.sizeBytes }
        }
    }

    var body: some View {
        List {
            if let summe = daten?.summary {
                let frei = (daten?.items ?? []).filter { entfernt.contains($0.id) }.reduce(Int64(0)) { $0 + $1.sizeBytes }
                Section {
                    HStack(spacing: 18) {
                        Kennzahl(wert: Format.bytes(max(summe.suggestedBytes - frei, 0)), titel: "können weg")
                        Kennzahl(wert: Format.bytes(summe.totalBytes - frei), titel: "Mediathek")
                        if frei > 0 { Kennzahl(wert: Format.bytes(frei), titel: "frei gemacht") }
                    }
                    .padding(.vertical, 6)
                } footer: {
                    Text("Vorgeschlagen wird, was alle zu Ende gesehen haben oder seit vier Monaten niemand.")
                }
                .glasZeile()

                Section {
                    Picker("Filter", selection: $filter) {
                        Text("Vorschläge").tag("vorschlaege")
                        Text("Alle").tag("alle")
                        Text("Filme").tag("filme")
                        Text("Serien").tag("serien")
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                Section {
                    ForEach(eintraege) { eintrag in
                        NavigationLink {
                            TitelDetail(ziel: eintrag.ziel)
                        } label: {
                            AufraeumZeile(eintrag: eintrag)
                        }
                        // Ohne „destructive“: Sonst verschwindet die Zeile schon vor der Rückfrage.
                        .swipeActions(edge: .trailing) {
                            Button("Löschen", systemImage: "trash") { loeschen = eintrag }.tint(.red)
                        }
                        .contextMenu {
                            Button(role: .destructive) { loeschen = eintrag } label: {
                                Label("Samt Dateien löschen", systemImage: "trash")
                            }
                        }
                    }
                }
                .glasZeile()
            }
        }
        .animation(.snappy, value: filter)
        .hubGrund()
        .navigationTitle("Speicher aufräumen")
        .overlay {
            if daten == nil {
                if let fehler {
                    LeerHinweis(titel: "Nicht erreichbar", symbol: "externaldrive.badge.exclamationmark", text: fehler)
                } else {
                    ProgressView()
                }
            } else if eintraege.isEmpty {
                LeerHinweis(titel: filter == "vorschlaege" ? "Nichts vorzuschlagen" : "Leer", symbol: "sparkles",
                            text: filter == "vorschlaege" ? "Alles, was da liegt, schaut gerade jemand – oder es ist noch frisch." : "Hier liegt nichts.")
            }
        }
        .task { await laden() }
        .refreshable { await laden() }
        .confirmationDialog("„\(loeschen?.title ?? "")“ löschen?",
                            isPresented: Binding(get: { loeschen != nil }, set: { if !$0 { loeschen = nil } }),
                            titleVisibility: .visible, presenting: loeschen) { eintrag in
            Button("Samt allen Dateien löschen", role: .destructive) {
                Task { await entferne(eintrag) }
            }
        } message: { eintrag in
            Text("Entfernt \(eintrag.istSerie ? "die Serie" : "den Film") aus \(eintrag.source == "radarr" ? "Radarr" : "Sonarr") und löscht \(Format.bytes(eintrag.sizeBytes)) von der Platte. Das lässt sich nicht rückgängig machen.")
        }
    }

    private func laden() async {
        do {
            daten = try await hub.laden("/api/media/cleanup")
            fehler = nil
        } catch {
            if !error.istAbbruch { fehler = error.localizedDescription }
        }
    }

    private func entferne(_ eintrag: Aufraeumen.Eintrag) async {
        let geklappt = await hub.aktion("/api/media/library/\(eintrag.source)/\(eintrag.arrId)/delete",
                                        body: ["title": eintrag.title, "tmdb_id": eintrag.tmdbId, "media_type": eintrag.mediaType])
        if geklappt {
            withAnimation { _ = entfernt.insert(eintrag.id) }
            await hub.ladeMedien(neu: true)
        }
    }
}

struct AufraeumZeile: View {
    let eintrag: Aufraeumen.Eintrag

    var body: some View {
        HStack(spacing: 12) {
            Plakat(adresse: eintrag.plakat, titel: eintrag.title, serie: eintrag.istSerie, breite: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(eintrag.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(eintrag.grund)
                    .font(.caption)
                    .foregroundStyle(eintrag.suggestion == nil ? Color.secondary : HubFarbe.gruen)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Text(Format.bytes(eintrag.sizeBytes))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Einstellungen

/// Schalter: Mitteilung, sobald ein Wunsch oder eine neue Folge da ist.
struct MedienMeldenSchalter: View {
    @Environment(HubStore.self) private var hub
    @State private var an: Bool?

    var body: some View {
        Toggle("Neue Folgen und Filme melden", isOn: Binding(
            get: { an ?? true },
            set: { neu in
                an = neu
                Task { await hub.aktion("/api/media/notify", methode: "PATCH", body: ["enabled": neu]) }
            }
        ))
        .disabled(an == nil)
        .task {
            if let stand: MedienMelden = try? await hub.laden("/api/media/notify") { an = stand.enabled }
        }
    }
}
