import SwiftUI

struct DiensteAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var suche = ""
    @State private var nurProbleme = false
    @State private var abgeschaltetOffen = false
    @State private var neuOffen = false

    var body: some View {
        @Bindable var hub = hub
        NavigationStack(path: $hub.dienstePfad) {
            Group {
                switch hub.diensteAbschnitt {
                case 1: KatalogListe(suche: suche)
                case 2: UpdateListe(suche: suche)
                default: installiert
                }
            }
            .contentMargins(.top, 10, for: .scrollContent)
            .hubGrund()
            // Eine Suche für alle drei Bereiche — sonst springt die Umschaltleiste beim Wechsel.
            .searchable(text: $suche, prompt: hub.diensteAbschnitt == 1 ? "Apps suchen" : hub.diensteAbschnitt == 2 ? "Updates durchsuchen" : "Dienste durchsuchen")
            .onChange(of: hub.diensteAbschnitt) { suche = "" }
            .navigationTitle("Dienste")
            // Großer Titel im Balken: bleibt scharf über der festen Umschaltleiste.
            .toolbarTitleDisplayMode(.inlineLarge)
            .safeAreaBar(edge: .top, spacing: 0) {
                Picker("Ansicht", selection: $hub.diensteAbschnitt) {
                    Text("Installiert").tag(0)
                    Text("App-Store").tag(1)
                    Text("Updates").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .navigationDestination(for: Container.self) { DienstDetail(dienstID: $0.id, name: $0.name) }
            .navigationDestination(for: Katalog.App.self) { KatalogDetail(app: $0) }
        }
    }

    private func passt(_ dienst: Container) -> Bool {
        suche.isEmpty || dienst.titel.localizedCaseInsensitiveContains(suche) ||
            (dienst.description ?? "").localizedCaseInsensitiveContains(suche) ||
            (dienst.name ?? "").localizedCaseInsensitiveContains(suche)
    }

    /// Absichtlich gestoppte Dienste stehen nicht zwischen den laufenden.
    private var abgeschaltet: [Container] {
        hub.container.filter { $0.abgeschaltet && passt($0) && !nurProbleme }
            .sorted { $0.titel.localizedCompare($1.titel) == .orderedAscending }
    }

    private var gruppen: [(String, [Container])] {
        let gefiltert = hub.container.filter { dienst in
            !dienst.abgeschaltet && (!nurProbleme || dienst.gestoert) && passt(dienst)
        }
        let sortiert = Dictionary(grouping: gefiltert, by: \.kategorie)
        return sortiert.keys.sorted().map { ($0, sortiert[$0]!.sorted { $0.titel.localizedCompare($1.titel) == .orderedAscending }) }
    }

    private var installiert: some View {
        List {
            Section {
                HStack(spacing: 18) {
                    let gestoert = hub.gestoerteDienste.count
                    Kennzahl(wert: "\(hub.laufend)", titel: "laufen", farbe: HubFarbe.gruen)
                    Kennzahl(wert: "\(gestoert)", titel: "gestört", farbe: gestoert > 0 ? HubFarbe.rot : .secondary)
                    Kennzahl(wert: "\(hub.container.filter(\.abgeschaltet).count)", titel: "abgeschaltet", farbe: .secondary)
                }
                .padding(.vertical, 4)
            }
            .glasZeile()

            ForEach(gruppen, id: \.0) { kategorie, dienste in
                Section {
                    ForEach(dienste) { dienst in
                        NavigationLink(value: dienst) {
                            DienstZeile(dienst: dienst)
                        }
                        .contextMenu { DienstMenue(dienst: dienst) }
                        // Ganz durchgewischt startete der Dienst sonst ungefragt neu.
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if dienst.steuerbar {
                                if dienst.laeuft {
                                    Button { Task { await hub.steuere(dienst, "restart") } } label: {
                                        Label("Neustart", systemImage: "arrow.clockwise")
                                    }
                                    .tint(HubFarbe.akzent)
                                } else {
                                    Button { Task { await hub.steuere(dienst, "start") } } label: {
                                        Label("Starten", systemImage: "play.fill")
                                    }
                                    .tint(HubFarbe.gruen)
                                }
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button { hub.umschaltenFavorit(dienst) } label: {
                                Label(hub.istFavorit(dienst) ? "Lösen" : "Anheften", systemImage: hub.istFavorit(dienst) ? "star.slash.fill" : "star.fill")
                            }
                            .tint(HubFarbe.bernstein)
                        }
                    }
                } header: {
                    Text("\(kategorie) · \(dienste.count)")
                }
                .glasZeile()
            }

            if !abgeschaltet.isEmpty {
                let offen = abgeschaltetOffen || !suche.isEmpty
                Section {
                    ForEach(offen ? abgeschaltet : []) { dienst in
                        NavigationLink(value: dienst) {
                            DienstZeile(dienst: dienst)
                        }
                        .contextMenu { DienstMenue(dienst: dienst) }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if dienst.steuerbar {
                                Button { Task { await hub.steuere(dienst, "start") } } label: {
                                    Label("Starten", systemImage: "play.fill")
                                }
                                .tint(HubFarbe.gruen)
                            }
                        }
                    }
                } header: {
                    Button {
                        withAnimation(.snappy) { abgeschaltetOffen.toggle() }
                    } label: {
                        HStack {
                            Text("Abgeschaltet · \(abgeschaltet.count)")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .rotationEffect(.degrees(offen ? 90 : 0))
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(offen ? "Zuklappen" : "Aufklappen")
                } footer: {
                    if !offen { Text("Bleiben aus, bis du sie startest.") }
                }
                .glasZeile()
            }

            if gruppen.isEmpty, abgeschaltet.isEmpty, !hub.container.isEmpty {
                if suche.isEmpty {
                    ContentUnavailableView {
                        Label("Keine Probleme", systemImage: "checkmark.seal")
                    } actions: {
                        Button("Alle zeigen") { nurProbleme = false }.buttonStyle(.glass)
                    }
                    .listRowBackground(Color.clear)
                } else {
                    LeerHinweis(titel: "Nichts gefunden", symbol: "magnifyingglass", text: "Kein Dienst passt zu „\(suche)“.")
                        .listRowBackground(Color.clear)
                }
            }
        }
        .animation(.snappy, value: abgeschaltet.map(\.id))
        .sensoryFeedback(.selection, trigger: hub.favoriten)
        .refreshable { await hub.ladeContainer() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Nur Probleme", isOn: $nurProbleme)
                    if hub.istAdmin {
                        Button("Neuer Dienst", systemImage: "plus") { neuOffen = true }
                    }
                } label: {
                    Image(systemName: nurProbleme ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel(nurProbleme ? "Filter: nur Probleme" : "Filter")
            }
        }
        .navigationDestination(isPresented: $neuOffen) { NeuerDienstAnsicht() }
        .overlay {
            if hub.container.isEmpty {
                LadeStand(fehler: hub.ladeFehler[.container]) { await hub.ladeContainer() }
            }
        }
    }
}

struct DienstZeile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.dynamicTypeSize) private var schrift
    let dienst: Container

    var body: some View {
        HStack(spacing: 12) {
            DienstSymbol(icon: dienst.icon, schluessel: dienst.name ?? dienst.id, groesse: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(dienst.titel).font(.body.weight(.semibold)).lineLimit(1)
                    if hub.istFavorit(dienst) {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(HubFarbe.bernstein)
                    }
                }
                Text(dienst.description ?? dienst.image ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if let arbeit = hub.dienstArbeit[dienst.id] {
                    ProgressView().controlSize(.mini)
                    Text(arbeit)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                } else {
                    ZustandsPunkt(farbe: dienst.ungesund ? HubFarbe.rot : dienst.laeuft ? HubFarbe.gruen : Color.secondary)
                    // Große Schrift braucht den Platz für den Namen; der Punkt sagt dasselbe.
                    if !schrift.isAccessibilitySize || dienst.gestoert {
                        Text(dienst.zustandText)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .animation(.snappy, value: hub.dienstArbeit[dienst.id])
        }
        .padding(.vertical, 2)
    }
}

/// Dasselbe Menü beim langen Drücken, überall wo ein Dienst auftaucht.
struct DienstMenue: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.openURL) private var oeffnen
    let dienst: Container

    var body: some View {
        if dienst.startAdresse() != nil {
            Button { Task { await hub.oeffne(dienst, mit: oeffnen) } } label: { Label("Öffnen", systemImage: "arrow.up.forward.app") }
            if dienst.sso == "seerr", hub.istAdmin, !hub.seerrKonten.isEmpty {
                Menu {
                    ForEach(hub.seerrKonten) { konto in
                        Button(konto.name) { Task { await hub.oeffne(dienst, mit: oeffnen, als: konto) } }
                    }
                } label: {
                    Label("Öffnen als …", systemImage: "person.crop.circle")
                }
            }
        }
        Button { hub.umschaltenFavorit(dienst) } label: {
            Label(hub.istFavorit(dienst) ? "Von Favoriten lösen" : "Als Favorit anheften",
                  systemImage: hub.istFavorit(dienst) ? "star.slash" : "star")
        }
        if dienst.steuerbar, hub.dienstArbeit[dienst.id] == nil {
            Divider()
            if dienst.laeuft {
                Button { Task { await hub.steuere(dienst, "restart") } } label: { Label("Neu starten", systemImage: "arrow.clockwise") }
                Button(role: .destructive) { hub.stoppFrage = dienst } label: { Label("Stoppen …", systemImage: "stop.fill") }
            } else {
                Button { Task { await hub.steuere(dienst, "start") } } label: { Label("Starten", systemImage: "play.fill") }
            }
        }
    }
}

// MARK: - Detail

struct DienstDetail: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.openURL) private var oeffnen
    @Environment(\.dismiss) private var schliessen
    let dienstID: String
    var name: String?
    @State private var statistik: ContainerStatistik?
    @State private var sichtbar = false
    @State private var frage: String?

    private var dienst: Container? { hub.dienst(id: dienstID, name: name) }
    /// Entfernt und wieder zurück auf dieser Seite: Hier gibt es nichts mehr zu sehen.
    private var erledigt: Bool { sichtbar && dienst == nil && name.map { hub.entfernteDienste.contains($0) } == true }

    var body: some View {
        Group {
            if let dienst {
                inhalt(dienst)
            } else if hub.container.isEmpty {
                LadeStand(fehler: hub.ladeFehler[.container]) { await hub.ladeContainer() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LeerHinweis(titel: "Dienst nicht gefunden", symbol: "shippingbox")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { sichtbar = true }
        .onDisappear { sichtbar = false }
        .onChange(of: erledigt) { _, neu in
            guard neu else { return }
            // Erst den Übergang zu Ende laufen lassen.
            Task { try? await Task.sleep(for: .milliseconds(450)); schliessen() }
        }
        .hubGrund()
        .kleinerTitel()
    }

    private func inhalt(_ dienst: Container) -> some View {
        List {
            Section {
                VStack(spacing: 14) {
                    DienstSymbol(icon: dienst.icon, schluessel: dienst.name ?? dienst.id, groesse: 84)
                    VStack(spacing: 4) {
                        Text(dienst.titel).font(.title2.weight(.bold))
                        if let text = dienst.description {
                            Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                    }
                    .verblasstUnterDerLeiste()
                    HStack(spacing: 6) {
                        ZustandsPunkt(farbe: dienst.ungesund ? HubFarbe.rot : dienst.laeuft ? HubFarbe.gruen : Color.secondary)
                        Text(dienst.zustandText).font(.subheadline.weight(.semibold))
                        if let status = Format.dockerStatus(dienst.status) { Text("· \(status)").font(.subheadline).foregroundStyle(.secondary) }
                    }
                    .verblasstUnterDerLeiste()
                    HStack(spacing: 10) {
                        if dienst.startAdresse() != nil {
                            Button { Task { await hub.oeffne(dienst, mit: oeffnen) } } label: {
                                Label("Öffnen", systemImage: "arrow.up.forward.app").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .tint(.white)
                            .foregroundStyle(.black)
                        }
                        Button { hub.umschaltenFavorit(dienst) } label: {
                            Image(systemName: hub.istFavorit(dienst) ? "star.fill" : "star")
                                .foregroundStyle(HubFarbe.bernstein)
                        }
                        .accessibilityLabel(hub.istFavorit(dienst) ? "Von Favoriten lösen" : "Als Favorit anheften")
                        .buttonStyle(.glass)
                    }
                    .controlSize(.large)
                    .verblasstUnterDerLeiste()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            if dienst.sso == "seerr", hub.istAdmin, !hub.seerrKonten.isEmpty {
                Section {
                    ForEach(hub.seerrKonten) { konto in
                        Button {
                            Task { await hub.oeffne(dienst, mit: oeffnen, als: konto) }
                        } label: {
                            Label(konto.name, systemImage: "person.crop.circle")
                        }
                    }
                } header: {
                    Text("Öffnen als")
                }
                .glasZeile()
            }

            if dienst.steuerbar {
                Section("Steuern") {
                    if let arbeit = hub.dienstArbeit[dienst.id] {
                        ArbeitsZeile(text: arbeit)
                    } else if dienst.laeuft {
                        Button { frage = "restart" } label: { Label("Neu starten", systemImage: "arrow.clockwise") }
                        Button(role: .destructive) { frage = "stop" } label: { RotesLabel("Stoppen", symbol: "stop.fill") }
                            .tint(.red)
                    } else {
                        Button { Task { await hub.steuere(dienst, "start") } } label: { Label("Starten", systemImage: "play.fill") }
                    }
                }
                .glasZeile()
            } else if dienst.`protected` == true {
                Section {
                    if dienst.hostRestart == true {
                        ArbeitsKnopf {
                            _ = await hub.aktion("/api/containers/\(HubAdresse.pfad(dienst.id))/restart")
                            try? await Task.sleep(for: .seconds(8))
                            await hub.ladeContainer()
                        } label: { Label("Über den Server neu starten", systemImage: "arrow.clockwise") }
                    }
                } header: {
                    Text("Steuern")
                } footer: {
                    Text(dienst.hostRestart == true
                         ? "Geschützter Systemdienst: Stoppen geht nicht, Neustarten über den Server-Helfer."
                         : "Geschützter Systemdienst – Steuerung nur am Server.")
                }
                .glasZeile()
            }

            if dienst.laeuft, let statistik {
                Section("Verbrauch") {
                    LabeledContent("Prozessor", value: Format.prozent(statistik.cpuPercent))
                    LabeledContent("Arbeitsspeicher", value: "\(Format.bytes(statistik.memoryUsage)) (\(Format.prozent(statistik.memoryPercent)))")
                }
                .glasZeile()
            }

            Section("Details") {
                if let image = dienst.image { LabeledContent("Image") { Text(image).font(.caption.monospaced()).multilineTextAlignment(.trailing) } }
                if let projekt = dienst.project { LabeledContent("Projekt", value: projekt) }
                LabeledContent("Kategorie", value: dienst.kategorie)
                ForEach(Array((dienst.ports ?? []).enumerated()), id: \.offset) { _, port in
                    if let oeffentlich = port.`public` {
                        LabeledContent("Port", value: "\(oeffentlich) → \(port.`private` ?? 0)/\(port.type ?? "tcp")")
                    }
                }
                NavigationLink {
                    ProtokollAnsicht(dienst: dienst)
                } label: {
                    Label("Protokoll", systemImage: "text.alignleft")
                }
                if hub.istAdmin, let name = dienst.name, dienst.project != nil {
                    NavigationLink {
                        DienstEinstellungenAnsicht(name: name, titel: dienst.titel)
                    } label: {
                        Label("Einstellungen", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .glasZeile()
        }
        .titelBeimRollen(dienst.titel)
        .refreshable { await laden(dienst) }
        .task { await laden(dienst) }
        .rueckfrage(frage == "stop" ? "\(dienst.titel) stoppen?" : "\(dienst.titel) neu starten?",
                            isPresented: Binding(get: { frage != nil }, set: { if !$0 { frage = nil } }),
                            presenting: frage) { aktion in
            Button(aktion == "stop" ? "Stoppen" : "Neu starten", role: aktion == "stop" ? .destructive : nil) {
                Task { await hub.steuere(dienst, aktion) }
            }
        } message: { aktion in
            Text(aktion == "stop" ? "Der Dienst bleibt aus, bis du ihn wieder startest – auch nach einem Neustart des Servers." : "Der Dienst ist für einige Sekunden nicht erreichbar.")
        }
    }

    private func laden(_ dienst: Container) async {
        await hub.ladeContainer()
        guard dienst.laeuft else { return }
        statistik = try? await hub.laden("/api/containers/\(HubAdresse.pfad(dienst.id))/stats")
    }
}

struct ProtokollAnsicht: View {
    @Environment(HubStore.self) private var hub
    let dienst: Container
    @State private var text: String?
    @State private var fehler: String?

    var body: some View {
        ScrollView {
            ScrollViewReader { leser in
                MarkierbarerText(text: text ?? "", stil: .protokoll)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .id("text")
                    .onChange(of: text) { _, _ in leser.scrollTo("text", anchor: .bottom) }
            }
        }
        .hubGrund()
        .overlay { if text == nil { LadeStand(fehler: fehler) { await laden() } } }
        .navigationTitle("Protokoll")
        .kleinerTitel()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ArbeitsKnopf(stil: .anstelle) { await laden() } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Neu laden")
            }
            if let text {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: text) { Image(systemName: "square.and.arrow.up") }
                }
            }
        }
        .task { await laden() }
    }

    private func laden() async {
        do {
            let antwort: ContainerProtokoll = try await hub.frisch("/api/containers/\(HubAdresse.pfad(dienst.id))/logs?tail=300")
            text = antwort.logs.flatMap { $0.isEmpty ? nil : $0 } ?? "Keine Einträge."
            fehler = nil
        } catch {
            guard !error.istAbbruch else { return }
            fehler = error.localizedDescription
            if text != nil { hub.melde(error) }
        }
    }
}

// MARK: - App-Store

struct KatalogListe: View {
    @Environment(HubStore.self) private var hub
    let suche: String

    private var gruppen: [(String, [Katalog.App])] {
        let apps = (hub.katalog?.apps ?? []).filter {
            suche.isEmpty || ($0.name ?? $0.slug).localizedCaseInsensitiveContains(suche) || ($0.tagline ?? "").localizedCaseInsensitiveContains(suche)
        }
        let gruppiert = Dictionary(grouping: apps) { $0.category ?? "Sonstiges" }
        return gruppiert.keys.sorted().map { ($0, gruppiert[$0]!.sorted { ($0.name ?? "") < ($1.name ?? "") }) }
    }

    var body: some View {
        List {
            ForEach(gruppen, id: \.0) { kategorie, apps in
                Section(kategorie) {
                    ForEach(apps) { app in
                        NavigationLink(value: app) {
                            HStack(spacing: 12) {
                                DienstSymbol(icon: app.icon, schluessel: app.slug, groesse: 40)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(app.name ?? app.slug).font(.body.weight(.semibold))
                                    Text(app.tagline ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer(minLength: 8)
                                if app.installiert || app.vorhanden {
                                    Text(app.installiert ? "Installiert" : "Vorhanden")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(HubFarbe.gruen)
                                }
                            }
                        }
                    }
                }
                .glasZeile()
            }
        }
        .refreshable { await hub.ladeKatalog() }
        .task { if hub.katalog == nil { await hub.ladeKatalog() } }
        .overlay {
            if hub.katalog == nil {
                LadeStand(fehler: hub.ladeFehler[.katalog]) { await hub.ladeKatalog() }
            } else if gruppen.isEmpty {
                LeerHinweis(titel: "Nichts gefunden", symbol: "magnifyingglass", text: "Keine App passt zu „\(suche)“.")
            }
        }
    }
}

struct KatalogDetail: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.openURL) private var oeffnen
    private let vorlage: Katalog.App
    @State private var port = ""
    @State private var entfernenFragen = false

    init(app: Katalog.App) { vorlage = app }

    /// Immer der frische Stand: Nach dem Installieren steht hier „Entfernen“.
    private var app: Katalog.App { hub.katalog?.apps.first { $0.slug == vorlage.slug } ?? vorlage }
    private var arbeit: String? { hub.installationen[vorlage.slug] }
    private var gewuenschterPort: Int? { Int(port).flatMap { (1_024...65_535).contains($0) ? $0 : nil } }

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    DienstSymbol(icon: app.icon, schluessel: app.slug, groesse: 84)
                    Text(app.name ?? app.slug).font(.title2.weight(.bold))
                    if let tagline = app.tagline { Text(tagline).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            if let text = app.description {
                Section("Beschreibung") { Text(text).font(.subheadline) }.glasZeile()
            }

            Section {
                if app.installiert {
                    Label("Über den Hub installiert", systemImage: "checkmark.seal.fill").foregroundStyle(HubFarbe.gruen)
                    Button(role: .destructive) { entfernenFragen = true } label: { RotesLabel("Entfernen …", symbol: "trash") }
                        .tint(.red)
                } else if app.vorhanden {
                    Label("Läuft bereits auf dem Server", systemImage: "checkmark.circle.fill").foregroundStyle(HubFarbe.gruen)
                } else {
                    LabeledContent("Port") {
                        TextField("Port", text: $port)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    .disabled(arbeit != nil)
                    if let arbeit {
                        ArbeitsZeile(text: arbeit)
                    } else if hub.istAdmin {
                        Button {
                            guard let gewuenschterPort else { return }
                            Task { await hub.installiere(app, port: gewuenschterPort) }
                        } label: {
                            HStack {
                                Text("Installieren").font(.headline)
                                Spacer()
                                Image(systemName: "arrow.down.circle.fill")
                            }
                        }
                        .disabled(gewuenschterPort == nil)
                    }
                }
            } header: {
                Text("Installation")
            } footer: {
                if !app.vorhanden, !app.installiert, gewuenschterPort == nil { Text("Erlaubt sind 1024 bis 65535.") }
            }
            .glasZeile()

            Section("Technik") {
                if let image = app.image { LabeledContent("Image") { Text(image).font(.caption.monospaced()) } }
                if let docs = app.docs, let url = URL(string: docs) {
                    Button { oeffnen(url) } label: { Label("Dokumentation", systemImage: "book") }
                }
            }
            .glasZeile()
        }
        .hubGrund()
        .tastaturFertig()
        .navigationTitle(app.name ?? app.slug)
        .kleinerTitel()
        .onAppear { if port.isEmpty, let standard = app.defaultPort { port = String(standard) } }
        .rueckfrage("\(app.name ?? app.slug) entfernen?", isPresented: $entfernenFragen) {
            Button("Entfernen", role: .destructive) {
                Task {
                    if await hub.aktion("/api/catalog/\(HubAdresse.pfad(app.slug))/remove") {
                        await hub.ladeKatalog()
                        await hub.ladeContainer()
                    }
                }
            }
        } message: {
            Text("Der Container wird gelöscht. Die Daten der App bleiben liegen.")
        }
    }
}

// MARK: - Updates

struct UpdateListe: View {
    @Environment(HubStore.self) private var hub
    let suche: String
    @State private var bestaetigen: Aktualisierungen.Eintrag?
    @State private var zuruecknehmen: Aktualisierungen.Eintrag?
    @State private var watchtowerZurueck: Aktualisierungen.Eintrag?
    /// Laufende Updates über den Server-Helfer, je Container.
    @State private var hostArbeit: [String: String] = [:]

    private var eintraege: [Aktualisierungen.Eintrag] {
        (hub.aktualisierungen?.items ?? []).filter {
            suche.isEmpty || ($0.name ?? "").localizedCaseInsensitiveContains(suche) || ($0.image ?? "").localizedCaseInsensitiveContains(suche)
        }.sorted {
            ($0.available == true ? 0 : 1, $0.name ?? "") < ($1.available == true ? 0 : 1, $1.name ?? "")
        }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 18) {
                    Kennzahl(wert: "\(hub.aktualisierungen?.summary?.available ?? 0)", titel: "verfügbar",
                             farbe: (hub.aktualisierungen?.summary?.available ?? 0) > 0 ? HubFarbe.bernstein : .primary)
                    Kennzahl(wert: "\(hub.aktualisierungen?.summary?.checked ?? 0)", titel: "geprüft")
                    Kennzahl(wert: "\(hub.aktualisierungen?.summary?.managed ?? 0)", titel: "verwaltet")
                }
                .padding(.vertical, 4)
                if let suche = hub.updateSuche {
                    ArbeitsZeile(text: suche)
                } else if let zuletzt = hub.aktualisierungen?.schedule?.lastScan, zuletzt > 0 {
                    Text("Zuletzt geprüft \(Format.vor(zuletzt))").font(.caption).foregroundStyle(.secondary)
                }
                if hub.istAdmin {
                    NavigationLink { WatchtowerAnsicht() } label: {
                        Label("Watchtower", systemImage: "moon.stars.fill")
                    }
                    NavigationLink { StapelAnsicht() } label: {
                        Label("Stacks", systemImage: "square.stack.3d.up.fill")
                    }
                }
            } footer: {
                Text("Klappt ein Update nicht, kommt die alte Version zurück.")
            }
            .glasZeile()

            Section {
                ForEach(eintraege) { eintrag in
                    HStack(spacing: 12) {
                        Image(systemName: eintrag.available == true ? "arrow.up.circle.fill" : "checkmark.circle")
                            .font(.title3)
                            .foregroundStyle(eintrag.available == true ? HubFarbe.bernstein : HubFarbe.gruen)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(eintrag.name ?? eintrag.image ?? "Container").font(.subheadline.weight(.semibold))
                                if eintrag.auto == true {
                                    Image(systemName: "moon.fill").font(.caption2).foregroundStyle(HubFarbe.violett)
                                        .accessibilityLabel("wird nachts aktualisiert")
                                }
                            }
                            Text(eintrag.error ?? eintrag.image ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if let name = eintrag.containerName, let arbeit = hostArbeit[name] {
                            ArbeitsZeile(text: arbeit)
                                .frame(maxWidth: 150, alignment: .trailing)
                        } else if eintrag.hostUpdate == true, eintrag.available == true {
                            Button("Update") { bestaetigen = eintrag }
                                .buttonStyle(.glassProminent)
                                .tint(HubFarbe.akzent)
                                .controlSize(.small)
                        } else if let slug = eintrag.slug, let arbeit = hub.updateArbeit[slug] {
                            ArbeitsZeile(text: arbeit)
                                .frame(maxWidth: 150, alignment: .trailing)
                        } else if eintrag.available == true, eintrag.slug != nil, eintrag.`protected` != true {
                            Button("Update") { bestaetigen = eintrag }
                                .buttonStyle(.glassProminent)
                                .tint(HubFarbe.akzent)
                                .controlSize(.small)
                        }
                    }
                    .contextMenu {
                        if let name = eintrag.containerName {
                            if eintrag.autoSwitchable == true {
                                let an = eintrag.auto == true
                                Button(an ? "Von Watchtower ausnehmen" : "Nachts von Watchtower aktualisieren",
                                       systemImage: an ? "moon.zzz" : "moon.fill") {
                                    Task {
                                        await hostLauf(eintrag, "/api/watchtower/containers/\(HubAdresse.pfad(name))",
                                                       ["enabled": !an], an ? "Wird ausgenommen …" : "Wird aufgenommen …")
                                    }
                                }
                            } else if let grund = eintrag.autoReason {
                                Text("Watchtower: \(grund)")
                            }
                            if eintrag.hostUpdate == true, eintrag.lastUpdate != nil {
                                Button("Letztes Update zurücknehmen", systemImage: "arrow.uturn.backward", role: .destructive) {
                                    zuruecknehmen = eintrag
                                }
                            } else if eintrag.watchtowerChange != nil {
                                Button("Watchtower-Update zurücknehmen", systemImage: "arrow.uturn.backward", role: .destructive) {
                                    watchtowerZurueck = eintrag
                                }
                            }
                        }
                    }
                }
                if hub.aktualisierungen == nil {
                    LadeZeile(fehler: hub.ladeFehler[.updates]) { await hub.ladeAktualisierungen() }
                } else if eintraege.isEmpty {
                    Text(suche.isEmpty ? "Noch nichts geprüft." : "Kein Container passt zu „\(suche)“.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Container")
            } footer: {
                if !eintraege.isEmpty { Text("Lange tippen für mehr.") }
            }
            .glasZeile()
        }
        .rueckfrage("Watchtower-Update von \(watchtowerZurueck?.name ?? "") zurücknehmen?",
                            isPresented: Binding(get: { watchtowerZurueck != nil }, set: { if !$0 { watchtowerZurueck = nil } }),
                            presenting: watchtowerZurueck) { eintrag in
            Button("Zurücknehmen", role: .destructive) {
                Task {
                    await hostLauf(eintrag, "/api/watchtower/undo/\(HubAdresse.pfad(eintrag.containerName ?? ""))", [:],
                                   "Altes Image wird eingesetzt …")
                }
            }
        } message: { eintrag in
            Text(eintrag.watchtowerChange?.kept == true
                 ? "Der Container startet wieder mit dem Image von vorher. Damit Watchtower ihn nicht gleich wieder aktualisiert, danach ausnehmen."
                 : "Watchtower hat das alte Image vermutlich schon gelöscht. Unter Watchtower „Alte Images behalten“ einschalten, dann klappt es beim nächsten Mal.")
        }
        .rueckfrage("Letztes Update von \(zuruecknehmen?.name ?? "") zurücknehmen?",
                            isPresented: Binding(get: { zuruecknehmen != nil }, set: { if !$0 { zuruecknehmen = nil } }),
                            presenting: zuruecknehmen) { eintrag in
            Button("Zurücknehmen", role: .destructive) {
                Task { await hostAufgabe(eintrag, "update-undo", "Altes Image wird eingesetzt …") }
            }
        } message: { eintrag in
            Text("Der Dienst startet wieder mit dem Image von vor dem Update."
                 + ((eintrag.lastUpdate?.backups ?? []).isEmpty ? "" : " Hat das neue Image die Datenbank umgebaut, danach unter Backup › Wiederherstellen den Rückfallpunkt vom Update zurückspielen."))
        }
        .refreshable { await hub.ladeAktualisierungen() }
        .task { if hub.aktualisierungen == nil { await hub.ladeAktualisierungen() } }
        .toolbar {
            if hub.istAdmin {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await hub.sucheAktualisierungen() } } label: {
                        if hub.updateSuche != nil { ProgressView() } else { Label("Jetzt prüfen", systemImage: "arrow.clockwise") }
                    }
                    .disabled(hub.updateSuche != nil)
                }
            }
        }
        .rueckfrage("\(bestaetigen?.name ?? "Container") aktualisieren?",
                            isPresented: Binding(get: { bestaetigen != nil }, set: { if !$0 { bestaetigen = nil } }),
                            presenting: bestaetigen) { eintrag in
            Button("Aktualisieren") {
                if eintrag.hostUpdate == true {
                    Task { await hostAufgabe(eintrag, "compose-update", "Neues Image wird geladen …") }
                } else if let slug = eintrag.slug {
                    Task { await hub.aktualisiere(slug: slug, name: eintrag.name ?? slug) }
                }
            }
        } message: { eintrag in
            Text(eintrag.hostUpdate == true
                 ? "Der Server sichert vorher die Datenbank des Dienstes. Startet das neue Image nicht, läuft automatisch wieder das alte."
                 : "Der Dienst ist während des Updates kurz nicht erreichbar.")
        }
    }

    private func hostAufgabe(_ eintrag: Aktualisierungen.Eintrag, _ aufgabe: String, _ text: String) async {
        await hostLauf(eintrag, "/api/host/tasks", ["task": aufgabe, "arg": eintrag.containerName ?? ""], text)
    }

    private func hostLauf(_ eintrag: Aktualisierungen.Eintrag, _ pfad: String, _ body: [String: Any], _ text: String) async {
        guard let name = eintrag.containerName else { return }
        hostArbeit[name] = text
        defer { hostArbeit[name] = nil }
        guard let id = await HostAuftrag.starte(hub, pfad, body: body) else { return }
        if let ergebnis = await HostAuftrag.ergebnis(hub, id: id, hoechstens: .seconds(2_400)) {
            let zeile = (ergebnis.output ?? "").split(separator: "\n").first.map(String.init) ?? "Erledigt."
            hub.zeige(zeile, fehler: ergebnis.ok == false)
        }
        await hub.ladeAktualisierungen()
    }
}
