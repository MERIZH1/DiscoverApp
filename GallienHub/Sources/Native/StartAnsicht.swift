import SwiftUI
import UIKit
import UserNotifications

struct StartAnsicht: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.dynamicTypeSize) private var schrift
    @Environment(\.openURL) private var oeffnen
    @Environment(\.horizontalSizeClass) private var breite
    @State private var profilOffen = false

    /// iPhone zwei Kacheln je Reihe, iPad vier.
    private var spalten: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: breite == .regular ? 4 : schrift.isAccessibilitySize ? 1 : 2)
    }

    private var begruessung: String {
        let stunde = Calendar.current.component(.hour, from: .now)
        let gruss = (5..<11).contains(stunde) ? "Guten Morgen" : (11..<18).contains(stunde) ? "Hallo" : "Guten Abend"
        guard let name = hub.bootstrap?.vorname else { return gruss }
        return "\(gruss), \(name)"
    }

    var body: some View {
        @Bindable var hub = hub
        NavigationStack(path: $hub.startPfad) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    kopf
                    kennzahlen
                    if let pc = hub.pc, pc.configured == true { PCKarte(pc: pc) }
                    if !hub.offeneEreignisse.isEmpty { aufmerksamkeit }
                    if !hub.wiedergaben.isEmpty { LaeuftGeradeAbschnitt() }
                    if !regalEintraege.isEmpty { medienRegal }
                    if !DemnaechstRegal.eintraege(hub.termine).isEmpty { DemnaechstRegal() }
                    favoriten
                    if !zuletztOhneFavoriten.isEmpty { zuletzt }
                }
                .animation(.snappy, value: aufbau)
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
                // Auf dem iPad lesbar breit statt über den ganzen Bildschirm.
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .hubGrund()
            .navigationTitle(begruessung)
            .refreshable { await hub.allesLaden(erzwingen: true) }
            .toolbar {
                if hub.istAdmin {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { hub.ideenOffen = true } label: { Image(systemName: "lightbulb") }
                            .accessibilityLabel("Ideen")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        hub.zentraleOffen = true
                    } label: {
                        Image(systemName: hub.ungesehen.isEmpty ? "bell" : "bell.badge")
                            .symbolRenderingMode(.multicolor)
                    }
                    .accessibilityLabel("Zentrale")
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        profilOffen = true
                    } label: {
                        Text(String(hub.bootstrap?.vorname?.prefix(1) ?? "G").uppercased())
                            .font(.subheadline.weight(.bold))
                            .frame(width: 30, height: 30)
                            .background(LinearGradient(colors: [HubFarbe.akzent, HubFarbe.violett], startPoint: .topLeading, endPoint: .bottomTrailing), in: .circle)
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Profil")
                }
            }
            .navigationDestination(for: StartZiel.self) { _ in ZentraleAnsicht() }
            .navigationDestination(for: MedienWunsch.self) { WunschZiel(wunsch: $0) }
            .navigationDestination(for: TitelZiel.self) { TitelDetail(ziel: $0) }
            .navigationDestination(for: KalenderZiel.self) { _ in KalenderAnsicht() }
            .navigationDestination(for: AufraeumenZiel.self) { _ in AufraeumenAnsicht() }
            .sheet(isPresented: $profilOffen) { ProfilAnsicht().mitHinweisen() }
            .sheet(isPresented: $hub.ideenOffen) { IdeenAnsicht().mitHinweisen() }
            .task {
                var takt = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    await hub.ladeMesswerte()
                    takt += 1
                    // Alle zehn Sekunden: wer schaut gerade was.
                    if takt.isMultiple(of: 2) {
                        await hub.ladeWiedergaben()
                        await hub.ladePC()
                    }
                }
            }
        }
    }

    // MARK: Kopf

    private var kopf: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            // Bei großer Schrift untereinander statt abgeschnitten.
            let zeile = schrift.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            zeile {
                if let stand = hub.offlineStand {
                    ZustandsPunkt(farbe: HubFarbe.bernstein)
                    Text("Offline · Stand \(stand.formatted(.relative(presentation: .named)))")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                } else {
                    HStack(spacing: 8) {
                        ZustandsPunkt(farbe: hub.messwerte == nil ? HubFarbe.bernstein : HubFarbe.gruen)
                        Text(hub.messwerte == nil ? "Verbinde mit dem Server …" : "Gallienserver ist online")
                            .font(.subheadline.weight(.semibold))
                    }
                }
                if !hub.container.isEmpty, hub.offlineStand == nil {
                    let aktiv = hub.aktiveDienste
                    // Läuft, aber ungesund, zählt nicht als „in Ordnung“ — sonst
                    // widerspricht die Zeile der Statuskarte darunter.
                    let gut = aktiv.filter { $0.laeuft && !$0.gestoert }.count
                    Text((schrift.isAccessibilitySize ? "" : "· ")
                         + (gut == aktiv.count ? "alle \(aktiv.count) Dienste laufen" : "\(gut) von \(aktiv.count) in Ordnung"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
        }
        .padding(.top, 4)
    }

    // MARK: Kennzahlen

    private var kennzahlen: some View {
        let werte = hub.messwerte
        let platte = werte?.disks?.data ?? werte?.disks?.root
        let zustand = serverZustand
        return VStack(spacing: 12) {
            Button {
                switch zustand.ziel {
                case .zentrale: hub.zentraleOffen = true
                case .neustart where hub.istAdmin: hub.frageNachNeustart()
                default: hub.bereich = .server
                }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: zustand.symbol)
                        .font(.title2)
                        .foregroundStyle(zustand.farbe)
                        .frame(width: 44, height: 44)
                        .background(zustand.farbe.opacity(0.16), in: .circle)
                        .contentTransition(.symbolEffect(.replace))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("SERVERSTATUS")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(zustand.titel)
                            .font(.title3.weight(.bold))
                        Text(zustand.unter ?? "Seit \(Format.laufzeit(werte?.uptime, nachSeit: true)) in Betrieb")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .glasKarte()
            }
            .buttonStyle(.druck)
            .accessibilityIdentifier("statuskarte")

            LazyVGrid(columns: spalten, spacing: 12) {
                KennzahlKachel(titel: "Prozessor", wert: Format.prozent(werte?.cpuPercent),
                               unter: "Last \(werte?.load?.first.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "–")",
                               symbol: "cpu", anteil: (werte?.cpuPercent ?? 0) / 100) { hub.bereich = .server }
                KennzahlKachel(titel: "Arbeitsspeicher", wert: Format.prozent(werte?.memory?.percent),
                               unter: "\(Format.bytes(werte?.memory?.used)) von \(Format.bytes(werte?.memory?.total))",
                               symbol: "memorychip", anteil: (werte?.memory?.percent ?? 0) / 100) { hub.bereich = .server }
                KennzahlKachel(titel: platte?.titel ?? "Festplatte", wert: Format.prozent(platte?.percent),
                               unter: "\(Format.bytes(platte?.free)) frei",
                               symbol: "internaldrive", anteil: (platte?.percent ?? 0) / 100) { hub.bereich = .server }
                KennzahlKachel(titel: "Downloads", wert: downloadWert, unter: downloadZeile,
                               symbol: "arrow.down.circle", anteil: nil) {
                    hub.medienAbschnitt = 1
                    hub.bereich = .medien
                }
            }
        }
    }

    private var downloadWert: String {
        guard let downloads = hub.downloads, downloads.available != false else { return "–" }
        if downloads.aktiv == 0 { return "Ruhig" }
        return downloads.queue?.paused == true && downloads.verarbeitet.isEmpty ? "Pausiert" : "\(downloads.aktiv) aktiv"
    }

    private var downloadZeile: String {
        guard let downloads = hub.downloads else { return hub.ladeFehler[.downloads] == nil ? "Wird geladen …" : "Nicht erreichbar" }
        guard downloads.available != false else { return "SABnzbd antwortet nicht" }
        let wartend = downloads.queue?.count ?? 0
        if wartend == 0, let arbeit = downloads.verarbeitet.first {
            return [arbeit.label, arbeit.progress.map { "\(Int($0)) %" }].compactMap { $0 }.joined(separator: " · ")
        }
        guard wartend > 0 else { return "Keine Warteschlange" }
        if downloads.queue?.paused == true { return "\(wartend) in der Warteschlange" }
        return [Format.tempo(downloads.queue?.speed), downloads.queue?.timeLeft].compactMap { $0 }.joined(separator: " · ")
    }

    private struct ServerZustand {
        enum Ziel { case zentrale, neustart, server }
        let titel: String
        let symbol: String
        let farbe: Color
        var ziel = Ziel.server
        /// Ersetzt „Seit … in Betrieb“, wenn das gerade nicht stimmt.
        var unter: String?
    }

    /// Eine Aussage für die Statuskarte — passt immer zu dem, was darunter steht.
    private var serverZustand: ServerZustand {
        if let stand = hub.offlineStand {
            return ServerZustand(titel: "Nicht erreichbar", symbol: "wifi.slash", farbe: HubFarbe.bernstein,
                                 unter: "Letzter Stand \(stand.formatted(.relative(presentation: .named)))")
        }
        let gestoert = hub.gestoerteDienste.count
        if gestoert > 0 {
            return ServerZustand(titel: gestoert == 1 ? "Ein Dienst gestört" : "\(gestoert) Dienste gestört",
                                 symbol: "exclamationmark.triangle.fill", farbe: HubFarbe.rot, ziel: .zentrale)
        }
        if !hub.warnungen.isEmpty {
            return ServerZustand(titel: hub.warnungen.count == 1 ? "Ein Hinweis offen" : "\(hub.warnungen.count) Hinweise offen",
                                 symbol: "exclamationmark.circle.fill", farbe: HubFarbe.bernstein, ziel: .zentrale)
        }
        // „Alles läuft“ erst behaupten, wenn es auch gemessen ist.
        guard hub.messwerte != nil, !hub.container.isEmpty else {
            return ServerZustand(titel: "Verbinde …", symbol: "ellipsis", farbe: .secondary, unter: "Einen Moment")
        }
        if hub.messwerte?.host?.rebootRequired == true {
            return ServerZustand(titel: "Neustart empfohlen", symbol: "arrow.triangle.2.circlepath", farbe: HubFarbe.bernstein, ziel: .neustart)
        }
        return ServerZustand(titel: "Alles läuft", symbol: "checkmark.seal.fill", farbe: HubFarbe.gruen)
    }

    /// Was gerade auf der Seite steht. Kommt oder geht etwas, rückt der Rest weich nach.
    private var aufbau: [String] {
        var teile: [String] = hub.pc?.configured == true ? ["pc"] : []
        teile += wichtiges.prefix(4).map { "e\($0.id)" }
        teile += hub.wiedergaben.map { "w\($0.id)" }
        teile += regalEintraege.map { "m\($0.id)" }
        teile += hub.favoritenListe.map { "f\($0.id)" }
        return teile
    }

    // MARK: Medien-Regal

    /// Was gerade lädt und was neu in Jellyfin ist — mit Plakaten.
    private var regalEintraege: [MedienWunsch] {
        let laufend = hub.wuensche.filter(\.inArbeit)
        // Was schon angeschaut wird, ist nicht mehr neu und fällt raus.
        let neu = hub.wuensche.filter(\.neu)
        return Array((laufend + neu).prefix(12))
    }

    private var medienRegal: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                AbschnittsTitel(titel: "Medien")
                Spacer()
                Button("Alle") { hub.medienAbschnitt = 0; hub.bereich = .medien }
                    .font(.subheadline.weight(.semibold))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(regalEintraege) { wunsch in
                        let live = hub.live(wunsch)
                        NavigationLink(value: wunsch) {
                            VStack(alignment: .leading, spacing: 6) {
                                Plakat(adresse: wunsch.plakat, titel: wunsch.titel, serie: wunsch.istSerie, breite: 104)
                                Text(wunsch.titel)
                                    .font(.footnote.weight(.semibold))
                                    .lineLimit(1)
                                Text(live?.text ?? (wunsch.neu ? "Neu" : (wunsch.stage?.label ?? "")))
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(HubFarbe.ton(wunsch.ton))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                if let anteil = live?.anteil { LiveBalken(anteil: anteil) }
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

    // MARK: Aufmerksamkeit

    /// Warnungen zuerst; bloße Infos stehen hier nur, wenn sonst nichts anliegt.
    private var wichtiges: [Ereignis] { hub.warnungen.isEmpty ? hub.offeneEreignisse : hub.warnungen }

    private var aufmerksamkeit: some View {
        VStack(alignment: .leading, spacing: 12) {
            AbschnittsTitel(titel: hub.warnungen.isEmpty ? "Zur Info"
                            : hub.warnungen.count == 1 ? "Eine Sache braucht dich" : "\(hub.warnungen.count) Dinge brauchen dich")
            ForEach(wichtiges.prefix(3)) { ereignis in
                EreignisKarte(ereignis: ereignis)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            if hub.offeneEreignisse.count > min(wichtiges.count, 3) {
                Button("Alle in der Zentrale ansehen") { hub.zentraleOffen = true }
                    .font(.subheadline.weight(.semibold))
            }
        }
    }

    // MARK: Favoriten

    private var favoriten: some View {
        VStack(alignment: .leading, spacing: 12) {
            AbschnittsTitel(titel: "Favoriten")
            if hub.favoritenListe.isEmpty {
                Button {
                    hub.bereich = .dienste
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "star.circle.fill")
                            .font(.title2)
                            .foregroundStyle(HubFarbe.bernstein)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Noch keine Favoriten").font(.subheadline.weight(.semibold))
                            Text("Unter Dienste einen Dienst gedrückt halten und anheften.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .glasKarte()
                }
                .buttonStyle(.druck)
            } else {
                LazyVGrid(columns: spalten, spacing: 12) {
                    ForEach(hub.favoritenListe) { dienst in
                        FavoritKachel(dienst: dienst)
                    }
                }
            }
        }
    }

    // MARK: Zuletzt

    /// Favoriten stehen schon darüber — hier nur, was sonst noch offen war.
    private var zuletztOhneFavoriten: [ZuletztGeoeffnet.Eintrag] {
        hub.zuletzt.filter { !hub.favoriten.contains($0.containerName ?? "") && hub.dienst(namens: $0.containerName) != nil }
    }

    private var zuletzt: some View {
        VStack(alignment: .leading, spacing: 12) {
            AbschnittsTitel(titel: "Zuletzt geöffnet")
            VStack(spacing: 0) {
                ForEach(Array(zuletztOhneFavoriten.prefix(4).enumerated()), id: \.offset) { index, eintrag in
                    let dienst = hub.dienst(namens: eintrag.containerName)
                    Button {
                        if let dienst { Task { await hub.oeffne(dienst, mit: oeffnen) } }
                    } label: {
                        HStack(spacing: 12) {
                            DienstSymbol(icon: dienst?.icon, schluessel: eintrag.containerName ?? "", groesse: 34)
                            Text(eintrag.displayName ?? dienst?.titel ?? eintrag.containerName ?? "Dienst")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(Format.vor(eintrag.ts))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 10)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if index < min(zuletztOhneFavoriten.count, 4) - 1 { Divider().opacity(0.4) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
        }
    }
}

// MARK: - Bausteine

struct AbschnittsTitel: View {
    let titel: String
    var body: some View {
        Text(titel)
            .font(.title3.weight(.bold))
    }
}

struct KennzahlKachel: View {
    let titel: String
    let wert: String
    let unter: String
    let symbol: String
    let anteil: Double?
    let aktion: () -> Void

    var body: some View {
        Button(action: aktion) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: symbol)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let anteil {
                        Gauge(value: min(max(anteil, 0), 1)) { EmptyView() }
                            .gaugeStyle(.accessoryCircularCapacity)
                            .tint(HubFarbe.last(anteil * 100))
                            .scaleEffect(0.62)
                            .frame(width: 34, height: 34)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                // Mit und ohne Ring gleich hoch, sonst stehen die Kacheln schief.
                .frame(minHeight: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(wert)
                        .font(.title2.weight(.bold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.numericText())
                    Text(titel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(unter)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .glasKarte(radius: 22)
            .animation(.snappy, value: wert)
        }
        .buttonStyle(.druck)
    }
}

struct FavoritKachel: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.openURL) private var oeffnen
    let dienst: Container

    var body: some View {
        Button {
            Task { await hub.oeffne(dienst, mit: oeffnen) }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                DienstSymbol(icon: dienst.icon, schluessel: dienst.name ?? dienst.id, groesse: 42)
                VStack(alignment: .leading, spacing: 4) {
                    Text(dienst.titel)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        ZustandsPunkt(farbe: dienst.gestoert ? HubFarbe.rot : dienst.laeuft ? HubFarbe.gruen : .secondary)
                        Text(dienst.zustandText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .glasKarte(radius: 22)
        }
        .buttonStyle(.druck)
        .contextMenu { DienstMenue(dienst: dienst) }
    }
}

extension Ereignis {
    var symbol: String {
        kritisch ? "exclamationmark.octagon.fill" : severity == "info" ? "info.circle.fill" : "exclamationmark.triangle.fill"
    }
    var farbe: Color { kritisch ? HubFarbe.rot : severity == "info" ? HubFarbe.akzent : HubFarbe.bernstein }
}

struct EreignisKarte: View {
    let ereignis: Ereignis

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: ereignis.symbol)
                    .font(.title3)
                    .foregroundStyle(ereignis.farbe)
                VStack(alignment: .leading, spacing: 4) {
                    Text(ereignis.title ?? "Hinweis")
                        .font(.subheadline.weight(.semibold))
                    if let detail = ereignis.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("\(ereignis.source ?? "System") · \(Format.vor(ereignis.lastSeen ?? ereignis.firstSeen))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            EreignisKnoepfe(ereignis: ereignis)
        }
        .glasKarte(tint: ereignis.farbe)
    }
}

/// Was man mit einer Meldung tun kann — auf der Startseite wie in der Zentrale.
struct EreignisKnoepfe: View {
    @Environment(HubStore.self) private var hub
    let ereignis: Ereignis
    @State private var plan: BefehlsPlan?
    @State private var bestaetigen = false
    @State private var fuehrtAus = false

    var body: some View {
        HStack(spacing: 10) {
            if fuehrtAus {
                ArbeitsZeile(text: "Wird ausgeführt …")
            } else {
                if let label = ereignis.action?.label {
                    ArbeitsKnopf(label) {
                        guard let neu = await hub.vorbereiten(ereignis) else { return }
                        if neu.kind == "navigate" {
                            hub.oeffne(ansicht: neu.view)
                        } else if neu.token == nil {
                            // Nichts zu bestätigen — dann wenigstens sagen, warum.
                            hub.zeige(neu.title ?? neu.detail ?? "Das geht gerade nicht.", fehler: true)
                        } else {
                            plan = neu
                            bestaetigen = true
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(ereignis.kritisch ? HubFarbe.rot : HubFarbe.akzent)
                }
                ArbeitsKnopf("Gesehen") { await hub.erledigt(ereignis) }
                    .buttonStyle(.glass)
            }
        }
        .animation(.snappy, value: fuehrtAus)
        .font(.subheadline.weight(.semibold))
        .controlSize(.small)
        .rueckfrage(plan?.title ?? "Ausführen?", isPresented: $bestaetigen) {
            Button(plan?.confirmLabel ?? "Ausführen") {
                if let plan {
                    Task {
                        fuehrtAus = true
                        await hub.ausfuehren(plan)
                        fuehrtAus = false
                    }
                }
            }
        } message: {
            Text(plan?.detail ?? "")
        }
    }
}

// MARK: - Zentrale

struct ZentraleAnsicht: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.openURL) private var oeffnen
    @State private var befehl = ""
    @State private var plan: BefehlsPlan?
    @State private var prueft = false
    @State private var bestaetigen = false
    @FocusState private var fokus: Bool

    private let vorschlaege = ["Zeige Probleme", "Starte Jellyfin neu", "Pausiere Downloads", "Zeige Backups"]

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(HubFarbe.akzent)
                    TextField("Was soll der Server tun?", text: $befehl)
                        .focused($fokus)
                        .submitLabel(.go)
                        .onSubmit { pruefen() }
                    if prueft { ProgressView() }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(vorschlaege, id: \.self) { vorschlag in
                        Button {
                            befehl = vorschlag
                            pruefen()
                        } label: {
                            Text(vorschlag)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 14, trailing: 16))
                .listRowSeparator(.hidden, edges: .top)
                if let plan {
                    PlanZeile(plan: plan) {
                        switch plan.kind ?? "" {
                        case "action": bestaetigen = true
                        case "navigate": hub.oeffne(ansicht: plan.view)
                        case "open": if let url = plan.url.flatMap({ URL(string: $0) }) { oeffnen(url) }
                        default: break
                        }
                    }
                }
            } header: {
                Text("Assistent")
            } footer: {
                Text("Nichts läuft ohne deine Bestätigung.")
            }
            .glasZeile()

            Section("Offen") {
                if hub.ereignisse == nil {
                    LadeZeile(fehler: hub.ladeFehler[.ereignisse]) { await hub.ladeEreignisse() }
                } else if hub.offeneEreignisse.isEmpty {
                    Label("Alles ruhig – nichts braucht dich.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(HubFarbe.gruen)
                }
                ForEach(hub.offeneEreignisse) { ereignis in
                    VStack(alignment: .leading, spacing: 10) {
                        EreignisZeile(ereignis: ereignis)
                        EreignisKnoepfe(ereignis: ereignis).padding(.leading, 32)
                    }
                    .padding(.bottom, 4)
                    .swipeActions {
                        Button("Gesehen", systemImage: "checkmark") { Task { await hub.erledigt(ereignis) } }
                            .tint(HubFarbe.gruen)
                    }
                }
            }
            .glasZeile()

            if !hub.autopilot.isEmpty {
                Section {
                    ForEach(hub.autopilot) { regel in
                        AutopilotZeile(regel: regel)
                    }
                } header: {
                    Text("Autopilot")
                } footer: {
                    Text("Der Server greift nur bei eingeschalteten Regeln ein.")
                }
                .glasZeile()
            }

            let erledigt = (hub.ereignisse?.events ?? []).filter { !$0.offen }
            if !erledigt.isEmpty {
                Section("Erledigt") {
                    ForEach(erledigt.prefix(10)) { ereignis in
                        EreignisZeile(ereignis: ereignis)
                            .opacity(0.6)
                    }
                }
                .glasZeile()
            }
        }
        .animation(.snappy, value: hub.offeneEreignisse.map(\.id))
        .hubGrund()
        .navigationTitle("Zentrale")
        .onAppear { hub.zentraleGesehen() }
        .onChange(of: hub.warnungen.map(\.id)) { hub.zentraleGesehen() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ArbeitsKnopf(stil: .anstelle) {
                    await hub.aktion("/api/control/refresh", erfolg: "Prüfung gestartet.")
                    await hub.ladeEreignisse()
                } label: {
                    Label("Neu prüfen", systemImage: "arrow.clockwise")
                }
            }
        }
        .refreshable {
            await hub.ladeEreignisse()
            await hub.ladeAutopilot()
        }
        .task {
            await hub.ladeEreignisse()
            await hub.ladeAutopilot()
        }
        .rueckfrage(plan?.title ?? "Ausführen?", isPresented: $bestaetigen) {
            Button(plan?.confirmLabel ?? "Ausführen") {
                if let plan {
                    Task {
                        prueft = true
                        await hub.ausfuehren(plan)
                        prueft = false
                        self.plan = nil
                        befehl = ""
                    }
                }
            }
        } message: {
            Text(plan?.detail ?? "")
        }
    }

    private func pruefen() {
        let text = befehl.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        fokus = false
        prueft = true
        Task {
            let neu = await hub.vorschau(text)
            withAnimation(.snappy) { plan = neu }
            prueft = false
        }
    }
}

struct PlanZeile: View {
    let plan: BefehlsPlan
    let weiter: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(plan.title ?? "Vorschlag", systemImage: plan.kind == "error" ? "questionmark.circle.fill" : "wand.and.stars")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(plan.kind == "error" ? HubFarbe.bernstein : .primary)
            if let detail = plan.detail, !detail.isEmpty {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            if ["action", "navigate", "open"].contains(plan.kind ?? "") {
                Button(plan.kind == "action" ? (plan.confirmLabel ?? "Ausführen") : "Öffnen", action: weiter)
                    .buttonStyle(.glassProminent)
                    .tint(HubFarbe.akzent)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
    }
}

struct EreignisZeile: View {
    let ereignis: Ereignis
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: ereignis.symbol)
                .foregroundStyle(ereignis.farbe)
            VStack(alignment: .leading, spacing: 3) {
                Text(ereignis.title ?? "Hinweis").font(.subheadline.weight(.semibold))
                if let detail = ereignis.detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Text(Format.vor(ereignis.lastSeen ?? ereignis.firstSeen)).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct AutopilotZeile: View {
    @Environment(HubStore.self) private var hub
    let regel: AutopilotRegel

    var body: some View {
        SofortSchalter(an: regel.automatic ?? false) { neu in
            let name = regel.name ?? "Regel"
            if await hub.aktion("/api/control/autopilot/\(regel.id)", methode: "PATCH", body: ["automatic": neu],
                                erfolg: neu ? "\(name) eingeschaltet." : "\(name) ausgeschaltet.") {
                await hub.ladeAutopilot()
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(regel.name ?? regel.id).font(.subheadline.weight(.semibold))
                if let text = regel.description {
                    Text(text).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Profil

struct ProfilAnsicht: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.dismiss) private var schliessen
    @Environment(\.openURL) private var oeffnen
    @ObservedObject private var mitteilungen = HubNotificationCoordinator.shared
    @ObservedObject private var updater = HubAppUpdater.shared
    @State private var abmeldenFragen = false
    @AppStorage(HubNotificationCoordinator.ueberNtfyKey) private var ueberNtfy = false
    @AppStorage(DownloadAnzeige.schalterKey) private var downloadAnzeige = true
    @State private var testLaeuft = false
    @State private var stabilitaet: String?

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "–") (\(info?["CFBundleVersion"] as? String ?? "–"))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Text(String(hub.bootstrap?.vorname?.prefix(1) ?? "G").uppercased())
                            .font(.title2.weight(.bold))
                            .frame(width: 56, height: 56)
                            .background(LinearGradient(colors: [HubFarbe.akzent, HubFarbe.violett], startPoint: .topLeading, endPoint: .bottomTrailing), in: .circle)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(hub.bootstrap?.user?.name ?? hub.bootstrap?.anzeigename ?? "Angemeldet")
                                .font(.headline)
                            Text(hub.istAdmin ? "Administrator" : "Mitglied")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .glasZeile()

                if let kanal = hub.handyKanal, kanal.configured, let server = kanal.server, let thema = kanal.topic {
                    Section {
                        LabeledContent("Server", value: server)
                        LabeledContent("Thema", value: thema)
                        Button {
                            UIPasteboard.general.string = "\(server)/\(thema)"
                            hub.zeige("Abo-Adresse kopiert.")
                        } label: {
                            Label("Abo-Adresse kopieren", systemImage: "doc.on.doc")
                        }
                        Button {
                            testLaeuft = true
                            Task {
                                await hub.aktion("/api/notify/phone/test", erfolg: "Testnachricht gesendet.")
                                testLaeuft = false
                            }
                        } label: {
                            Label(testLaeuft ? "Sende …" : "Testnachricht senden", systemImage: "paperplane")
                        }
                        .disabled(testLaeuft)
                        Toggle("Warnungen nur über ntfy", isOn: $ueberNtfy)
                        if hub.istAdmin { MedienMeldenSchalter() }
                    } header: {
                        Text("Aufs Handy (ntfy)")
                    } footer: {
                        Text("In der ntfy-App diesen Server und dieses Thema abonnieren.")
                    }
                    .glasZeile()
                }

                if JellyfinApp.auswahl.count > 1 {
                    Section("Jellyfin") { JellyfinAppWahl() }
                        .glasZeile()
                }

                Section("Mitteilungen") {
                    Toggle("Downloads auf dem Sperrbildschirm", isOn: $downloadAnzeige)
                        .onChange(of: downloadAnzeige) { _, an in
                            if an { DownloadAnzeige.aktualisiere(hub.downloads) } else { DownloadAnzeige.beendeAlle() }
                        }
                    LabeledContent("Serverhinweise") {
                        Text(ueberNtfy ? "Über ntfy" : mitteilungsText).foregroundStyle(.secondary)
                    }
                    if mitteilungen.authorizationStatus == .denied {
                        Button("In den Einstellungen erlauben") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { oeffnen(url) }
                        }
                    } else if mitteilungen.authorizationStatus == .notDetermined {
                        Button("Mitteilungen erlauben") { mitteilungen.requestAuthorizationIfNeeded() }
                    }
                }
                .glasZeile()

                Section {
                    Button {
                        oeffnen(NetzTransport.aktuelleBasis)
                    } label: {
                        Label("Im Browser öffnen", systemImage: "safari")
                    }
                    LabeledContent("App-Version", value: version)
                    if let neu = updater.angebot {
                        Button { updater.installiere() } label: {
                            Label("Version \(neu.version) installieren", systemImage: "arrow.down.app")
                        }
                    }
                    if hub.istAdmin {
                        LabeledContent("Stabilität", value: stabilitaet ?? "–")
                    }
                } header: {
                    Text("Hub")
                }
                .glasZeile()
                .task { if !hub.demo { await updater.suche() } }
                .task {
                    guard hub.istAdmin, !hub.demo else { stabilitaet = hub.demo ? "Keine Abstürze" : nil; return }
                    let liste: DiagnoseListe? = try? await hub.laden("/api/mobile/diagnostics")
                    stabilitaet = liste?.satz
                }

                Section {
                    Button("Abmelden", role: .destructive) { abmeldenFragen = true }
                }
                .glasZeile()
            }
            .hubGrund()
            .navigationTitle("Profil")
            .kleinerTitel()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { schliessen() }
                }
            }
            .rueckfrage("Wirklich abmelden?", isPresented: $abmeldenFragen) {
                Button("Abmelden", role: .destructive) {
                    schliessen()
                    Task { await hub.abmelden() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var mitteilungsText: String {
        switch mitteilungen.authorizationStatus {
        case .authorized, .provisional, .ephemeral: "Aktiv"
        case .denied: "Abgelehnt"
        default: "Noch nicht gefragt"
        }
    }
}
