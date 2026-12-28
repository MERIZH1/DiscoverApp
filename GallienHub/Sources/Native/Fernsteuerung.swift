import SwiftUI

// Volle Kontrolle von unterwegs: Einstellungen eines Dienstes ändern, aus
// Sicherungen wiederherstellen, Plattenzustand und Sicherheit. Alles läuft
// über den Server-Helfer — mit Sicherung vorher und Rückweg, falls etwas
// nicht startet.

// MARK: - Modelle

struct DienstEinstellungen: Decodable {
    struct Variable: Decodable {
        let key: String
        let value: String?
        let secret: Bool?
        let empty: Bool?
    }
    struct Aenderung: Decodable {
        let ts: Int?
        let backup: String?
        let fields: [String]?
    }
    let file: String?
    let service: String?
    let displayName: String?
    let editable: Bool?
    let reason: String?
    let hash: String?
    let image: String?
    let build: Bool?
    let restart: String?
    let environment: [Variable]?
    let envEditable: Bool?
    let envReason: String?
    let envFiles: [String]?
    let ports: [String]?
    let portsEditable: Bool?
    let portsReason: String?
    let networkMode: String?
    let volumes: [String]?
    let lastEdit: Aenderung?
    let `protected`: Bool?
    let block: String?
    let blockEditable: Bool?
    let blockReason: String?
}

struct AuftragStart: Decodable {
    let ok: Bool?
    let id: String?
    let message: String?
}

struct Wiederherstellung: Decodable {
    struct Punkt: Decodable, Identifiable, Hashable {
        let id: String
        let app: String?
        let group: String?
        let date: String?
        let safety: Bool?
        let size: Int64?
        let modified: Int?
        let container: String?
        let restorable: Bool?
        let copies: [String]?
    }
    struct Spiegel: Decodable {
        let checked: Int?
        let error: String?
        let single: [String]?
        let ssdBytes: Int64?
        let ssdFiles: Int?
    }
    let points: [Punkt]?
    let ready: Bool?
    let mirror: Spiegel?
}

struct PlattenZustand: Decodable {
    struct Platte: Decodable, Identifiable {
        let name: String
        let model: String?
        let size: Int64?
        let transport: String?
        let rotational: Bool?
        let mounts: [String]?
        let ioErrors24h: Int?
        let fsErrors: Int?
        let examples: [String]?
        let smart: Bool?
        let smartFailed: Bool?
        let temp: Double?
        let tempLimit: Double?
        let powerOnHours: Int?
        let state: String?
        let problems: [String]?
        var id: String { name }
    }
    let disks: [Platte]?
}

struct SicherheitsLage: Decodable {
    struct Anmeldung: Decodable, Identifiable, Hashable {
        let ts: String?
        let ok: Bool?
        let user: String?
        let ip: String?
        let source: String?
        let intern: Bool?
        let at: Int?
        var id: String { "\(source ?? "")\(ts ?? "")\(ip ?? "")\(user ?? "")" }

        enum CodingKeys: String, CodingKey {
            case ts, ok, user, ip, source, at
            case intern = "internal"
        }
    }
    struct Fehlversuche: Decodable {
        let authentik: Int?
        let ssh: Int?
    }
    struct Geraet: Decodable, Identifiable {
        let ip: String
        let host: String?
        let online: Bool?
        let known: Bool?
        let firstSeen: Int?
        let lastSeen: Int?
        var id: String { ip }
    }
    let available: Bool?
    let checked: Int?
    let authentikAvailable: Bool?
    let logins: [Anmeldung]?
    let failed24h: Fehlversuche?
    let devices: [Geraet]?
}

// MARK: - Auftrag verfolgen

/// Wartet, bis der Server-Helfer den Auftrag erledigt hat, und liefert sein Ergebnis.
@MainActor
enum HostAuftrag {
    static func starte(_ hub: HubStore, _ pfad: String, methode: String = "POST", body: [String: Any]) async -> String? {
        do {
            let antwort = try await hub.senden(pfad, methode: methode, body: body, als: AuftragStart.self)
            if let text = antwort.message { hub.zeige(text) }
            return antwort.id
        } catch {
            hub.melde(error)
            return nil
        }
    }

    /// `ok` bleibt leer, wenn sich nicht mehr sagen lässt, wie es ausging. `nil` nur, wenn niemand mehr wartet.
    static func ergebnis(_ hub: HubStore, id: String, hoechstens: Duration = .seconds(1_200)) async -> HostUebersicht.Auftrag? {
        func unklar(_ text: String) -> HostUebersicht.Auftrag {
            HostUebersicht.Auftrag(id: id, task: nil, arg: nil, by: nil, started: nil, ts: nil, ok: nil, output: text, finished: nil)
        }
        let ende = ContinuousClock.now + hoechstens
        var ohneSpur = 0
        while ContinuousClock.now < ende, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            // Bei Änderungen am Hub selbst ist er kurz weg — einfach weiter fragen.
            guard let stand = try? await hub.frisch("/api/host", als: HostUebersicht.self) else { continue }
            if let letzte = stand.last, letzte.id == id { return letzte }
            if stand.running?.id == id {
                ohneSpur = 0
                continue
            }
            // Der Server merkt sich nur das letzte Ergebnis.
            ohneSpur += 1
            if ohneSpur >= 5 { return unklar("Fertig, aber inzwischen lief schon die nächste Aufgabe. Das Ergebnis ist nicht mehr da.") }
        }
        return Task.isCancelled ? nil : unklar("Das dauert länger als gedacht. Der Server arbeitet weiter.")
    }
}

/// Ergebnis eines Server-Auftrags als Abschnitt.
struct AuftragsErgebnis: View {
    let auftrag: HostUebersicht.Auftrag

    var body: some View {
        Section {
            Label(auftrag.ok == true ? "Erledigt" : auftrag.ok == false ? "Nicht geklappt" : "Ausgang unbekannt",
                  systemImage: auftrag.ok == true ? "checkmark.circle.fill" : auftrag.ok == false ? "exclamationmark.triangle.fill" : "questionmark.circle.fill")
                .foregroundStyle(auftrag.ok == true ? HubFarbe.gruen : auftrag.ok == false ? HubFarbe.bernstein : Color.secondary)
                .font(.subheadline.weight(.semibold))
            if let text = auftrag.output, !text.isEmpty {
                Text(text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Ergebnis")
        }
        .glasZeile()
    }
}

// MARK: - Dienst-Einstellungen

struct DienstEinstellungenAnsicht: View {
    @Environment(HubStore.self) private var hub
    let name: String
    let titel: String

    private struct Zeile: Identifiable {
        let id = UUID()
        var key: String
        var value: String
        var geheim: Bool
        /// Unveränderter verdeckter Wert — der Hub setzt ihn selbst wieder ein.
        var behalten: Bool
        var leer: Bool
    }

    private struct PortZeile: Identifiable {
        let id = UUID()
        var wert: String
    }

    @State private var stand: DienstEinstellungen?
    @State private var fehler: String?
    @State private var image = ""
    @State private var neustart = ""
    @State private var variablen: [Zeile] = []
    @State private var ports: [PortZeile] = []
    @State private var fragen = false
    @State private var zuruecknehmen = false
    @State private var entfernen = false
    @State private var entfernt = false
    @State private var arbeit: String?
    @State private var ergebnis: HostUebersicht.Auftrag?

    private static let regeln = ["unless-stopped", "always", "on-failure", "no"]

    private var geaendert: Bool {
        guard let stand else { return false }
        if image.trimmingCharacters(in: .whitespaces) != (stand.image ?? "") { return true }
        if !neustart.isEmpty, neustart != (stand.restart ?? "") { return true }
        if ports.map({ $0.wert.trimmingCharacters(in: .whitespaces) }).filter({ !$0.isEmpty }) != (stand.ports ?? []) { return true }
        let alt = (stand.environment ?? []).map { "\($0.key)=\($0.value ?? "")\($0.secret == true ? "•" : "")" }
        let neu = variablen.filter { !$0.key.isEmpty }.map { "\($0.key)=\($0.behalten ? "" : $0.value)\($0.behalten ? "•" : "")" }
        return alt != neu
    }

    var body: some View {
        List {
            if entfernt {
                if let ergebnis { AuftragsErgebnis(auftrag: ergebnis) }
                Section {
                    NavigationLink { AenderungenAnsicht() } label: { Label("Letzte Änderungen", systemImage: "clock.arrow.circlepath") }
                } footer: {
                    Text("Dort holst du den Dienst zurück.")
                }
                .glasZeile()
            } else if let stand {
                inhalt(stand)
            } else {
                Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Einstellungen")
        .kleinerTitel()
        .toolbar {
            if stand?.editable == true, !entfernt {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Übernehmen") { fragen = true }
                        .disabled(!geaendert || arbeit != nil)
                }
            }
        }
        .task { await laden() }
        .refreshable { await laden() }
        .rueckfrage("\(titel) mit neuen Einstellungen starten?", isPresented: $fragen) {
            Button("Übernehmen und neu starten") { Task { await uebernehmen() } }
        } message: {
            Text("Der Server sichert die Compose-Datei, trägt die Änderung ein und startet den Dienst neu. Startet er nicht, kommen die alten Einstellungen automatisch zurück."
                 + (stand?.protected == true ? "\n\nAchtung: geschützter Systemdienst. Ein Fehler kann den Zugang von unterwegs unterbrechen." : ""))
        }
        .rueckfrage("\(titel) entfernen?", isPresented: $entfernen) {
            Button("Entfernen", role: .destructive) { Task { await wegnehmen() } }
        } message: {
            Text("Der Container wird gestoppt und aus der Compose-Datei ausgetragen. Ordner und Volumes bleiben liegen — unter Server-Verwaltung › Letzte Änderungen holst du ihn zurück.")
        }
        .rueckfrage("Letzte Änderung zurücknehmen?", isPresented: $zuruecknehmen) {
            Button("Zurücknehmen", role: .destructive) { Task { await rueckgaengig() } }
        } message: {
            Text("\(titel) startet mit den Einstellungen von vor der letzten Änderung neu.")
        }
    }

    @ViewBuilder
    private func inhalt(_ stand: DienstEinstellungen) -> some View {
        if let arbeit {
            Section { ArbeitsZeile(text: arbeit) }.glasZeile()
        }
        if let ergebnis {
            AuftragsErgebnis(auftrag: ergebnis)
        }
        Section {
            if stand.editable != true {
                Label(stand.reason ?? "Diesen Dienst kann der Hub nicht ändern.", systemImage: "lock.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if stand.protected == true {
                Label("Geschützter Systemdienst — Änderungen mit Bedacht.", systemImage: "exclamationmark.shield.fill")
                    .font(.subheadline)
                    .foregroundStyle(HubFarbe.bernstein)
            }
            if let datei = stand.file {
                LabeledContent("Datei") { Text(datei).font(.caption.monospaced()).multilineTextAlignment(.trailing) }
            }
            if let dienst = stand.service { LabeledContent("Dienst", value: dienst) }
        } footer: {
            if let letzte = stand.lastEdit, let zeit = letzte.ts {
                Text("Zuletzt geändert \(Date(timeIntervalSince1970: TimeInterval(zeit)).formatted(.relative(presentation: .named))). Sicherung: \(letzte.backup ?? "–")")
            }
        }
        .glasZeile()

        let sperre = stand.editable != true || arbeit != nil

        Section {
            TextField("Image", text: $image)
                .font(.callout.monospaced())
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(sperre || stand.build == true)
            Picker("Neustart", selection: $neustart) {
                if !(Self.regeln.contains(stand.restart ?? "")) { Text("nicht gesetzt").tag("") }
                ForEach(Self.regeln, id: \.self) { regel in Text(Self.regelText(regel)).tag(regel) }
            }
            .disabled(sperre)
        } header: {
            Text("Image und Neustart")
        } footer: {
            Text(stand.build == true ? "Wird aus Quelltext gebaut — das Image lässt sich hier nicht tauschen."
                 : "Für eine bestimmte Fassung den Tag ändern, etwa :latest → :1.2.3. Der Server lädt das Image beim Übernehmen.")
        }
        .glasZeile()

        Section {
            ForEach($variablen) { $zeile in
                variablenZeile($zeile, gesperrt: sperre || stand.envEditable == false)
            }
            .onDelete { variablen.remove(atOffsets: $0) }
            .deleteDisabled(sperre || stand.envEditable == false)
            if !sperre, stand.envEditable != false {
                Button { variablen.append(Zeile(key: "", value: "", geheim: false, behalten: false, leer: false)) } label: {
                    Label("Variable hinzufügen", systemImage: "plus.circle.fill")
                }
            }
        } header: {
            Text("Umgebungsvariablen")
        } footer: {
            if let grund = stand.envReason {
                Text(grund)
            } else if let dateien = stand.envFiles, !dateien.isEmpty {
                Text("Weitere Werte kommen aus \(dateien.joined(separator: ", ")) — die bleiben unberührt.")
            } else {
                Text("Verdeckte Werte bleiben, wie sie sind, solange du sie nicht änderst.")
            }
        }
        .glasZeile()

        Section {
            ForEach($ports) { $port in
                TextField("Host:Container", text: $port.wert)
                    .font(.callout.monospaced())
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(sperre || stand.portsEditable == false)
            }
            .onDelete { ports.remove(atOffsets: $0) }
            .deleteDisabled(sperre || stand.portsEditable == false)
            if !sperre, stand.portsEditable != false {
                Button { ports.append(PortZeile(wert: "")) } label: { Label("Port hinzufügen", systemImage: "plus.circle.fill") }
            }
        } header: {
            Text("Ports")
        } footer: {
            if let netz = stand.networkMode, !netz.isEmpty {
                Text("Netzwerkmodus „\(netz)“ — Ports gelten hier nicht.")
            } else if let grund = stand.portsReason {
                Text(grund)
            } else {
                Text("Format wie in Compose, etwa 8080:80 oder 127.0.0.1:8080:80/udp.")
            }
        }
        .glasZeile()

        if let volumes = stand.volumes, !volumes.isEmpty {
            Section("Ordner") {
                ForEach(volumes, id: \.self) { eintrag in
                    Text(eintrag).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
            .glasZeile()
        }

        Section {
            NavigationLink {
                ComposeAbschnittAnsicht(name: name, titel: titel)
            } label: {
                Label("Als YAML bearbeiten", systemImage: "curlybraces")
            }
            .disabled(stand.blockEditable != true)
            if stand.lastEdit != nil {
                Button(role: .destructive) { zuruecknehmen = true } label: {
                    RotesLabel("Letzte Änderung zurücknehmen", symbol: "arrow.uturn.backward")
                }
                .tint(.red)
                .disabled(arbeit != nil)
            }
            if stand.editable == true, stand.protected != true {
                Button(role: .destructive) { entfernen = true } label: {
                    RotesLabel("Dienst entfernen", symbol: "trash")
                }
                .tint(.red)
                .disabled(arbeit != nil)
            }
        } footer: {
            if stand.blockEditable != true, let grund = stand.blockReason {
                Text(grund)
            }
        }
        .glasZeile()
    }

    @ViewBuilder
    private func variablenZeile(_ zeile: Binding<Zeile>, gesperrt: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("NAME", text: zeile.key)
                .font(.caption.monospaced().weight(.semibold))
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .disabled(gesperrt || zeile.wrappedValue.behalten)
            HStack {
                if zeile.wrappedValue.behalten {
                    Text("••••••••").font(.callout.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    Button("Anzeigen") { Task { await zeigeGeheimnis(zeile.wrappedValue) } }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                    if !gesperrt {
                        Button("Ändern") {
                            zeile.wrappedValue.behalten = false
                            zeile.wrappedValue.value = ""
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                    }
                } else {
                    TextField(zeile.wrappedValue.leer ? "aus der Umgebung" : "Wert", text: zeile.value, axis: .vertical)
                        .font(.callout.monospaced())
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(gesperrt)
                        .onChange(of: zeile.wrappedValue.value) { _, neu in
                            if !neu.isEmpty { zeile.wrappedValue.leer = false }
                        }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private static func regelText(_ regel: String) -> String {
        switch regel {
        case "unless-stopped": "Immer, außer gestoppt"
        case "always": "Immer"
        case "on-failure": "Nur nach Absturz"
        default: "Nie"
        }
    }

    // MARK: Laden und Übernehmen

    private func laden(allesNeu: Bool = false) async {
        do {
            let neu = try await hub.frisch("/api/host/compose/\(HubAdresse.pfad(name))", als: DienstEinstellungen.self)
            // Was du schon geändert hast, bleibt stehen.
            let behalten = geaendert && !allesNeu
            stand = neu
            fehler = nil
            if behalten { return }
            verwerfen()
        } catch {
            guard !error.istAbbruch else { return }
            fehler = error.localizedDescription
            if stand != nil { hub.melde(error) }
        }
    }

    private func zeigeGeheimnis(_ zeile: Zeile) async {
        struct Wert: Decodable { let value: String? }
        let pfad = "/api/host/compose/\(HubAdresse.pfad(name))/secret/\(HubAdresse.pfad(zeile.key))"
        guard let wert = try? await hub.frisch(pfad, als: Wert.self) else {
            hub.zeige("Der Wert ließ sich nicht lesen.", fehler: true)
            return
        }
        // Die Zeile kann inzwischen gelöscht oder verschoben sein.
        guard let stelle = variablen.firstIndex(where: { $0.id == zeile.id }) else { return }
        variablen[stelle].value = wert.value ?? ""
        variablen[stelle].behalten = false
    }

    private func uebernehmen() async {
        guard let stand else { return }
        var body: [String: Any] = ["hash": stand.hash ?? ""]
        body["image"] = image.trimmingCharacters(in: .whitespaces)
        if !neustart.isEmpty { body["restart"] = neustart }
        body["environment"] = variablen.filter { !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }.map { zeile -> [String: Any] in
            let name = zeile.key.trimmingCharacters(in: .whitespaces)
            if zeile.behalten { return ["key": name, "keep": true] }
            if zeile.leer && zeile.value.isEmpty { return ["key": name, "value": NSNull()] }
            return ["key": name, "value": zeile.value]
        }
        body["ports"] = ports.map { $0.wert.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        await fuehreAus(pfad: "/api/host/compose/\(HubAdresse.pfad(name))", body: body, text: "\(titel) startet mit den neuen Einstellungen …")
    }

    private func wegnehmen() async {
        ergebnis = nil
        arbeit = "\(titel) wird entfernt …"
        defer { arbeit = nil }
        guard let id = await HostAuftrag.starte(hub, "/api/host/compose/\(HubAdresse.pfad(name))", methode: "DELETE", body: [:]) else { return }
        ergebnis = await HostAuftrag.ergebnis(hub, id: id)
        if ergebnis?.ok == true {
            hub.entfernteDienste.insert(name)
            withAnimation { entfernt = true }
        }
        await hub.ladeContainer()
    }

    private func rueckgaengig() async {
        // Zurück auf den alten Stand: Angefangene Änderungen gelten dann nicht mehr.
        verwerfen()
        await fuehreAus(pfad: "/api/host/tasks", body: ["task": "compose-undo", "arg": name], text: "Alte Einstellungen werden eingespielt …")
    }

    private func fuehreAus(pfad: String, body: [String: Any], text: String) async {
        ergebnis = nil
        arbeit = text
        defer { arbeit = nil }
        guard let id = await HostAuftrag.starte(hub, pfad, body: body) else { return }
        ergebnis = await HostAuftrag.ergebnis(hub, id: id)
        // Hat es nicht geklappt, bleiben deine Eingaben zum Verbessern stehen.
        await laden(allesNeu: ergebnis?.ok == true)
        await hub.ladeContainer()
    }

    private func verwerfen() {
        guard let stand else { return }
        image = stand.image ?? ""
        neustart = stand.restart ?? ""
        variablen = Self.zeilen(stand)
        ports = (stand.ports ?? []).map { PortZeile(wert: $0) }
    }

    private static func zeilen(_ stand: DienstEinstellungen) -> [Zeile] {
        (stand.environment ?? []).map {
            Zeile(key: $0.key, value: $0.value ?? "", geheim: $0.secret == true, behalten: $0.secret == true, leer: $0.empty == true)
        }
    }
}

// MARK: - Wiederherstellen

struct WiederherstellenAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: Wiederherstellung?
    @State private var fehler: String?
    @State private var auswahl: Wiederherstellung.Punkt?
    @State private var arbeit: String?
    @State private var ergebnis: HostUebersicht.Auftrag?

    private var gruppen: [(String, [Wiederherstellung.Punkt])] {
        let punkte = stand?.points ?? []
        let gruppiert = Dictionary(grouping: punkte) { $0.app ?? $0.group ?? "Sonstiges" }
        return gruppiert.keys.sorted().map { schluessel in
            (schluessel, gruppiert[schluessel]!.sorted { ($0.modified ?? 0) > ($1.modified ?? 0) })
        }
    }

    var body: some View {
        List {
            if let arbeit { Section { ArbeitsZeile(text: arbeit) }.glasZeile() }
            if let ergebnis { AuftragsErgebnis(auftrag: ergebnis) }
            if let spiegel = stand?.mirror, spiegel.checked != nil {
                Section {
                    if let fehler = spiegel.error {
                        Label(fehler, systemImage: "exclamationmark.triangle.fill").foregroundStyle(HubFarbe.bernstein).font(.subheadline)
                    } else if let einzeln = spiegel.single, !einzeln.isEmpty {
                        Label("Nur auf einer Platte: \(einzeln.joined(separator: ", "))", systemImage: "externaldrive.badge.exclamationmark")
                            .foregroundStyle(HubFarbe.bernstein).font(.subheadline)
                    } else {
                        Label("Alles liegt doppelt: Datenplatte und SSD", systemImage: "externaldrive.fill.badge.checkmark")
                            .foregroundStyle(HubFarbe.gruen).font(.subheadline)
                    }
                }
                .glasZeile()
            }
            if stand == nil {
                Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
            } else if gruppen.isEmpty {
                LeerHinweis(titel: "Keine Sicherungen", symbol: "externaldrive.badge.xmark",
                            text: stand?.ready == false ? "Der Server-Helfer antwortet gerade nicht." : "Der Server hat noch keine nächtlichen Sicherungen angelegt.")
                    .listRowBackground(Color.clear)
            }
            ForEach(gruppen, id: \.0) { app, punkte in
                Section(app) {
                    ForEach(punkte.prefix(10)) { punkt in
                        Button { auswahl = punkt } label: { zeile(punkt) }
                            .disabled(punkt.restorable != true || arbeit != nil)
                    }
                }
                .glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Wiederherstellen")
        .task { await laden() }
        .refreshable { await laden() }
        .rueckfrage(auswahl.map { "\($0.app ?? "Dienst") zurücksetzen?" } ?? "", isPresented: Binding(get: { auswahl != nil }, set: { if !$0 { auswahl = nil } }),
                            presenting: auswahl) { punkt in
            Button("Auf \(Self.datum(punkt)) zurücksetzen", role: .destructive) { Task { await zurueckspielen(punkt) } }
        } message: { punkt in
            Text("\(punkt.app ?? "Der Dienst") wird kurz gestoppt und bekommt den Stand vom \(Self.datum(punkt)). Alles danach Geänderte geht verloren — der jetzige Stand bleibt als Rückfallpunkt in dieser Liste.")
        }
    }

    private func zeile(_ punkt: Wiederherstellung.Punkt) -> some View {
        HStack(spacing: 12) {
            Image(systemName: punkt.safety == true ? "arrow.uturn.backward.circle.fill" : punkt.restorable == true ? "clock.arrow.circlepath" : "lock.fill")
                .foregroundStyle(punkt.safety == true ? HubFarbe.bernstein : punkt.restorable == true ? HubFarbe.akzent : .secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(punkt.safety == true ? "Rückfallpunkt \(Self.datum(punkt))" : Self.datum(punkt))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(Format.bytes(punkt.size))\((punkt.copies ?? []).count > 1 ? " · doppelt" : (punkt.copies ?? []) == ["ssd"] ? " · nur SSD" : "")\(punkt.restorable == true ? "" : " · nur gesichert, nicht zurückspielbar")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    static func datum(_ punkt: Wiederherstellung.Punkt) -> String {
        if let zeit = punkt.modified {
            return Date(timeIntervalSince1970: TimeInterval(zeit)).formatted(date: .abbreviated, time: .shortened)
        }
        return punkt.date ?? punkt.id
    }

    private func laden() async {
        do {
            stand = try await hub.frisch("/api/host/restore", als: Wiederherstellung.self)
            fehler = nil
        } catch {
            guard !error.istAbbruch else { return }
            fehler = error.localizedDescription
            if stand != nil { hub.melde(error) }
        }
    }

    private func zurueckspielen(_ punkt: Wiederherstellung.Punkt) async {
        ergebnis = nil
        arbeit = "\(punkt.app ?? "Dienst") wird zurückgesetzt …"
        defer { arbeit = nil }
        guard let id = await HostAuftrag.starte(hub, "/api/host/tasks", body: ["task": "restore", "arg": punkt.id]) else { return }
        ergebnis = await HostAuftrag.ergebnis(hub, id: id, hoechstens: .seconds(3_600))
        await laden()
    }
}

// MARK: - Plattenzustand

struct PlattenZustandZeile: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: PlattenZustand?

    private var schlimmste: String {
        let zustaende = (stand?.disks ?? []).map { $0.state ?? "ok" }
        if zustaende.contains("critical") { return "critical" }
        if zustaende.contains("warning") { return "warning" }
        return "ok"
    }

    var body: some View {
        NavigationLink { PlattenAnsicht() } label: {
            HStack {
                Label("Plattenzustand", systemImage: "stethoscope")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let stand {
                    Text(schlimmste == "ok" ? "Gesund" : schlimmste == "warning" ? "Auffällig" : "Gefahr")
                        .font(.subheadline)
                        .foregroundStyle(schlimmste == "ok" ? HubFarbe.gruen : HubFarbe.ton(schlimmste))
                        .accessibilityLabel("\(stand.disks?.count ?? 0) Platten, \(schlimmste)")
                }
            }
        }
        .task { stand = try? await hub.frisch("/api/host/disks", als: PlattenZustand.self) }
    }
}

struct PlattenAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: PlattenZustand?
    @State private var fehler: String?

    var body: some View {
        List {
            if stand == nil {
                Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
            } else if (stand?.disks ?? []).isEmpty {
                LeerHinweis(titel: "Keine Daten", symbol: "internaldrive",
                            text: "Den Plattenzustand liefert der Server-Helfer ab Fassung 3 — unter Server-Verwaltung aktualisieren.")
                    .listRowBackground(Color.clear)
            }
            ForEach(stand?.disks ?? []) { platte in
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: platte.transport == "usb" ? "externaldrive.fill" : "internaldrive.fill")
                            .font(.title2)
                            .foregroundStyle(HubFarbe.ton(platte.state == "ok" ? "ok" : platte.state))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(platte.model?.isEmpty == false ? platte.model! : platte.name).font(.headline)
                            Text("\(Format.bytes(platte.size)) · \(platte.transport?.uppercased() ?? "") · \((platte.mounts ?? []).joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(platte.problems ?? [], id: \.self) { problem in
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(HubFarbe.ton(platte.state))
                    }
                    LabeledContent("SMART") {
                        Text(platte.smart != true ? "nicht lesbar" : platte.smartFailed == true ? "Fehler" : "in Ordnung")
                            .foregroundStyle(platte.smartFailed == true ? HubFarbe.rot : .secondary)
                    }
                    if let temperatur = platte.temp {
                        LabeledContent("Temperatur", value: "\(Int(temperatur.rounded())) °C (Grenze \(Int(platte.tempLimit ?? 0)) °C)")
                    }
                    if let stunden = platte.powerOnHours {
                        LabeledContent("Laufzeit", value: "\(stunden.formatted()) Std. (\((Double(stunden) / 8_760).formatted(.number.precision(.fractionLength(1)))) Jahre)")
                    }
                    LabeledContent("Lesefehler (24 Std.)", value: "\(platte.ioErrors24h ?? 0)")
                    LabeledContent("Dateisystemfehler", value: "\(platte.fsErrors ?? 0)")
                    ForEach(platte.examples ?? [], id: \.self) { zeile in
                        Text(zeile).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                } footer: {
                    if platte.smart != true {
                        Text("Mehr Werte gibt das USB-Gehäuse nicht her.")
                    }
                }
                .glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Plattenzustand")
        .task { await laden() }
        .refreshable { await laden() }
    }

    private func laden() async {
        do {
            stand = try await hub.frisch("/api/host/disks", als: PlattenZustand.self)
            fehler = nil
        } catch {
            guard !error.istAbbruch else { return }
            fehler = error.localizedDescription
            if stand != nil { hub.melde(error) }
        }
    }
}

// MARK: - Sicherheit

struct SicherheitAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: SicherheitsLage?
    @State private var fehler: String?
    @State private var filter = "alle"

    private var anmeldungen: [SicherheitsLage.Anmeldung] {
        let alle = stand?.logins ?? []
        switch filter {
        case "fehl": return alle.filter { $0.ok != true }
        case "aussen": return alle.filter { $0.intern != true }
        default: return alle
        }
    }

    var body: some View {
        List {
            if stand == nil {
                Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
            } else {
                Section {
                    HStack {
                        Kennzahl(wert: "\(stand?.failed24h?.authentik ?? 0)", titel: "Authentik", farbe: (stand?.failed24h?.authentik ?? 0) > 0 ? HubFarbe.bernstein : .primary)
                        Kennzahl(wert: "\(stand?.failed24h?.ssh ?? 0)", titel: "SSH", farbe: (stand?.failed24h?.ssh ?? 0) > 0 ? HubFarbe.bernstein : .primary)
                    }
                } header: {
                    Text("Fehlversuche · 24 Std.")
                } footer: {
                    Text(stand?.available == true
                         ? "Der Hub meldet sich bei Häufungen und bei Anmeldungen von außen."
                         : "Die Anmeldeprotokolle liefert der Server-Helfer ab Fassung 3 — unter Server-Verwaltung aktualisieren.")
                }
                .glasZeile()

                Section("Tailnet · \((stand?.devices ?? []).filter { $0.online == true }.count) online") {
                    ForEach(stand?.devices ?? []) { geraet in
                        HStack(spacing: 12) {
                            Circle().fill(geraet.online == true ? HubFarbe.gruen : Color.secondary.opacity(0.4)).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(geraet.host ?? geraet.ip).font(.subheadline.weight(.semibold))
                                Text(geraet.ip).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                            Spacer()
                            if geraet.known != true {
                                ArbeitsKnopf {
                                    if await hub.aktion("/api/security/devices/\(HubAdresse.pfad(geraet.ip))/trust") { await laden() }
                                } label: {
                                    Text("Bekannt").font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.glass)
                                .tint(HubFarbe.bernstein)
                            }
                        }
                    }
                }
                .glasZeile()

                HeimnetzAbschnitt()

                Section {
                    Picker("Anzeigen", selection: $filter) {
                        Text("Alle").tag("alle")
                        Text("Fehlgeschlagen").tag("fehl")
                        Text("Von außen").tag("aussen")
                    }
                    .pickerStyle(.segmented)
                    if anmeldungen.isEmpty {
                        Text("Keine Anmeldungen in den letzten sieben Tagen.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(anmeldungen) { eintrag in
                        HStack(spacing: 12) {
                            Image(systemName: eintrag.ok == true ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(eintrag.ok == true ? HubFarbe.gruen : HubFarbe.rot)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(eintrag.source == "ssh" ? "SSH" : "Authentik") · \(eintrag.user?.isEmpty == false ? eintrag.user! : "unbekannt")")
                                    .font(.subheadline.weight(.semibold))
                                Text("\(eintrag.ip ?? "–")\(eintrag.intern == true ? "" : " · von außen") · \(Self.zeit(eintrag))")
                                    .font(.caption)
                                    .textSelection(.enabled)
                                    .foregroundStyle(eintrag.intern == true ? Color.secondary : HubFarbe.bernstein)
                            }
                        }
                    }
                } header: {
                    Text("Anmeldungen")
                } footer: {
                    if stand?.authentikAvailable == false {
                        Text("Authentik-Protokoll gerade nicht lesbar.")
                    }
                }
                .glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Sicherheit")
        .task { await laden() }
        .refreshable { await laden() }
    }

    static func zeit(_ eintrag: SicherheitsLage.Anmeldung) -> String {
        guard let sekunden = eintrag.at, sekunden > 0 else { return eintrag.ts ?? "–" }
        return Date(timeIntervalSince1970: TimeInterval(sekunden)).formatted(.relative(presentation: .named))
    }

    private func laden() async {
        do {
            stand = try await hub.frisch("/api/security", als: SicherheitsLage.self)
            fehler = nil
        } catch {
            guard !error.istAbbruch else { return }
            fehler = error.localizedDescription
            if stand != nil { hub.melde(error) }
        }
    }
}


// MARK: - Compose als YAML

struct ComposeAbschnittAnsicht: View {
    @Environment(HubStore.self) private var hub
    let name: String
    let titel: String
    @State private var stand: DienstEinstellungen?
    @State private var text = ""
    @State private var fehler: String?
    @State private var fragen = false
    @State private var arbeit: String?
    @State private var ergebnis: HostUebersicht.Auftrag?

    var body: some View {
        List {
            if let arbeit { Section { ArbeitsZeile(text: arbeit) }.glasZeile() }
            if let ergebnis { AuftragsErgebnis(auftrag: ergebnis) }
            if stand == nil {
                Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
            } else {
                Section {
                    TextEditor(text: $text)
                        .font(.caption.monospaced())
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .frame(minHeight: 360)
                        .disabled(arbeit != nil)
                } header: {
                    Text(stand?.file ?? "Compose")
                } footer: {
                    Text("Startet der Dienst damit nicht, kommt die alte Fassung zurück.")
                }
                .glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("YAML")
        .kleinerTitel()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Übernehmen") { fragen = true }
                    .disabled(stand == nil || arbeit != nil || text.trimmingCharacters(in: .whitespacesAndNewlines) == (stand?.block ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        .task { if stand == nil { await laden() } }
        .rueckfrage("\(titel) mit dem neuen Abschnitt starten?", isPresented: $fragen) {
            Button("Übernehmen und neu starten") { Task { await uebernehmen() } }
        }
    }

    private func laden() async {
        do {
            let neu = try await hub.frisch("/api/host/compose/\(HubAdresse.pfad(name))", als: DienstEinstellungen.self)
            stand = neu
            text = neu.block ?? ""
            fehler = nil
        } catch {
            guard !error.istAbbruch else { return }
            fehler = error.localizedDescription
            if stand != nil { hub.melde(error) }
        }
    }

    private func uebernehmen() async {
        ergebnis = nil
        arbeit = "\(titel) startet mit dem neuen Abschnitt …"
        defer { arbeit = nil }
        guard let id = await HostAuftrag.starte(hub, "/api/host/compose/\(HubAdresse.pfad(name))/block",
                                                body: ["hash": stand?.hash ?? "", "text": text]) else { return }
        ergebnis = await HostAuftrag.ergebnis(hub, id: id)
        if ergebnis?.ok == true { await laden() }
        await hub.ladeContainer()
    }
}

// MARK: - Neuer Dienst

struct ComposeDateien: Decodable {
    struct Datei: Decodable, Hashable {
        let file: String
        let project: String?
        let services: Int?
    }
    struct Aenderung: Decodable, Identifiable, Hashable {
        let kind: String?
        let container: String?
        let service: String?
        let file: String?
        let ts: Int?
        let fields: [String]?
        var id: String { "\(kind ?? "")\(container ?? "")\(ts ?? 0)" }
    }
    let files: [Datei]?
    let changes: [Aenderung]?
}

struct NeuerDienstAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var dateien: [ComposeDateien.Datei]?
    @State private var fehler: String?
    @State private var datei = ""
    @State private var dienst = ""
    @State private var text = ""
    @State private var vorlageAngefasst = false
    @State private var arbeit: String?
    @State private var ergebnis: HostUebersicht.Auftrag?

    private var gueltig: Bool {
        dienst.range(of: "^[a-z0-9][a-z0-9_.-]{0,60}$", options: .regularExpression) != nil && !datei.isEmpty && !text.isEmpty
    }

    var body: some View {
        List {
            if let arbeit { Section { ArbeitsZeile(text: arbeit) }.glasZeile() }
            if let ergebnis { AuftragsErgebnis(auftrag: ergebnis) }
            Section {
                TextField("name (klein, ohne Leerzeichen)", text: $dienst)
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: dienst) { _, neu in if !vorlageAngefasst { text = Self.vorlage(neu) } }
                if let dateien {
                    Picker("Compose-Datei", selection: $datei) {
                        ForEach(dateien, id: \.file) { eintrag in
                            Text("\(eintrag.file.replacingOccurrences(of: "/home/clouduser/", with: "~/")) (\(eintrag.services ?? 0))").tag(eintrag.file)
                        }
                    }
                } else {
                    LadeZeile(fehler: fehler) { await laden() }
                }
            } header: {
                Text("Dienst")
            }
            .glasZeile()
            Section {
                TextEditor(text: Binding(get: { text }, set: { text = $0; vorlageAngefasst = true }))
                    .font(.caption.monospaced())
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 300)
            } header: {
                Text("Compose")
            } footer: {
                Text("Ganz links mit dem Namen beginnen. Startet der Dienst nicht, wird er wieder entfernt.")
            }
            .glasZeile()
        }
        .hubGrund()
        .navigationTitle("Neuer Dienst")
        .kleinerTitel()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Anlegen") { Task { await anlegen() } }
                    .disabled(!gueltig || arbeit != nil)
            }
        }
        .onAppear { if text.isEmpty { text = Self.vorlage(dienst) } }
        .task { if dateien == nil { await laden() } }
    }

    private func laden() async {
        fehler = nil
        do {
            let liste = try await hub.frisch("/api/host/compose-files", als: ComposeDateien.self).files ?? []
            dateien = liste
            if datei.isEmpty { datei = liste.first?.file ?? "" }
        } catch {
            if !error.istAbbruch { fehler = error.localizedDescription }
        }
    }

    static func vorlage(_ name: String) -> String {
        let n = name.isEmpty ? "neuer-dienst" : name
        return "\(n):\n  image: \n  container_name: \(n)\n  restart: unless-stopped\n  ports:\n    - \"8080:80\"\n  volumes:\n    - ./\(n):/config\n  environment:\n    - TZ=Europe/Berlin\n"
    }

    private func anlegen() async {
        ergebnis = nil
        arbeit = "\(dienst) wird angelegt …"
        defer { arbeit = nil }
        guard let id = await HostAuftrag.starte(hub, "/api/host/compose", body: ["service": dienst, "file": datei, "text": text]) else { return }
        ergebnis = await HostAuftrag.ergebnis(hub, id: id, hoechstens: .seconds(1_800))
        await hub.ladeContainer()
    }
}

// MARK: - Letzte Änderungen

struct AenderungenAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: ComposeDateien?
    @State private var fehler: String?
    @State private var auswahl: ComposeDateien.Aenderung?
    @State private var arbeit: String?
    @State private var ergebnis: HostUebersicht.Auftrag?

    var body: some View {
        List {
            if let arbeit { Section { ArbeitsZeile(text: arbeit) }.glasZeile() }
            if let ergebnis { AuftragsErgebnis(auftrag: ergebnis) }
            Section {
                if stand == nil {
                    LadeZeile(fehler: fehler) { await laden() }
                } else if (stand?.changes ?? []).isEmpty {
                    Text("Noch keine Änderungen über den Hub.").foregroundStyle(.secondary)
                }
                ForEach(stand?.changes ?? []) { eintrag in
                    Button { auswahl = eintrag } label: {
                        HStack(spacing: 12) {
                            Image(systemName: Self.symbol(eintrag.kind))
                                .foregroundStyle(eintrag.kind == "remove" ? HubFarbe.rot : HubFarbe.akzent)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(eintrag.container ?? eintrag.service ?? "Dienst"): \(Self.text(eintrag))")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if let zeit = eintrag.ts {
                                    Text(Date(timeIntervalSince1970: TimeInterval(zeit)).formatted(.relative(presentation: .named)))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .disabled(arbeit != nil || eintrag.container == nil)
                }
            }
            .glasZeile()
        }
        .hubGrund()
        .navigationTitle("Letzte Änderungen")
        .task { await laden() }
        .refreshable { await laden() }
        .rueckfrage(auswahl.map { "\($0.container ?? "Dienst"): zurücknehmen?" } ?? "",
                            isPresented: Binding(get: { auswahl != nil }, set: { if !$0 { auswahl = nil } }),
                            presenting: auswahl) { eintrag in
            Button("Zurücknehmen", role: .destructive) { Task { await zuruecknehmen(eintrag) } }
        } message: { eintrag in
            Text(eintrag.kind == "remove" ? "Der Dienst kommt mit seinen Einstellungen zurück."
                 : eintrag.kind == "add" ? "Der neue Dienst wird wieder entfernt, seine Ordner bleiben."
                 : eintrag.kind == "update" ? "Der Dienst startet wieder mit dem Image von vorher."
                 : "Der Dienst startet mit den Einstellungen von vorher.")
        }
    }

    static func symbol(_ art: String?) -> String {
        switch art {
        case "add": "plus.circle.fill"
        case "remove": "trash.circle.fill"
        case "update": "arrow.up.circle.fill"
        default: "slider.horizontal.3"
        }
    }

    static func text(_ eintrag: ComposeDateien.Aenderung) -> String {
        switch eintrag.kind {
        case "add": return "angelegt"
        case "remove": return "entfernt"
        case "update": return "aktualisiert"
        default:
            let felder = (eintrag.fields ?? []).map { feld in
                ["image": "Image", "restart": "Neustart", "environment": "Variablen", "ports": "Ports", "yaml": "YAML"][feld] ?? feld
            }
            return felder.isEmpty ? "geändert" : felder.joined(separator: ", ")
        }
    }

    private func laden() async {
        do {
            stand = try await hub.frisch("/api/host/compose-files", als: ComposeDateien.self)
            fehler = nil
        } catch {
            guard !error.istAbbruch else { return }
            fehler = error.localizedDescription
            if stand != nil { hub.melde(error) }
        }
    }

    private func zuruecknehmen(_ eintrag: ComposeDateien.Aenderung) async {
        guard let name = eintrag.container else { return }
        ergebnis = nil
        arbeit = "\(name) wird zurückgesetzt …"
        defer { arbeit = nil }
        let aufgabe = eintrag.kind == "update" ? "update-undo" : "compose-undo"
        guard let id = await HostAuftrag.starte(hub, "/api/host/tasks", body: ["task": aufgabe, "arg": name]) else { return }
        ergebnis = await HostAuftrag.ergebnis(hub, id: id)
        await laden()
        await hub.ladeContainer()
    }
}

// MARK: - Nachtwartung

struct Wartung: Decodable {
    struct Schritt: Decodable, Hashable {
        let label: String?
        let ok: Bool?
        let text: String?
    }
    struct Bericht: Decodable {
        let day: String?
        let ts: Int?
        let by: String?
        let steps: [Schritt]?
        let reboot: Bool?
        let rebootRequired: Bool?
    }
    let enabled: Bool
    let time: String
    let system: Bool
    let reboot: Bool
    let containers: [String]
    let report: Bericht?
    let running: Bool?
    let next: Int?
}

struct NachtwartungAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: Wartung?
    @State private var fehler: String?
    /// Gerade gedrehte Uhrzeit, bis der Server sie hat.
    @State private var neueZeit: String?

    private var uhrzeit: Binding<Date> {
        Binding {
            let teile = (neueZeit ?? stand?.time ?? "04:30").split(separator: ":").compactMap { Int($0) }
            return Calendar.current.date(bySettingHour: teile.first ?? 4, minute: teile.last ?? 30, second: 0, of: .now) ?? .now
        } set: { neu in
            let teile = Calendar.current.dateComponents([.hour, .minute], from: neu)
            let text = String(format: "%02d:%02d", teile.hour ?? 4, teile.minute ?? 30)
            guard text != neueZeit ?? stand?.time else { return }
            neueZeit = text
            // Beim Drehen am Rad erst senden, wenn die Uhrzeit steht.
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                guard neueZeit == text else { return }
                await setze(["time": text])
                if neueZeit == text { neueZeit = nil }
            }
        }
    }

    private func schalter(_ titel: String, _ feld: String, _ wert: Bool) -> some View {
        SofortSchalter(titel, an: wert) { neu in await setze([feld: neu]) }
    }

    var body: some View {
        List {
            if let stand {
                Section {
                    schalter("Nachtwartung", "enabled", stand.enabled)
                    DatePicker("Beginn", selection: uhrzeit, displayedComponents: .hourAndMinute)
                        .disabled(!stand.enabled)
                } footer: {
                    if stand.enabled, let naechste = stand.next {
                        Text("Nächster Lauf \(Date(timeIntervalSince1970: TimeInterval(naechste)).formatted(date: .abbreviated, time: .shortened)).")
                    }
                }
                .glasZeile()

                Section {
                    schalter("Systemupdates installieren", "system", stand.system)
                    schalter("Neu starten, wenn nötig", "reboot", stand.reboot)
                    if !stand.containers.isEmpty {
                        LabeledContent("Container mit Rückweg", value: stand.containers.joined(separator: ", "))
                    }
                } header: {
                    Text("Was passiert")
                }
                .glasZeile()
                .disabled(!stand.enabled)

                Section {
                    NavigationLink { WatchtowerAnsicht() } label: {
                        Label("Container: Watchtower", systemImage: "moon.stars.fill")
                    }
                }
                .glasZeile()

                Section {
                    if stand.running == true {
                        ArbeitsZeile(text: "Wartung läuft …")
                    } else {
                        ArbeitsKnopf {
                            if await hub.aktion("/api/maintenance/run") {
                                try? await Task.sleep(for: .seconds(2))
                                await laden()
                            }
                        } label: {
                            Label("Jetzt ausführen (ohne Neustart)", systemImage: "play.circle")
                        }
                    }
                    if let bericht = stand.report {
                        ForEach(Array((bericht.steps ?? []).enumerated()), id: \.offset) { _, schritt in
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(schritt.label ?? "Schritt").font(.subheadline.weight(.semibold))
                                    if let text = schritt.text, !text.isEmpty {
                                        Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(6)
                                    }
                                }
                            } icon: {
                                Image(systemName: schritt.ok == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(schritt.ok == true ? HubFarbe.gruen : HubFarbe.rot)
                            }
                        }
                        if (bericht.steps ?? []).isEmpty {
                            Text("Nichts zu tun gewesen.").font(.subheadline).foregroundStyle(.secondary)
                        }
                        if bericht.reboot == true {
                            Label("Danach neu gestartet", systemImage: "arrow.clockwise").font(.subheadline)
                        } else if bericht.rebootRequired == true {
                            Label("Neustart steht noch aus", systemImage: "exclamationmark.circle").font(.subheadline)
                                .foregroundStyle(HubFarbe.bernstein)
                        }
                    }
                } header: {
                    if let zeit = stand.report?.ts {
                        Text("Zuletzt \(Date(timeIntervalSince1970: TimeInterval(zeit)).formatted(.relative(presentation: .named)))")
                    } else {
                        Text("Bericht")
                    }
                }
                .glasZeile()
            } else {
                Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Nachtwartung")
        .task {
            while !Task.isCancelled {
                await laden()
                try? await Task.sleep(for: .seconds(stand?.running == true ? 5 : 30))
            }
        }
        .refreshable { await laden() }
    }

    private func laden() async {
        do {
            stand = try await hub.frisch("/api/maintenance", als: Wartung.self)
            fehler = nil
        } catch {
            if !error.istAbbruch { fehler = error.localizedDescription }
        }
    }

    private func setze(_ werte: [String: Any]) async {
        do {
            stand = try await hub.senden("/api/maintenance", methode: "PATCH", body: werte, als: Wartung.self)
        } catch {
            hub.melde(error)
            await laden()
        }
    }
}

// MARK: - Protokollsuche

struct ProtokollSuche: View {
    @Environment(HubStore.self) private var hub
    @State private var suche = ""
    @State private var stand: Treffer?
    @State private var sucht = false
    @State private var fehler: String?

    struct Treffer: Decodable {
        struct Zeile: Decodable, Hashable {
            let container: String?
            let displayName: String?
            let ts: String?
            let line: String?
        }
        let query: String?
        let searched: Int?
        let results: [Zeile]?
        let truncated: Bool?
    }

    var body: some View {
        List {
            if sucht {
                Section { ArbeitsZeile(text: "Protokolle aller Dienste werden durchsucht …") }.glasZeile()
            } else if let fehler {
                Section { LadeZeile(fehler: fehler) { await suchen() } }.glasZeile()
            } else if let stand {
                Section {
                    if (stand.results ?? []).isEmpty {
                        Text("Nichts gefunden in \(stand.searched ?? 0) Diensten.").foregroundStyle(.secondary)
                    }
                    ForEach(Array((stand.results ?? []).enumerated()), id: \.offset) { _, zeile in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(zeile.displayName ?? zeile.container ?? "").font(.caption.weight(.semibold))
                                Spacer()
                                Text(Self.zeit(zeile.ts)).font(.caption2).foregroundStyle(.secondary)
                            }
                            Text(zeile.line ?? "").font(.caption2.monospaced()).textSelection(.enabled)
                        }
                    }
                } header: {
                    Text("\((stand.results ?? []).count) Treffer in \(stand.searched ?? 0) Diensten")
                } footer: {
                    if stand.truncated == true { Text("Nur die neuesten 300 Treffer.") }
                }
                .glasZeile()
            } else {
                LeerHinweis(titel: "Protokolle durchsuchen", symbol: "text.magnifyingglass",
                            text: "Etwa „error“, einen Dateinamen oder eine IP — gesucht wird in den letzten 1000 Zeilen jedes Dienstes.")
                    .listRowBackground(Color.clear)
            }
        }
        .hubGrund()
        .navigationTitle("Protokollsuche")
        .searchable(text: $suche, placement: .navigationBarDrawer(displayMode: .always), prompt: "Suchbegriff")
        .onSubmit(of: .search) { Task { await suchen() } }
    }

    static func zeit(_ text: String?) -> String {
        guard let text, let datum = try? Date(String(text.prefix(19)) + "Z", strategy: .iso8601) else { return "" }
        return datum.formatted(date: .abbreviated, time: .shortened)
    }

    private func suchen() async {
        let begriff = suche.trimmingCharacters(in: .whitespaces)
        guard begriff.count >= 2 else { return }
        var erlaubt = CharacterSet.urlQueryAllowed
        erlaubt.remove(charactersIn: "&+=?#")
        let kodiert = begriff.addingPercentEncoding(withAllowedCharacters: erlaubt) ?? begriff
        sucht = true
        defer { sucht = false }
        do {
            stand = try await hub.frisch("/api/logs/search?q=\(kodiert)", als: Treffer.self)
            fehler = nil
        } catch {
            if !error.istAbbruch { fehler = error.localizedDescription }
        }
    }
}
