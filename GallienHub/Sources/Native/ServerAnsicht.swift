import Charts
import SwiftUI

struct ServerAnsicht: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let werte = hub.messwerte
        NavigationStack {
            List {
                Section {
                    VerlaufKarte()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                Section {
                    LiveLeistung()
                }
                .glasZeile()

                Section("Jetzt") {
                    Zeile(symbol: "cpu", titel: "Prozessor", wert: Format.prozent(werte?.cpuPercent),
                          unter: werte?.host?.cpuModel, anteil: werte?.cpuPercent)
                    Zeile(symbol: "memorychip", titel: "Arbeitsspeicher", wert: Format.prozent(werte?.memory?.percent),
                          unter: "\(Format.bytes(werte?.memory?.used)) von \(Format.bytes(werte?.memory?.total))",
                          anteil: werte?.memory?.percent)
                    if let temperatur = werte?.temperature {
                        Zeile(symbol: "thermometer.medium", titel: "Temperatur",
                              wert: "\(Int(temperatur.rounded())) °C", unter: nil,
                              anteil: min(temperatur, 100), farbe: temperatur >= 80 ? HubFarbe.rot : temperatur >= 70 ? HubFarbe.bernstein : HubFarbe.tuerkis)
                    }
                    Zeile(symbol: "arrow.up.arrow.down", titel: "Netzwerk",
                          wert: "↓ \(Format.rate(werte?.network?.rxRate))", unter: "↑ \(Format.rate(werte?.network?.txRate))", anteil: nil)
                }
                .glasZeile()

                if let platten = werte?.disks?.items, !platten.isEmpty {
                    Section("Speicher") {
                        ForEach(platten, id: \.kennung) { platte in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label(platte.titel, systemImage: platte.mount == "/" ? "internaldrive" : "externaldrive")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(platte.mounted == false ? "Nicht eingebunden" : Format.prozent(platte.percent))
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(platte.mounted == false ? HubFarbe.rot : .secondary)
                                }
                                ProgressView(value: min(max((platte.percent ?? 0) / 100, 0), 1))
                                    .tint(HubFarbe.last(platte.percent ?? 0))
                                Text("\(Format.bytes(platte.free)) frei von \(Format.bytes(platte.total))\(platte.mount.map { " · \($0)" } ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                        if hub.istAdmin {
                            PlattenZustandZeile()
                            NavigationLink { AufraeumenAnsicht() } label: {
                                Label("Speicher aufräumen", systemImage: "sparkles")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                    }
                    .glasZeile()
                }

                Section("Verwaltung") {
                    if hub.istAdmin {
                        NavigationLink { ServerVerwaltung() } label: {
                            VerwaltungsZeile(symbol: "wrench.and.screwdriver.fill", farbe: HubFarbe.rot, titel: "Server-Verwaltung", unter: "Updates, Systemdienste, Aufräumen")
                        }
                    }
                    if hub.istAdmin {
                        NavigationLink { SicherheitAnsicht() } label: {
                            VerwaltungsZeile(symbol: "lock.shield.fill", farbe: HubFarbe.tuerkis, titel: "Sicherheit", unter: "Anmeldungen, Fehlversuche, Tailnet-Geräte")
                        }
                    }
                    NavigationLink { NetzwerkAnsicht() } label: {
                        VerwaltungsZeile(symbol: "network", farbe: HubFarbe.akzent, titel: "Netzwerk", unter: "Geräte und Anfragen im Heimnetz")
                    }
                    NavigationLink { SicherungsAnsicht() } label: {
                        VerwaltungsZeile(symbol: "externaldrive.badge.timemachine", farbe: HubFarbe.gruen, titel: "Backup", unter: "Sicherungen und ihre Prüfung")
                    }
                    NavigationLink { LandkartenAnsicht() } label: {
                        VerwaltungsZeile(symbol: "point.3.filled.connected.trianglepath.dotted", farbe: HubFarbe.violett, titel: "Landkarte", unter: "Wie die Dienste zusammenhängen")
                    }
                    NavigationLink { AktivitaetsAnsicht() } label: {
                        VerwaltungsZeile(symbol: "clock.arrow.circlepath", farbe: HubFarbe.bernstein, titel: "Aktivität", unter: "Wer hat wann was getan")
                    }
                }
                .glasZeile()

                Section {
                    LabeledContent("Rechner", value: werte?.host?.hostname ?? "–")
                    LabeledContent("System", value: werte?.host?.os ?? "–")
                    LabeledContent("Kerne", value: werte?.host?.cpuCores.map { String($0) } ?? "–")
                    LabeledContent("In Betrieb", value: Format.laufzeit(werte?.uptime))
                    if hub.istAdmin {
                        Button(role: .destructive) { hub.frageNachNeustart() } label: {
                            Label(werte?.host?.rebootRequired == true ? "Neustart (empfohlen)" : "Server neu starten", systemImage: "restart")
                        }
                        .accessibilityIdentifier("neustart")
                    }
                } header: {
                    Text("System")
                } footer: {
                    if let grund = werte?.host?.neustartGrund {
                        Text(grund)
                    }
                }
                .glasZeile()
            }
            .hubGrund()
            .navigationTitle("Server")
            .refreshable {
                await hub.ladeMesswerte()
                await hub.ladeVerlauf()
            }
            .task {
                while !Task.isCancelled {
                    await hub.ladeMesswerte()
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
    }
}

private struct Zeile: View {
    let symbol: String
    let titel: String
    let wert: String
    let unter: String?
    let anteil: Double?
    var farbe: Color? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(titel).font(.subheadline.weight(.semibold))
                if let unter { Text(unter).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            Text(wert)
                .font(.body.weight(.semibold).monospacedDigit())
                .contentTransition(.numericText())
            if let anteil {
                Gauge(value: min(max(anteil / 100, 0), 1)) { EmptyView() }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(farbe ?? HubFarbe.last(anteil))
                    .scaleEffect(0.5)
                    .frame(width: 28, height: 28)
            }
        }
        .padding(.vertical, 2)
        .animation(.snappy, value: wert)
    }
}

struct VerwaltungsZeile: View {
    let symbol: String
    let farbe: Color
    let titel: String
    let unter: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(farbe.gradient, in: .rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(titel).font(.body.weight(.medium))
                if !unter.isEmpty {
                    Text(unter).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Verlauf

struct VerlaufKarte: View {
    @Environment(HubStore.self) private var hub
    @State private var groesse = "cpu"

    private var reihe: [(Date, Double)] {
        hub.verlauf.compactMap { punkt in
            let wert: Double? = switch groesse {
            case "memory": punkt.memory
            case "temperature": punkt.temperature
            default: punkt.cpu
            }
            return wert.map { (punkt.zeit, $0) }
        }
    }

    private var achsenFormat: Date.FormatStyle {
        hub.verlaufBereich == "7d" ? Date.FormatStyle().weekday(.abbreviated) : Date.FormatStyle().hour().minute()
    }

    private var farbe: Color {
        switch groesse {
        case "memory": HubFarbe.violett
        case "temperature": HubFarbe.tuerkis
        default: HubFarbe.akzent
        }
    }

    var body: some View {
        @Bindable var hub = hub
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Menu {
                    Picker("Messwert", selection: $groesse) {
                        Text("Prozessor").tag("cpu")
                        Text("Speicher").tag("memory")
                        Text("Temperatur").tag("temperature")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(groesse == "memory" ? "Speicher" : groesse == "temperature" ? "Temperatur" : "Prozessor")
                            .font(.headline)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                }
                Spacer()
                Picker("Zeitraum", selection: $hub.verlaufBereich) {
                    Text("1 Std.").tag("1h")
                    Text("24 Std.").tag("24h")
                    Text("7 Tage").tag("7d")
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            if reihe.isEmpty {
                Text(hub.verlauf.isEmpty ? "Lade Verlauf …" : "Für diesen Messwert gibt es keine Daten.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                Chart {
                    ForEach(Array(reihe.enumerated()), id: \.offset) { _, punkt in
                        AreaMark(x: .value("Zeit", punkt.0), y: .value("Wert", punkt.1))
                            .foregroundStyle(LinearGradient(colors: [farbe.opacity(0.35), farbe.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Zeit", punkt.0), y: .value("Wert", punkt.1))
                            .foregroundStyle(farbe)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.monotone)
                    }
                }
                .chartYScale(domain: groesse == "temperature" ? 20...100 : 0...100)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { wert in
                        AxisGridLine().foregroundStyle(.white.opacity(0.08))
                        AxisValueLabel {
                            if let zahl = wert.as(Double.self) {
                                Text(groesse == "temperature" ? "\(Int(zahl))°" : "\(Int(zahl)) %")
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: achsenFormat)
                    }
                }
                .frame(height: 170)
            }
        }
        .glasKarte(radius: 26)
        .padding(.horizontal, 2)
        .task(id: hub.verlaufBereich) { await hub.ladeVerlauf() }
    }
}

// MARK: - Netzwerk

struct NetzwerkAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var suche = ""

    private var geraete: [Netzwerk.Geraet] {
        (hub.netzwerk?.devices ?? [])
            .filter { suche.isEmpty || $0.titel.localizedCaseInsensitiveContains(suche) || $0.ip.contains(suche) }
            .sorted { ($0.online == true ? 0 : 1, $0.titel) < ($1.online == true ? 0 : 1, $1.titel) }
    }

    var body: some View {
        List {
            if let summe = hub.netzwerk?.summary {
                Section {
                    HStack(spacing: 14) {
                        Kennzahl(wert: "\(summe.online ?? 0)", titel: "online", farbe: HubFarbe.gruen)
                        Kennzahl(wert: "\(summe.devices ?? 0)", titel: "Geräte")
                        Kennzahl(wert: (summe.queries ?? 0).formatted(.number.notation(.compactName)), titel: "Anfragen")
                        Kennzahl(wert: (summe.blocked ?? 0).formatted(.number.notation(.compactName)), titel: "blockiert", farbe: HubFarbe.rot)
                    }
                    .padding(.vertical, 4)
                }
                .glasZeile()
            }

            Section("Geräte") {
                ForEach(geraete) { geraet in
                    NavigationLink { GeraetAnsicht(geraet: geraet) } label: {
                        HStack(spacing: 12) {
                            ZustandsPunkt(farbe: geraet.online == true ? HubFarbe.gruen : Color.secondary.opacity(0.5))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(geraet.titel).font(.subheadline.weight(.semibold))
                                Text(geraet.lastDomain ?? geraet.ip).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text((geraet.queries ?? 0).formatted(.number.notation(.compactName)))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .glasZeile()

            if let plattformen = hub.netzwerk?.platforms, !plattformen.isEmpty {
                Section("Meistgenutzt") {
                    ForEach(plattformen.prefix(8)) { plattform in
                        HStack {
                            Text(plattform.name).font(.subheadline)
                            Spacer()
                            Text("\(plattform.count ?? 0)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                .glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Netzwerk")
        .searchable(text: $suche, prompt: "Gerät oder IP")
        .refreshable { await hub.ladeNetzwerk() }
        .task { await hub.ladeNetzwerk() }
        .overlay { if hub.netzwerk == nil { ProgressView() } }
    }
}

struct GeraetAnsicht: View {
    @Environment(HubStore.self) private var hub
    let geraet: Netzwerk.Geraet
    @State private var name = ""

    var body: some View {
        List {
            Section("Name") {
                TextField("Eigener Name", text: $name)
                    .submitLabel(.done)
                    .onSubmit {
                        Task {
                            if await hub.aktion("/api/network/alias", body: ["ip": geraet.ip, "name": name], erfolg: "Name gespeichert.") {
                                await hub.ladeNetzwerk()
                            }
                        }
                    }
            }
            .glasZeile()
            Section("Details") {
                LabeledContent("IP-Adresse", value: geraet.ip)
                if let host = geraet.host { LabeledContent("Hostname", value: host) }
                LabeledContent("Anfragen", value: "\(geraet.queries ?? 0)")
                LabeledContent("Blockiert", value: "\(geraet.blocked ?? 0)")
                LabeledContent("Zuletzt gesehen", value: Format.vor(geraet.lastSeen))
            }
            .glasZeile()
        }
        .hubGrund()
        .navigationTitle(geraet.titel)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = geraet.name ?? "" }
    }
}

// MARK: - Backup

struct SicherungsAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var prueft: String?

    var body: some View {
        let daten = hub.sicherungen
        let status = daten?.summary?.status
        List {
            Section {
                HStack(spacing: 16) {
                    Gauge(value: Double(daten?.summary?.score ?? 0), in: 0...100) {
                        EmptyView()
                    } currentValueLabel: {
                        Text("\(daten?.summary?.score ?? 0)").font(.title3.weight(.bold))
                    }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(status == "ready" ? HubFarbe.gruen : status == "attention" ? HubFarbe.bernstein : HubFarbe.rot)
                    .scaleEffect(1.2)
                    .frame(width: 70, height: 70)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(status == "ready" ? "Gut abgesichert" : status == "attention" ? "Fast vollständig" : "Lücken im Backup")
                            .font(.title3.weight(.bold))
                        Text("\(daten?.summary?.count ?? 0) Sicherungspunkte · \(daten?.summary?.verified ?? 0) geprüft")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
                ForEach(daten?.summary?.checks ?? [], id: \.self) { pruefung in
                    Label(pruefung.label ?? "", systemImage: pruefung.ok == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(pruefung.ok == true ? HubFarbe.gruen : HubFarbe.bernstein)
                }
            }
            .glasZeile()

            if hub.istAdmin {
                Section {
                    NavigationLink { WiederherstellenAnsicht() } label: {
                        Label("Wiederherstellen", systemImage: "clock.arrow.circlepath")
                    }
                    ArbeitsKnopf {
                        if await hub.aktion("/api/resilience/backups/hub") { await hub.ladeSicherungen() }
                    } label: {
                        Label("Hub jetzt sichern", systemImage: "externaldrive.badge.plus")
                    }
                    if let plan = daten?.schedule {
                        LabeledContent("Automatisch", value: plan.enabled == true ? "alle \(plan.intervalHours ?? 24) Std., \(plan.retention ?? 7) behalten" : "aus")
                    }
                }
                .glasZeile()
            }

            Section("Sicherungspunkte") {
                ForEach(daten?.points ?? []) { punkt in
                    HStack(spacing: 12) {
                        Image(systemName: symbol(fuer: punkt))
                            .foregroundStyle(punkt.verification?.status == "ok" ? HubFarbe.gruen : .secondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(punkt.name ?? punkt.id).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text("\(Format.bytes(punkt.size)) · \(alter(punkt.ageSeconds))\(pruefText(punkt))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if prueft == punkt.id { ProgressView() }
                    }
                    .swipeActions {
                        if hub.istAdmin {
                            Button("Prüfen") {
                                prueft = punkt.id
                                Task {
                                    await hub.aktion("/api/resilience/backups/\(HubAdresse.pfad(punkt.id))/verify", erfolg: "Prüfung abgeschlossen.")
                                    await hub.ladeSicherungen()
                                    prueft = nil
                                }
                            }
                            .tint(HubFarbe.akzent)
                        }
                    }
                }
            }
            .glasZeile()
        }
        .hubGrund()
        .navigationTitle("Backup")
        .refreshable { await hub.ladeSicherungen() }
        .task { await hub.ladeSicherungen() }
        .overlay { if daten == nil { ProgressView() } }
    }

    private func symbol(fuer punkt: Sicherungen.Punkt) -> String {
        switch punkt.verification?.status ?? "" {
        case "ok": "checkmark.shield.fill"
        case "partial": "exclamationmark.shield.fill"
        case "failed", "error": "xmark.shield.fill"
        default: "shield"
        }
    }

    private func alter(_ sekunden: Double?) -> String {
        guard let sekunden else { return "–" }
        return Date(timeIntervalSinceNow: -sekunden).formatted(.relative(presentation: .named))
    }

    private func pruefText(_ punkt: Sicherungen.Punkt) -> String {
        switch punkt.verification?.status ?? "" {
        case "ok": " · geprüft"
        case "partial": " · teilweise geprüft"
        case "failed", "error": " · Prüfung fehlgeschlagen"
        default: ""
        }
    }
}

// MARK: - Landkarte

struct LandkartenAnsicht: View {
    @Environment(HubStore.self) private var hub

    private var gruppen: [(String, [Landkarte.Knoten])] {
        let knoten = hub.landkarte?.nodes ?? []
        let gruppiert = Dictionary(grouping: knoten) { $0.project ?? $0.category ?? "Einzeln" }
        return gruppiert.keys.sorted().map { ($0, gruppiert[$0]!.sorted { ($0.name ?? "") < ($1.name ?? "") }) }
    }

    private func verbindungen(_ knoten: Landkarte.Knoten) -> [String] {
        let kanten = hub.landkarte?.edges ?? []
        let namen = Dictionary((hub.landkarte?.nodes ?? []).map { ($0.id, $0.name ?? $0.id) }, uniquingKeysWith: { erster, _ in erster })
        return kanten.filter { $0.source == knoten.id }.compactMap { namen[$0.target] }
    }

    var body: some View {
        List {
            ForEach(gruppen, id: \.0) { gruppe, knoten in
                Section(gruppe) {
                    ForEach(knoten) { eintrag in
                        HStack(alignment: .top, spacing: 12) {
                            ZustandsPunkt(farbe: eintrag.health == "unhealthy" ? HubFarbe.rot : eintrag.state == "running" ? HubFarbe.gruen : Color.secondary)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(eintrag.name ?? eintrag.id).font(.subheadline.weight(.semibold))
                                let ziele = verbindungen(eintrag)
                                if !ziele.isEmpty {
                                    Text("→ " + ziele.joined(separator: ", "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Landkarte")
        .refreshable { await hub.ladeLandkarte() }
        .task { await hub.ladeLandkarte() }
        .overlay { if hub.landkarte == nil { ProgressView() } }
    }
}

// MARK: - Aktivität

struct AktivitaetsAnsicht: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        List {
            ForEach(hub.protokoll) { eintrag in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(eintrag.detail ?? eintrag.action ?? "Aktion").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(Format.vor(eintrag.ts)).font(.caption2).foregroundStyle(.tertiary)
                    }
                    Text("\(eintrag.username ?? "System") · \(eintrag.target ?? "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
            .glasZeile()
        }
        .hubGrund()
        .navigationTitle("Aktivität")
        .refreshable { await hub.ladeProtokoll() }
        .task { await hub.ladeProtokoll() }
        .overlay {
            if hub.protokoll.isEmpty { LeerHinweis(titel: "Noch nichts passiert", symbol: "clock") }
        }
    }
}
