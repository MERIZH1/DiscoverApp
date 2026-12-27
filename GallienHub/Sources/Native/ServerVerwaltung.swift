import SwiftUI

/// Alles, was nur der Server selbst kann — über den Server-Helfer des Hub:
/// Systemupdates, Dienste, Datenplatte, Aufräumen, Neustart.
struct ServerVerwaltung: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: HostUebersicht?
    @State private var fehler: String?
    @State private var frage: Frage?
    @State private var ausgabeOffen = false

    struct Frage: Identifiable {
        let aufgabe: String
        var argument = ""
        let titel: String
        let text: String
        var gefaehrlich = false
        var id: String { aufgabe + argument }
    }

    private var bericht: HostUebersicht.Bericht? { stand?.status }
    private var laeuft: Bool { stand?.running != nil }

    var body: some View {
        List {
            if let stand, !stand.ready {
                einrichten
            } else if stand == nil {
                Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
            } else {
                if let fehler {
                    Section {
                        Label(fehler, systemImage: "wifi.exclamationmark").font(.subheadline).foregroundStyle(HubFarbe.bernstein)
                    }
                    .glasZeile()
                }
                auftrag
                zustand
                dienste
                aufgaben
                fernsteuerung
            }
        }
        .hubGrund()
        .navigationTitle("Server-Verwaltung")
        .refreshable { await laden() }
        .task {
            while !Task.isCancelled {
                await laden()
                try? await Task.sleep(for: .seconds(laeuft ? 3 : 20))
            }
        }
        .rueckfrage(frage?.titel ?? "", isPresented: Binding(get: { frage != nil }, set: { if !$0 { frage = nil } }),
                            presenting: frage) { frage in
            Button(frage.titel, role: frage.gefaehrlich ? .destructive : nil) {
                Task { await starte(frage.aufgabe, frage.argument) }
            }
        } message: { frage in
            Text(frage.text)
        }
    }

    // MARK: Abschnitte

    private var einrichten: some View {
        Section {
            Label("Der Server-Helfer ist noch nicht eingerichtet.", systemImage: "wrench.and.screwdriver")
                .font(.body.weight(.medium))
            Text("Einmal am Server ausführen — danach geht alles hier von unterwegs:")
                .font(.footnote).foregroundStyle(.secondary)
            let befehl = "sudo bash ~/docker/gallien-hub/scripts/install-host-helper.sh"
            Text(befehl)
                .font(.caption.monospaced())
                .textSelection(.enabled)
            Button("Befehl kopieren", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = befehl
                hub.zeige("Befehl kopiert.")
            }
        } footer: {
            Text("Der Hub bleibt dabei ohne Root-Rechte. Er legt nur Aufträge aus einer festen Liste ab, die ein Dienst auf dem Server prüft und ausführt.")
        }
        .glasZeile()
    }

    @ViewBuilder
    private var auftrag: some View {
        if let laufend = stand?.running {
            Section("Läuft gerade") {
                HStack(spacing: 12) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stand?.bezeichnung(laufend.task, laufend.arg) ?? "Aufgabe").font(.body.weight(.medium))
                        if let start = laufend.started ?? laufend.ts {
                            Text("seit \(Date(timeIntervalSince1970: TimeInterval(start)), style: .relative)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .glasZeile()
        } else if let letzte = stand?.last, letzte.task != nil {
            Section("Letzte Aufgabe") {
                Button { ausgabeOffen.toggle() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: letzte.ok == true ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(letzte.ok == true ? HubFarbe.gruen : HubFarbe.rot)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stand?.bezeichnung(letzte.task, letzte.arg) ?? "Aufgabe").font(.body.weight(.medium))
                            if let ende = letzte.finished {
                                Text(["\(letzte.ok == true ? "Erledigt" : "Fehlgeschlagen") \(Format.vor(ende))", letzte.by ?? ""]
                                    .filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: ausgabeOffen ? "chevron.up" : "chevron.down").foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
                if ausgabeOffen, let ausgabe = letzte.output, !ausgabe.isEmpty {
                    ScrollView(.horizontal) {
                        Text(ausgabe)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                            .padding(.vertical, 4)
                    }
                    .frame(maxHeight: 260)
                }
            }
            .glasZeile()
        }
    }

    @ViewBuilder
    private var zustand: some View {
        if let bericht {
            Section("Zustand") {
                let updates = bericht.updates?.count ?? 0
                let sicherheit = bericht.updates?.security ?? 0
                LabeledContent {
                    Text(updates == 0 ? "Aktuell" : sicherheit > 0 ? "\(updates), davon \(sicherheit) Sicherheit" : "\(updates) verfügbar")
                        .foregroundStyle(sicherheit > 0 ? HubFarbe.bernstein : .secondary)
                } label: {
                    Label("Systemupdates", systemImage: "shippingbox")
                }
                if bericht.rebootRequired == true {
                    LabeledContent {
                        Text("Nötig").foregroundStyle(HubFarbe.bernstein)
                    } label: {
                        Label("Neustart", systemImage: "arrow.clockwise")
                    }
                }
                LabeledContent {
                    Text(bericht.dataMounted == false ? "Nicht eingehängt" : "Eingehängt")
                        .foregroundStyle(bericht.dataMounted == false ? HubFarbe.rot : .secondary)
                } label: {
                    Label("Datenplatte", systemImage: "externaldrive")
                }
                if let platte = bericht.rootDisk {
                    LabeledContent {
                        Text("\(Format.bytes(platte.free)) frei")
                    } label: {
                        Label("Systemplatte", systemImage: "internaldrive")
                    }
                }
                if let frei = bericht.dockerSpace?.types?["Images"]?.reclaimable {
                    Button { frage = Self.dockerAufraeumen() } label: {
                        LabeledContent {
                            HStack(spacing: 6) {
                                Text(Format.dockerGroesse(frei)).foregroundStyle(.secondary)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        } label: {
                            Label("Docker freigebbar", systemImage: "shippingbox.and.arrow.backward")
                        }
                    }
                    .foregroundStyle(.primary)
                    .disabled(stand?.running != nil)
                }
                if let kernel = bericht.kernel {
                    LabeledContent { Text(kernel).font(.footnote.monospaced()) } label: { Label("Kernel", systemImage: "cpu") }
                }
            }
            .glasZeile()
        }
    }

    @ViewBuilder
    private var dienste: some View {
        if let bericht {
            let ausgefallen = bericht.failedUnits ?? []
            Section {
                ForEach(ausgefallen, id: \.self) { einheit in
                    dienstZeile(name: einheit, zustand: "failed")
                }
                ForEach((bericht.services ?? []).filter { !ausgefallen.contains($0.name) }, id: \.self) { dienst in
                    dienstZeile(name: dienst.name, zustand: dienst.state ?? "unknown")
                }
            } header: {
                Text("Systemdienste")
            } footer: {
                Text("Wischen zum Neustarten.")
            }
            .glasZeile()
        }
    }

    private func dienstZeile(name: String, zustand: String) -> some View {
        let gut = zustand == "active"
        return HStack {
            Image(systemName: gut ? "checkmark.circle.fill" : zustand == "failed" ? "xmark.octagon.fill" : "pause.circle")
                .foregroundStyle(gut ? HubFarbe.gruen : zustand == "failed" ? HubFarbe.rot : .secondary)
            Text(name).font(.subheadline)
            Spacer()
            Text(Self.deutsch(zustand))
                .font(.caption).foregroundStyle(.secondary)
        }
        .swipeActions { neustartKnopf(name).tint(HubFarbe.akzent) }
        .contextMenu { neustartKnopf(name) }
    }

    private static func deutsch(_ zustand: String) -> String {
        switch zustand {
        case "active": "läuft"
        case "failed": "ausgefallen"
        case "inactive": "aus"
        case "activating", "reloading": "startet"
        case "deactivating": "stoppt"
        case "unknown", "": "unbekannt"
        default: zustand
        }
    }

    private func neustartKnopf(_ name: String) -> some View {
        Button("Neu starten", systemImage: "arrow.clockwise") {
            frage = Frage(aufgabe: "restart-unit", argument: name, titel: "\(name) neu starten",
                          text: "Der Dienst wird auf dem Server neu gestartet.")
        }
    }

    private var aufgaben: some View {
        Section("Aufgaben") {
            aufgabeKnopf("Updates installieren", symbol: "arrow.down.circle", farbe: HubFarbe.akzent) {
                Frage(aufgabe: "system-update", titel: "Updates installieren",
                      text: "Installiert alle verfügbaren Paketupdates (apt upgrade). Dienste bleiben erreichbar; danach ist eventuell ein Neustart nötig.")
            }
            aufgabeKnopf("Docker aufräumen", symbol: "trash", farbe: HubFarbe.bernstein) { Self.dockerAufraeumen() }
            aufgabeKnopf("Systemprotokolle kürzen", symbol: "doc.text.magnifyingglass", farbe: HubFarbe.violett) {
                Frage(aufgabe: "journal-cleanup", titel: "Systemprotokolle kürzen",
                      text: "Kürzt das System-Journal auf 300 MB.")
            }
            if bericht?.dataMounted == false {
                aufgabeKnopf("Datenplatte einhängen", symbol: "externaldrive.badge.plus", farbe: HubFarbe.rot) {
                    Frage(aufgabe: "mount-data", titel: "Datenplatte einhängen", text: "Hängt /mnt/data laut fstab ein.")
                }
            }
            aufgabeKnopf("Server neu starten", symbol: "arrow.clockwise", farbe: HubFarbe.rot) {
                Frage(aufgabe: "reboot", titel: "Server neu starten",
                      text: "Alle Dienste sind für ein, zwei Minuten weg. Der Hub meldet sich danach wieder.", gefaehrlich: true)
            }
        }
        .disabled(laeuft)
        .glasZeile()
    }

    private var fernsteuerung: some View {
        Section("Mehr") {
            NavigationLink { NachtwartungAnsicht() } label: {
                VerwaltungsZeile(symbol: "moon.stars.fill", farbe: HubFarbe.violett, titel: "Nachtwartung", unter: "")
            }
            NavigationLink { AenderungenAnsicht() } label: {
                VerwaltungsZeile(symbol: "arrow.uturn.backward.circle.fill", farbe: HubFarbe.bernstein, titel: "Letzte Änderungen", unter: "")
            }
            NavigationLink { ProtokollSuche() } label: {
                VerwaltungsZeile(symbol: "text.magnifyingglass", farbe: HubFarbe.akzent, titel: "Protokolle durchsuchen", unter: "")
            }
            NavigationLink { KontenAnsicht() } label: {
                VerwaltungsZeile(symbol: "person.2.fill", farbe: HubFarbe.tuerkis, titel: "Konten", unter: "")
            }
            NavigationLink { KonsoleAnsicht() } label: {
                VerwaltungsZeile(symbol: "terminal.fill", farbe: HubFarbe.rot, titel: "Root-Konsole", unter: "")
            }
        }
        .glasZeile()
    }

    private static func dockerAufraeumen() -> Frage {
        Frage(aufgabe: "docker-cleanup", titel: "Docker aufräumen",
              text: "Entfernt Images, die kein Container mehr nutzt und die älter als 7 Tage sind, dazu alte Build-Reste. Container und Daten bleiben.")
    }

    private func aufgabeKnopf(_ titel: String, symbol: String, farbe: Color, frage neu: @escaping () -> Frage) -> some View {
        Button { frage = neu() } label: {
            VerwaltungsZeile(symbol: symbol, farbe: farbe, titel: titel, unter: "")
        }
        .buttonStyle(.plain)
    }

    // MARK: Laden und Starten

    private func laden() async {
        do {
            stand = try await hub.laden("/api/host")
            fehler = nil
        } catch {
            if !error.istAbbruch { fehler = error.localizedDescription }
        }
    }

    private func starte(_ aufgabe: String, _ argument: String) async {
        if await hub.aktion("/api/host/tasks", body: ["task": aufgabe, "arg": argument]) {
            ausgabeOffen = true
            hub.nachpruefen()
            try? await Task.sleep(for: .seconds(1))
            await laden()
        }
    }
}
