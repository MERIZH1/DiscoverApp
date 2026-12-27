import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Modelle

struct DateiEintrag: Decodable, Identifiable, Hashable {
    let path: String
    let name: String
    let title: String?
    let folder: Bool
    let size: Int64?
    let modified: Int?
    let kind: String?
    let locked: Bool?
    let main: Bool?
    let writable: Bool?

    var id: String { path }
    var titel: String { title ?? name }
    var fest: Bool { locked == true }
    var ordner: String { path.split(separator: "/").dropLast().joined(separator: "/") }
    var endung: String { (name as NSString).pathExtension.lowercased() }

    enum Oeffnung { case abspielen, vorschau, keine }

    /// Was beim Antippen passiert. Nur was das iPhone kann, wird überhaupt geladen.
    var oeffnung: Oeffnung {
        if ["mp4", "m4v", "mov", "mp3", "m4a", "aac", "flac", "wav", "aif", "aiff"].contains(endung) { return .abspielen }
        if ["bild", "pdf", "text"].contains(kind ?? "") { return .vorschau }
        if ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf", "html", "htm"].contains(endung) { return .vorschau }
        return .keine
    }

    var symbol: String {
        switch kind ?? "" {
        case "ordner": "folder.fill"
        case "bild": "photo"
        case "video": "film"
        case "audio": "music.note"
        case "pdf": "doc.richtext"
        case "text": "doc.text"
        case "archiv": "doc.zipper"
        default: "doc"
        }
    }

    var farbe: Color {
        switch kind ?? "" {
        case "ordner": HubFarbe.akzent
        case "bild": HubFarbe.tuerkis
        case "video": HubFarbe.violett
        case "audio": HubFarbe.rot
        case "pdf", "text": HubFarbe.bernstein
        default: .secondary
        }
    }
}

struct DateiOrdner: Decodable {
    let path: String
    let writable: Bool?
    let entries: [DateiEintrag]
    let truncated: Bool?
    let free: Int64?
    let trash: Int?
}

struct DateiTreffer: Decodable { let entries: [DateiEintrag] }

enum DateiSortierung: String, CaseIterable {
    case name = "Name", neueste = "Neueste", groesste = "Größte"

    /// Ordner stehen immer oben.
    func sortiert(_ eintraege: [DateiEintrag]) -> [DateiEintrag] {
        eintraege.sorted { a, b in
            if a.folder != b.folder { return a.folder }
            switch self {
            case .neueste where a.modified != b.modified: return (a.modified ?? 0) > (b.modified ?? 0)
            case .groesste where a.size != b.size: return (a.size ?? 0) > (b.size ?? 0)
            default: return a.titel.localizedStandardCompare(b.titel) == .orderedAscending
            }
        }
    }
}

enum DateiWeg {
    static let eigene = "Meine Dateien"
    static let papierkorb = ".papierkorb"
    private static let erlaubt = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/")

    /// Namen dürfen alles enthalten, auch „&“, „+“ und „#“.
    static func api(_ ende: String = "", _ werte: KeyValuePairs<String, String>) -> String {
        "/api/files\(ende)?" + werte.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: erlaubt) ?? "")" }.joined(separator: "&")
    }

    /// Bei diesen Ordnern kümmern sich Radarr und Sonarr um den Bestand.
    static func verwaltet(_ pfad: String) -> Bool {
        pfad.hasPrefix("Filme/") || pfad.hasPrefix("serien/")
    }
}

/// Geladene Dateien liegen nur vorübergehend auf dem iPhone.
enum DateiAblage {
    private static var wurzel: URL { FileManager.default.temporaryDirectory.appendingPathComponent("Dateien", isDirectory: true) }
    /// Reste vom letzten Mal, einmal je App-Start.
    static let aufgeraeumt: Void = { _ = try? FileManager.default.removeItem(at: wurzel) }()

    static func neu() throws -> URL {
        _ = aufgeraeumt
        let ort = wurzel.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: ort, withIntermediateDirectories: true)
        return ort
    }

    static func weg(_ datei: URL) {
        guard datei.path.hasPrefix(wurzel.path) else { return }
        try? FileManager.default.removeItem(at: datei.deletingLastPathComponent())
    }

    /// Die Vorschau erkennt Text nur an bekannten Endungen (.nfo, .srt und .yml gehören nicht dazu).
    static func lesbar(_ datei: URL, text: Bool) -> URL {
        guard text, UTType(filenameExtension: datei.pathExtension)?.conforms(to: .text) != true else { return datei }
        let neu = datei.appendingPathExtension("txt")
        return (try? FileManager.default.moveItem(at: datei, to: neu)) == nil ? datei : neu
    }
}

// MARK: - Ordnerseite

struct DateienAnsicht: View {
    @Environment(HubStore.self) private var hub
    var pfad = ""
    var titel = "Dateien"

    @State private var werk = DateiWerk()
    @State private var ordner: DateiOrdner?
    @State private var fehler: String?
    @State private var suche = ""
    @State private var treffer: [DateiEintrag]?
    @AppStorage("gallienHub.dateienSortierung") private var sortierung = DateiSortierung.name
    @State private var modus = EditMode.inactive
    @State private var auswahl: Set<String> = []
    @State private var fotosOffen = false
    @State private var fotos: [PhotosPickerItem] = []
    @State private var dateienOffen = false
    @State private var ordnerOffen = false
    @State private var ordnerName = ""

    private var upload: DateiUpload { .gemeinsam }
    private var start: Bool { pfad.isEmpty }
    private var darfAblegen: Bool { ordner?.writable == true }
    private var eintraege: [DateiEintrag] { sortierung.sortiert(ordner?.entries ?? []) }
    private var gewaehlt: [DateiEintrag] { eintraege.filter { auswahl.contains($0.path) } }

    var body: some View {
        liste
            .toolbar { leiste }
            .safeAreaInset(edge: .bottom) { unten }
            .modifier(DateiDialoge(werk: werk))
            .refreshable { await laden() }
            .task(id: "\(werk.aenderungen)-\(upload.stand)") { await laden() }
            .task(id: suche) { await suchen() }
            .photosPicker(isPresented: $fotosOffen, selection: $fotos, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
            .onChange(of: fotos) { _, neu in
                guard !neu.isEmpty else { return }
                upload.dazu(neu.map { DateiUpload.Quelle.foto($0) }, nach: pfad, hub)
                fotos = []
            }
            .fileImporter(isPresented: $dateienOffen, allowedContentTypes: [.item], allowsMultipleSelection: true) { ergebnis in
                if case .success(let orte) = ergebnis { upload.dazu(orte.map { DateiUpload.Quelle.datei($0) }, nach: pfad, hub) }
            }
            .alert("Neuer Ordner", isPresented: $ordnerOffen) {
                TextField("Name", text: $ordnerName)
                Button("Anlegen") {
                    Task { if await hub.aktion("/api/files/folder", body: ["path": pfad, "name": ordnerName]) { await laden() } }
                }
                Button("Abbrechen", role: .cancel) {}
            }
    }

    // MARK: Teile

    private var liste: some View {
        List(selection: $auswahl) {
            if let treffer {
                Section { ForEach(treffer) { zeile($0, unter: $0.ordner.replacingOccurrences(of: "/", with: " › ")) } }.glasZeile()
            } else if ordner == nil {
                if fehler == nil { Section { ProgressView().frame(maxWidth: .infinity) }.glasZeile() }
            } else if start {
                uebersicht
            } else {
                Section { ForEach(eintraege) { zeile($0, unter: Self.angaben($0)) } }.glasZeile()
            }
        }
        .environment(\.editMode, $modus)
        .hubGrund()
        .overlay { leer }
        .navigationTitle(modus.isEditing ? (auswahl.isEmpty ? "Auswählen" : "\(auswahl.count) ausgewählt") : titel)
        .navigationBarTitleDisplayMode(start ? .large : .inline)
        .searchable(text: $suche, prompt: "Suchen")
    }

    @ViewBuilder private var uebersicht: some View {
        let alle = ordner?.entries ?? []
        Section {
            ForEach(alle.filter { $0.main == true }) { ort in
                NavigationLink { DateienAnsicht(pfad: ort.path, titel: ort.titel) } label: {
                    VerwaltungsZeile(symbol: Self.ortSymbol(ort.name), farbe: Self.ortFarbe(ort.name), titel: ort.titel, unter: "")
                }
            }
        } footer: {
            if let frei = ordner?.free { Text("\(Format.bytes(frei)) frei") }
        }
        .glasZeile()
        Section {
            NavigationLink { PapierkorbAnsicht() } label: {
                VerwaltungsZeile(symbol: "trash.fill", farbe: .gray, titel: "Papierkorb", unter: "")
                    .badge(ordner?.trash ?? 0)
            }
        }
        .glasZeile()
        let weitere = alle.filter { $0.main != true }
        if !weitere.isEmpty {
            Section {
                DisclosureGroup("Weitere Ordner") {
                    ForEach(weitere) { zeile($0, unter: "") }
                }
                .tint(.secondary)
            }
            .glasZeile()
        }
    }

    @ViewBuilder private var leer: some View {
        if let treffer, treffer.isEmpty {
            LeerHinweis(titel: "Nichts gefunden", symbol: "magnifyingglass")
        } else if ordner == nil, let fehler {
            ContentUnavailableView {
                Label(fehler, systemImage: "externaldrive.badge.exclamationmark")
            } actions: {
                ArbeitsKnopf("Nochmal versuchen") { await laden() }.buttonStyle(.glass)
            }
        } else if treffer == nil, !start, ordner?.entries.isEmpty == true {
            LeerHinweis(titel: "Noch leer", symbol: "folder")
        }
    }

    @ViewBuilder private func zeile(_ eintrag: DateiEintrag, unter: String) -> some View {
        if modus.isEditing {
            DateiEintragZeile(eintrag: eintrag, unter: unter)
                .selectionDisabled(eintrag.fest)
                .opacity(eintrag.fest ? 0.4 : 1)
        } else {
            Group {
                if eintrag.folder {
                    NavigationLink { DateienAnsicht(pfad: eintrag.path, titel: eintrag.titel) } label: {
                        HStack(spacing: 8) {
                            DateiEintragZeile(eintrag: eintrag, unter: unter)
                            knopf(eintrag)
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        Button { werk.oeffne(eintrag, hub) } label: {
                            DateiEintragZeile(eintrag: eintrag, unter: unter).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        knopf(eintrag)
                    }
                }
            }
            .contextMenu { menue(eintrag) }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !eintrag.fest {
                    Button("Löschen", systemImage: "trash") { Task { await werk.loesche([eintrag], hub) } }.tint(.red)
                    Button("Bewegen", systemImage: "folder") { werk.umzug = .init(eintraege: [eintrag]) }.tint(HubFarbe.akzent)
                }
            }
        }
    }

    /// Alles, was mit einer Datei geht, hängt sichtbar an ihrer Zeile.
    @ViewBuilder private func knopf(_ eintrag: DateiEintrag) -> some View {
        if !(eintrag.folder && eintrag.fest) {
            Menu { menue(eintrag) } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Aktionen für \(eintrag.titel)")
        }
    }

    @ViewBuilder private func menue(_ eintrag: DateiEintrag) -> some View {
        if !eintrag.folder {
            Button("Teilen", systemImage: "square.and.arrow.up") { werk.teile([eintrag], hub) }
        }
        if !eintrag.fest {
            Button("Umbenennen", systemImage: "pencil") { werk.benenneUm(eintrag) }
            Button("Bewegen", systemImage: "folder") { werk.umzug = .init(eintraege: [eintrag]) }
            Button("Löschen", systemImage: "trash", role: .destructive) { Task { await werk.loesche([eintrag], hub) } }
        }
    }

    @ToolbarContentBuilder private var leiste: some ToolbarContent {
        if modus.isEditing {
            ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { beendeAuswahl() } }
        } else if !start, treffer == nil {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Ansicht", systemImage: "ellipsis") {
                    if darfAblegen, !eintraege.isEmpty {
                        Button("Auswählen", systemImage: "checkmark.circle") { withAnimation { modus = .active } }
                    }
                    Picker("Sortieren", selection: $sortierung) {
                        ForEach(DateiSortierung.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
            }
            if darfAblegen {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Hinzufügen", systemImage: "plus") {
                        Button("Fotos und Videos", systemImage: "photo.on.rectangle") { fotosOffen = true }
                        Button("Dateien vom iPhone", systemImage: "iphone") { dateienOffen = true }
                        Button("Neuer Ordner", systemImage: "folder.badge.plus") {
                            ordnerName = ""
                            ordnerOffen = true
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var unten: some View {
        VStack(spacing: 8) {
            if upload.laeuft {
                FortschrittsKarte(titel: upload.zeile, anteil: upload.anteil) { upload.abbrechen() }
            }
            if let ladung = werk.ladung {
                FortschrittsKarte(titel: ladung.name, anteil: ladung.anteil) { werk.abbrechen() }
            }
            if let geloescht = werk.geloescht {
                HStack {
                    Text(geloescht.text).font(.subheadline).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Rückgängig") { Task { await werk.zurueck(geloescht, hub) } }
                        .font(.subheadline.weight(.semibold))
                }
                .glasKarte(radius: 20)
                .task(id: geloescht) {
                    try? await Task.sleep(for: .seconds(8))
                    if !Task.isCancelled, werk.geloescht == geloescht { werk.geloescht = nil }
                }
            }
            if modus.isEditing {
                HStack {
                    auswahlKnopf("Teilen", "square.and.arrow.up", aus: gewaehlt.contains(where: \.folder)) { werk.teile(gewaehlt, hub) }
                    auswahlKnopf("Bewegen", "folder") { werk.umzug = .init(eintraege: gewaehlt) }
                    auswahlKnopf("Löschen", "trash", farbe: HubFarbe.rot) {
                        let liste = gewaehlt
                        Task { await werk.loesche(liste, hub) }
                    }
                }
                .glasKarte(radius: 24)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .animation(.snappy, value: werk.geloescht)
        .animation(.snappy, value: upload.laeuft)
        .onChange(of: werk.aenderungen) { beendeAuswahl() }
    }

    private func auswahlKnopf(_ titel: String, _ symbol: String, farbe: Color = HubFarbe.akzent, aus: Bool = false,
                              _ aktion: @escaping () -> Void) -> some View {
        Button(action: aktion) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3)
                Text(titel).font(.caption)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(farbe)
        .disabled(auswahl.isEmpty || aus)
        .opacity(auswahl.isEmpty || aus ? 0.35 : 1)
    }

    private func beendeAuswahl() {
        withAnimation { modus = .inactive }
        auswahl = []
    }

    // MARK: Laden

    private func laden() async {
        do {
            let neu = try await hub.frisch(DateiWeg.api("", ["path": pfad]), als: DateiOrdner.self)
            withAnimation(ordner == nil ? nil : .snappy) { ordner = neu }
            fehler = nil
        } catch {
            guard !Task.isCancelled else { return }
            if !error.istAbbruch { fehler = error.localizedDescription }
            if ordner != nil { hub.melde(error) }
        }
    }

    private func suchen() async {
        let begriff = suche.trimmingCharacters(in: .whitespaces)
        guard begriff.count > 1 else {
            treffer = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        do {
            let antwort = try await hub.frisch(DateiWeg.api("/search", ["q": begriff, "path": pfad]), als: DateiTreffer.self)
            if !Task.isCancelled { treffer = antwort.entries }
        } catch {
            if !Task.isCancelled { hub.melde(error) }
        }
    }

    private static func angaben(_ eintrag: DateiEintrag) -> String {
        guard !eintrag.folder else { return "" }
        let datum = eintrag.modified.map {
            Date(timeIntervalSince1970: TimeInterval($0)).formatted(date: .abbreviated, time: .omitted)
        }
        return [Format.bytes(eintrag.size), datum].compactMap { $0 }.joined(separator: " · ")
    }

    private static func ortSymbol(_ name: String) -> String {
        switch name {
        case "Filme": "film"
        case "serien": "tv"
        case "musik": "music.note"
        case "downloads": "arrow.down.circle"
        default: "folder.fill"
        }
    }

    private static func ortFarbe(_ name: String) -> Color {
        switch name {
        case "Filme": HubFarbe.violett
        case "serien": HubFarbe.tuerkis
        case "musik": HubFarbe.rot
        case "downloads": HubFarbe.gruen
        default: HubFarbe.akzent
        }
    }
}

// MARK: - Bausteine

struct DateiEintragZeile: View {
    let eintrag: DateiEintrag
    let unter: String

    var body: some View {
        HStack(spacing: 12) {
            DateiBild(eintrag: eintrag)
            VStack(alignment: .leading, spacing: 2) {
                Text(eintrag.titel).font(.body).lineLimit(2).multilineTextAlignment(.leading)
                if !unter.isEmpty {
                    Text(unter).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }
}

/// Symbol der Dateiart, bei Bildern das Bild selbst.
struct DateiBild: View {
    @Environment(HubStore.self) private var hub
    let eintrag: DateiEintrag
    @State private var bild: UIImage?

    var body: some View {
        ZStack {
            if let bild {
                Image(uiImage: bild).resizable().scaledToFill()
            } else {
                Image(systemName: eintrag.symbol).font(.title3).foregroundStyle(eintrag.farbe)
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(.rect(cornerRadius: 8))
        .task(id: "\(eintrag.path)-\(eintrag.modified ?? 0)") {
            guard eintrag.kind == "bild", !hub.demo else { return }
            bild = await BildLader.gemeinsam.bild(eintrag, hub)
        }
    }
}

/// Lädt kleine Vorschaubilder, höchstens drei auf einmal.
@MainActor
final class BildLader {
    static let gemeinsam = BildLader()
    private let speicher = NSCache<NSString, UIImage>()
    private var laufend = 0

    func bild(_ eintrag: DateiEintrag, _ hub: HubStore) async -> UIImage? {
        let schluessel = "\(eintrag.path)-\(eintrag.modified ?? 0)" as NSString
        if let da = speicher.object(forKey: schluessel) { return da }
        while laufend >= 3 {
            try? await Task.sleep(for: .milliseconds(60))
            if Task.isCancelled { return nil }
        }
        laufend += 1
        defer { laufend -= 1 }
        guard let daten = try? await hub.rohdaten(DateiWeg.api("/thumb", ["path": eintrag.path])),
              let bild = UIImage(data: daten) else { return nil }
        speicher.setObject(bild, forKey: schluessel)
        return bild
    }
}

struct FortschrittsKarte: View {
    let titel: String
    let anteil: Double
    let abbrechen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(titel).font(.subheadline).lineLimit(1).truncationMode(.middle)
                ProgressView(value: min(max(anteil, 0), 1)).tint(HubFarbe.akzent)
            }
            Button(action: abbrechen) {
                Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Abbrechen")
        }
        .glasKarte(radius: 20)
    }
}

// MARK: - Papierkorb

struct PapierkorbAnsicht: View {
    struct Stand: Decodable {
        struct Eintrag: Decodable, Identifiable {
            let id: String
            let name: String
            let size: Int64?
            let daysLeft: Int?
            let kind: String?
        }
        let entries: [Eintrag]
    }

    @Environment(HubStore.self) private var hub
    @State private var stand: Stand?
    @State private var fehler: String?
    @State private var leeren = false
    @State private var einzeln: Stand.Eintrag?

    var body: some View {
        List {
            if let stand {
                Section {
                    ForEach(stand.entries) { eintrag in
                        HStack(spacing: 12) {
                            Image(systemName: eintrag.kind == "ordner" ? "folder.fill" : "doc")
                                .font(.title3).foregroundStyle(.secondary).frame(width: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(eintrag.name).lineLimit(2)
                                Text("\(Format.bytes(eintrag.size)) · noch \(eintrag.daysLeft ?? 0) \(eintrag.daysLeft == 1 ? "Tag" : "Tage")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            ArbeitsKnopf("Zurückholen", stil: .anstelle) {
                                if await hub.aktion("/api/files/trash/restore", body: ["ids": [eintrag.id]]) { await laden() }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.glass)
                        }
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Löschen", systemImage: "trash") { einzeln = eintrag }.tint(.red)
                        }
                        .contextMenu {
                            Button("Endgültig löschen", systemImage: "trash", role: .destructive) { einzeln = eintrag }
                        }
                    }
                }
                .glasZeile()
            } else if fehler == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }.glasZeile()
            }
        }
        .hubGrund()
        .overlay {
            if let fehler, stand == nil {
                LeerHinweis(titel: fehler, symbol: "externaldrive.badge.exclamationmark")
            } else if stand?.entries.isEmpty == true {
                LeerHinweis(titel: "Der Papierkorb ist leer", symbol: "trash")
            }
        }
        .navigationTitle("Papierkorb")
        .kleinerTitel()
        .toolbar {
            if stand?.entries.isEmpty == false {
                ToolbarItem(placement: .topBarTrailing) { Button("Leeren", role: .destructive) { leeren = true } }
            }
        }
        .task { await laden() }
        .refreshable { await laden() }
        .alert("Papierkorb leeren?", isPresented: $leeren) {
            Button("Leeren", role: .destructive) { entferne(stand?.entries.map(\.id) ?? []) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Das lässt sich nicht rückgängig machen.")
        }
        .alert("„\(einzeln?.name ?? "")“ endgültig löschen?",
               isPresented: Binding(get: { einzeln != nil }, set: { if !$0 { einzeln = nil } }), presenting: einzeln) { eintrag in
            Button("Löschen", role: .destructive) { entferne([eintrag.id]) }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text("Das lässt sich nicht rückgängig machen.")
        }
    }

    /// Nur, was auf dem Bildschirm steht. Später Gelöschtes bleibt liegen.
    private func entferne(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        Task { if await hub.aktion("/api/files/trash/empty", body: ["ids": ids]) { await laden() } }
    }

    private func laden() async {
        do {
            let neu = try await hub.frisch("/api/files/trash", als: Stand.self)
            withAnimation(stand == nil ? nil : .snappy) { stand = neu }
            fehler = nil
        } catch {
            if !Task.isCancelled { fehler = error.localizedDescription }
        }
    }
}

// MARK: - Bewegen

/// „Wohin?“ — dieselben Ordner wie sonst, unten ein Knopf.
struct OrdnerWahl: View {
    @Environment(\.dismiss) private var schliessen
    let eintraege: [DateiEintrag]
    let bewegen: (String) async -> Bool

    var body: some View {
        NavigationStack {
            OrdnerWahlSeite(pfad: "", titel: "Wohin?", eintraege: eintraege, schliessen: { schliessen() }) { ziel in
                if await bewegen(ziel) { schliessen() }
            }
        }
    }
}

private struct OrdnerWahlSeite: View {
    @Environment(HubStore.self) private var hub
    let pfad: String
    let titel: String
    let eintraege: [DateiEintrag]
    let schliessen: () -> Void
    let bewegen: (String) async -> Void

    @State private var ordner: DateiOrdner?
    @State private var fehler: String?
    @State private var neu = false
    @State private var name = ""

    private var ziele: [DateiEintrag] {
        let eigene = Set(eintraege.map(\.path))
        return DateiSortierung.name.sortiert((ordner?.entries ?? []).filter {
            $0.folder && !eigene.contains($0.path) && (!pfad.isEmpty || $0.writable == true)
        })
    }
    /// Dort liegt schon alles? Dann gibt es nichts zu bewegen.
    private var hierher: Bool { ordner?.writable == true && eintraege.contains { $0.ordner != pfad } }

    var body: some View {
        List {
            if ordner != nil {
                Section {
                    ForEach(pfad.isEmpty ? (ordner?.entries ?? []).filter { $0.writable == true } : ziele) { ziel in
                        NavigationLink {
                            OrdnerWahlSeite(pfad: ziel.path, titel: ziel.titel, eintraege: eintraege, schliessen: schliessen, bewegen: bewegen)
                        } label: {
                            DateiEintragZeile(eintrag: ziel, unter: "")
                        }
                    }
                }
                .glasZeile()
            } else if let fehler {
                Section { Text(fehler).foregroundStyle(.secondary) }.glasZeile()
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }.glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle(titel)
        .kleinerTitel()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if pfad.isEmpty { Button("Abbrechen", action: schliessen) }
            }
            if ordner?.writable == true {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Neuer Ordner", systemImage: "folder.badge.plus") {
                        name = ""
                        neu = true
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if hierher {
                ArbeitsKnopf(stil: .anstelle) { await bewegen(pfad) } label: {
                    Text("Hierher bewegen").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
        }
        .alert("Neuer Ordner", isPresented: $neu) {
            TextField("Name", text: $name)
            Button("Anlegen") {
                Task { if await hub.aktion("/api/files/folder", body: ["path": pfad, "name": name]) { await laden() } }
            }
            Button("Abbrechen", role: .cancel) {}
        }
        .task { await laden() }
    }

    private func laden() async {
        do {
            ordner = try await hub.frisch(DateiWeg.api("", ["path": pfad]), als: DateiOrdner.self)
        } catch {
            if !Task.isCancelled { fehler = error.localizedDescription }
        }
    }
}
