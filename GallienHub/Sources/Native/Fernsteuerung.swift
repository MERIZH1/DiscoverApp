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
    }
    let points: [Punkt]?
    let ready: Bool?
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
    static func starte(_ hub: HubStore, _ pfad: String, body: [String: Any]) async -> String? {
        do {
            let antwort = try await hub.senden(pfad, body: body, als: AuftragStart.self)
            if let text = antwort.message { hub.zeige(text) }
            return antwort.id
        } catch {
            hub.zeige(error.localizedDescription, fehler: true)
            return nil
        }
    }

    static func ergebnis(_ hub: HubStore, id: String, hoechstens: Duration = .seconds(1_200)) async -> HostUebersicht.Auftrag? {
        let ende = ContinuousClock.now + hoechstens
        while ContinuousClock.now < ende, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            // Bei Änderungen am Hub selbst ist er kurz weg — einfach weiter fragen.
            guard let stand = try? await hub.frisch("/api/host", als: HostUebersicht.self) else { continue }
            if stand.running?.id == id { continue }
            if let letzte = stand.last, letzte.id == id { return letzte }
        }
        return nil
    }
}

/// Ergebnis eines Server-Auftrags als Abschnitt.
struct AuftragsErgebnis: View {
    let auftrag: HostUebersicht.Auftrag

    var body: some View {
        Section {
            Label(auftrag.ok == true ? "Erledigt" : "Nicht geklappt",
                  systemImage: auftrag.ok == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(auftrag.ok == true ? HubFarbe.gruen : HubFarbe.bernstein)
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
            if let stand {
                inhalt(stand)
            } else if let fehler {
                Section { Text(fehler).foregroundStyle(.secondary) }.glasZeile()
            } else {
                Section { HStack(spacing: 12) { ProgressView(); Text("Einstellungen werden gelesen …").foregroundStyle(.secondary) } }
                    .glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Einstellungen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if stand?.editable == true {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Übernehmen") { fragen = true }
                        .disabled(!geaendert || arbeit != nil)
                }
            }
        }
        .task { await laden() }
        .refreshable { await laden() }
        .confirmationDialog("\(titel) mit neuen Einstellungen starten?", isPresented: $fragen, titleVisibility: .visible) {
            Button("Übernehmen und neu starten") { Task { await uebernehmen() } }
        } message: {
            Text("Der Server sichert die Compose-Datei, trägt die Änderung ein und startet den Dienst neu. Startet er nicht, kommen die alten Einstellungen automatisch zurück."
                 + (stand?.protected == true ? "\n\nAchtung: geschützter Systemdienst. Ein Fehler kann den Zugang von unterwegs unterbrechen." : ""))
        }
        .confirmationDialog("Letzte Änderung zurücknehmen?", isPresented: $zuruecknehmen, titleVisibility: .visible) {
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

        if stand.lastEdit != nil {
            Section {
                Button(role: .destructive) { zuruecknehmen = true } label: {
                    Label("Letzte Änderung zurücknehmen", systemImage: "arrow.uturn.backward")
                }
                .disabled(arbeit != nil)
            }
            .glasZeile()
        }
    }

    @ViewBuilder
    private func variablenZeile(_ zeile: Binding<Zeile>, gesperrt: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("NAME", text: zeile.key)
                .font(.caption.monospaced().weight(.semibold))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .disabled(gesperrt || zeile.wrappedValue.behalten)
            HStack {
                if zeile.wrappedValue.behalten {
                    Text("••••••••").font(.callout.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    Button("Anzeigen") { Task { await zeigeGeheimnis(zeile) } }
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

    private func laden() async {
        do {
            let neu = try await hub.frisch("/api/host/compose/\(HubAdresse.pfad(name))", als: DienstEinstellungen.self)
            stand = neu
            fehler = nil
            image = neu.image ?? ""
            neustart = neu.restart ?? ""
            variablen = (neu.environment ?? []).map {
                Zeile(key: $0.key, value: $0.value ?? "", geheim: $0.secret == true, behalten: $0.secret == true, leer: $0.empty == true)
            }
            ports = (neu.ports ?? []).map { PortZeile(wert: $0) }
        } catch {
            fehler = error.localizedDescription
        }
    }

    private func zeigeGeheimnis(_ zeile: Binding<Zeile>) async {
        struct Wert: Decodable { let value: String? }
        let pfad = "/api/host/compose/\(HubAdresse.pfad(name))/secret/\(HubAdresse.pfad(zeile.wrappedValue.key))"
        guard let wert = try? await hub.frisch(pfad, als: Wert.self) else {
            hub.zeige("Der Wert ließ sich nicht lesen.", fehler: true)
            return
        }
        zeile.wrappedValue.value = wert.value ?? ""
        zeile.wrappedValue.behalten = false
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

    private func rueckgaengig() async {
        await fuehreAus(pfad: "/api/host/tasks", body: ["task": "compose-undo", "arg": name], text: "Alte Einstellungen werden eingespielt …")
    }

    private func fuehreAus(pfad: String, body: [String: Any], text: String) async {
        ergebnis = nil
        arbeit = text
        defer { arbeit = nil }
        guard let id = await HostAuftrag.starte(hub, pfad, body: body) else { return }
        ergebnis = await HostAuftrag.ergebnis(hub, id: id)
        await laden()
        await hub.ladeContainer()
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
            if stand == nil {
                Section {
                    if let fehler { Text(fehler).foregroundStyle(.secondary) } else { ProgressView() }
                }
                .glasZeile()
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
        .confirmationDialog(auswahl.map { "\($0.app ?? "Dienst") zurücksetzen?" } ?? "", isPresented: Binding(get: { auswahl != nil }, set: { if !$0 { auswahl = nil } }),
                            titleVisibility: .visible, presenting: auswahl) { punkt in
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
                Text("\(Format.bytes(punkt.size))\(punkt.restorable == true ? "" : " · nur gesichert, nicht zurückspielbar")")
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
            fehler = error.localizedDescription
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
                Section { if let fehler { Text(fehler).foregroundStyle(.secondary) } else { ProgressView() } }.glasZeile()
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
                        LabeledContent("Laufzeit", value: "\(stunden.formatted()) Std. (\(String(format: "%.1f", Double(stunden) / 8_760)) Jahre)")
                    }
                    LabeledContent("Lesefehler (24 Std.)", value: "\(platte.ioErrors24h ?? 0)")
                    LabeledContent("Dateisystemfehler", value: "\(platte.fsErrors ?? 0)")
                    ForEach(platte.examples ?? [], id: \.self) { zeile in
                        Text(zeile).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                } footer: {
                    if platte.smart != true {
                        Text("Das USB-Gehäuse reicht keine SMART-Werte durch. Lesefehler und Dateisystemfehler zeigen Probleme trotzdem an.")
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
            fehler = error.localizedDescription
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
                Section { if let fehler { Text(fehler).foregroundStyle(.secondary) } else { ProgressView() } }.glasZeile()
            } else {
                Section {
                    HStack {
                        Kennzahl(wert: "\(stand?.failed24h?.authentik ?? 0)", titel: "Authentik-Fehlversuche")
                        Kennzahl(wert: "\(stand?.failed24h?.ssh ?? 0)", titel: "SSH-Fehlversuche")
                        Kennzahl(wert: "\((stand?.devices ?? []).count)", titel: "Geräte im Tailnet")
                    }
                } footer: {
                    Text(stand?.available == true
                         ? "Letzte 24 Stunden. Der Hub meldet sich bei Häufungen und bei Anmeldungen von außerhalb von LAN und Tailnet."
                         : "Die Anmeldeprotokolle liefert der Server-Helfer ab Fassung 3 — unter Server-Verwaltung aktualisieren.")
                }
                .glasZeile()

                Section("Tailnet") {
                    ForEach(stand?.devices ?? []) { geraet in
                        HStack(spacing: 12) {
                            Circle().fill(geraet.online == true ? HubFarbe.gruen : Color.secondary.opacity(0.4)).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(geraet.host ?? geraet.ip).font(.subheadline.weight(.semibold))
                                Text(geraet.ip).font(.caption.monospaced()).foregroundStyle(.secondary)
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
            fehler = error.localizedDescription
        }
    }
}
