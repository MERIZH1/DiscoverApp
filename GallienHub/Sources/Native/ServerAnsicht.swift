import Charts
import SwiftUI

struct ServerAnsicht: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        @Bindable var hub = hub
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
                        NavigationLink { DateienAnsicht() } label: {
                            VerwaltungsZeile(symbol: "folder.fill", farbe: HubFarbe.akzent, titel: "Dateien", unter: "")
                        }
                        NavigationLink { ServerVerwaltung() } label: {
                            VerwaltungsZeile(symbol: "wrench.and.screwdriver.fill", farbe: HubFarbe.rot, titel: "Server-Verwaltung", unter: "")
                        }
                    }
                    if hub.istAdmin {
                        NavigationLink { SicherheitAnsicht() } label: {
                            VerwaltungsZeile(symbol: "lock.shield.fill", farbe: HubFarbe.tuerkis, titel: "Sicherheit", unter: "")
                        }
                    }
                    NavigationLink { StromAnsicht() } label: {
                        VerwaltungsZeile(symbol: "bolt.fill", farbe: HubFarbe.bernstein, titel: "Strom", unter: "")
                    }
                    NavigationLink { NetzwerkAnsicht() } label: {
                        VerwaltungsZeile(symbol: "network", farbe: HubFarbe.akzent, titel: "Netzwerk", unter: "")
                    }
                    NavigationLink { SicherungsAnsicht() } label: {
                        VerwaltungsZeile(symbol: "externaldrive.badge.timemachine", farbe: HubFarbe.gruen, titel: "Backup", unter: "")
                    }
                    NavigationLink { LandkartenAnsicht() } label: {
                        VerwaltungsZeile(symbol: "point.3.filled.connected.trianglepath.dotted", farbe: HubFarbe.violett, titel: "Landkarte", unter: "")
                    }
                    NavigationLink { AktivitaetsAnsicht() } label: {
                        VerwaltungsZeile(symbol: "clock.arrow.circlepath", farbe: HubFarbe.bernstein, titel: "Aktivität", unter: "")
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
                            RotesLabel(werte?.host?.rebootRequired == true ? "Neustart (empfohlen)" : "Server neu starten", symbol: "arrow.clockwise")
                        }
                        .tint(.red)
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
            .toolbarTitleDisplayMode(.inlineLarge)
            .navigationDestination(item: $hub.dateienZiel) { ziel in
                if ziel == DateiWeg.papierkorb {
                    PapierkorbAnsicht()
                } else {
                    DateienAnsicht(pfad: ziel, titel: ziel.isEmpty ? "Dateien" : ziel)
                }
            }
            .refreshable {
                await hub.ladeMesswerte()
                for zeitraum in hub.verlaeufe.keys { await hub.ladeVerlauf(zeitraum) }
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

/// Zeiträume, zwischen denen die Diagramme umschalten.
enum Zeitraum: String, CaseIterable, Identifiable {
    case live
    case tag = "24h"
    case woche = "7d"
    case monat = "30d"

    var id: String { rawValue }

    var titel: String {
        switch self {
        case .live: "Live"
        case .tag: "24 Std."
        case .woche: "7 Tage"
        case .monat: "30 Tage"
        }
    }

    var sekunden: TimeInterval {
        switch self {
        case .live: 120
        case .tag: 86_400
        case .woche: 604_800
        case .monat: 2_592_000
        }
    }
}

struct ZeitraumWahl: View {
    @Binding var zeitraum: Zeitraum
    var mitLive = false

    var body: some View {
        Picker("Zeitraum", selection: $zeitraum) {
            ForEach(Zeitraum.allCases.filter { mitLive || $0 != .live }) { Text($0.titel).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// Hebt den Zoom eines Diagramms auf.
struct ZoomZurueck: View {
    @Binding var gezoomt: Bool

    var body: some View {
        Button {
            withAnimation(.snappy) { gezoomt = false }
        } label: {
            Image(systemName: "minus.magnifyingglass")
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        .accessibilityLabel("Ganzen Zeitraum zeigen")
    }
}

/// Verständlicher Name einer Aufgabe, dahinter klein der interne. Wird es
/// eng, kürzt sich zuerst der interne Name.
struct AufgabenName: View {
    let name: String
    let detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(name)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .layoutPriority(1)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }
}

struct VerlaufKarte: View {
    @State private var groesse = Messgroesse.prozessor
    @State private var gezoomt = false
    @AppStorage("gallienHub.zeitraum.verlauf") private var zeitraum = Zeitraum.tag

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Menu {
                    Picker("Messwert", selection: $groesse) {
                        ForEach([Messgroesse.prozessor, .speicher, .temperatur], id: \.self) { Text($0.titel).tag($0) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(groesse.titel)
                            .font(.headline)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                }
                Spacer()
                if gezoomt { ZoomZurueck(gezoomt: $gezoomt) }
                ZeitraumWahl(zeitraum: $zeitraum)
                    .frame(width: 200)
            }
            VerlaufDiagramm(groesse: groesse, zeitraum: zeitraum, gezoomt: $gezoomt)
        }
        .glasKarte(radius: 26)
        .padding(.horizontal, 2)
    }
}

enum Messgroesse: Hashable {
    case prozessor, speicher, temperatur, leistung

    var titel: String {
        switch self {
        case .prozessor: "Prozessor"
        case .speicher: "Speicher"
        case .temperatur: "Temperatur"
        case .leistung: "Leistung"
        }
    }

    var farbe: Color {
        switch self {
        case .prozessor: HubFarbe.akzent
        case .speicher: HubFarbe.violett
        case .temperatur: HubFarbe.tuerkis
        case .leistung: HubFarbe.bernstein
        }
    }

    @MainActor func text(_ zahl: Double?) -> String {
        guard let zahl else { return "–" }
        return switch self {
        case .temperatur: "\(Int(zahl.rounded()))°"
        case .leistung: StromAnsicht.watt(zahl)
        default: "\(Int(zahl.rounded())) %"
        }
    }

    func achse(_ zahl: Double) -> String {
        switch self {
        case .temperatur: "\(Int(zahl))°"
        case .leistung: "\(Int(zahl)) W"
        default: "\(Int(zahl)) %"
        }
    }
}

/// Aufgezeichneter Verlauf eines Messwerts: zoomen, Punkt antippen, und
/// darunter, was in der Zeit am meisten beschäftigt hat.
struct VerlaufDiagramm: View {
    @Environment(HubStore.self) private var hub
    let groesse: Messgroesse
    let zeitraum: Zeitraum
    @Binding var gezoomt: Bool
    /// Sichtbare Länge in Sekunden; nil = ganzer Zeitraum.
    @State private var sichtbar: TimeInterval?
    @State private var zoomBasis: TimeInterval?
    /// Linker Rand des sichtbaren Ausschnitts.
    @State private var position = Date()
    /// Feinere Punkte rund um den gezoomten Ausschnitt.
    @State private var fein: Messverlauf?
    @State private var auswahl: Date?
    @State private var fenster: LastFenster?
    @State private var geladen = false

    private static let kleinsteLaenge: TimeInterval = 15 * 60
    /// Immer drei Plätze: Unter dem Diagramm springt nichts, wenn die Liste kürzer wird.
    private static let plaetze = 3

    private var grob: [Messverlauf.Punkt] { hub.verlaeufe[zeitraum] ?? [] }
    private var gesamt: TimeInterval { zeitraum.sekunden }
    private var ende: Date { grob.last?.zeit ?? .now }
    private var bereich: ClosedRange<Date> { ende.addingTimeInterval(-gesamt)...ende }
    private var laenge: TimeInterval { sichtbar ?? gesamt }
    private var ausschnitt: ClosedRange<Date> {
        sichtbar == nil ? bereich : position...position.addingTimeInterval(laenge)
    }

    /// Grober Verlauf; im gezoomten Bereich durch die feineren Punkte ersetzt.
    private var punkte: [Messverlauf.Punkt] {
        guard let fein, let von = fein.points.first?.ts, let bis = fein.points.last?.ts else { return grob }
        return grob.filter { $0.ts < von } + fein.points + grob.filter { $0.ts > bis }
    }

    private var reihe: [(zeit: Date, wert: Double, punkt: Messverlauf.Punkt)] {
        punkte.compactMap { punkt in wert(punkt).map { (punkt.zeit, $0, punkt) } }
    }

    private func wert(_ punkt: Messverlauf.Punkt) -> Double? {
        switch groesse {
        case .prozessor: punkt.cpu
        case .speicher: punkt.memory
        case .temperatur: punkt.temperature
        case .leistung: punkt.power
        }
    }

    private func spitze(_ punkt: Messverlauf.Punkt) -> Double? {
        switch groesse {
        case .prozessor: punkt.cpuMax
        case .speicher: punkt.memoryMax
        case .temperatur: punkt.temperatureMax
        case .leistung: punkt.powerMax
        }
    }

    private var skala: ClosedRange<Double> {
        switch groesse {
        case .temperatur: 20...100
        // Auf volle 10 W gerundet, damit die Skala nicht bei jedem Laden wechselt.
        case .leistung: 0...max(10, ((reihe.map { $0.wert }.max() ?? 0) * 1.1 / 10).rounded(.up) * 10)
        default: 0...100
        }
    }

    /// Sekunden, die ein Punkt an dieser Stelle zusammenfasst.
    private func schritt(bei zeit: Date) -> TimeInterval {
        if let fein, let von = fein.points.first?.zeit, let bis = fein.points.last?.zeit, (von...bis).contains(zeit) {
            return TimeInterval(fein.bucket ?? 10)
        }
        return gesamt / 360
    }

    private var gewaehlt: (zeit: Date, wert: Double, punkt: Messverlauf.Punkt)? {
        guard let auswahl else { return nil }
        return reihe.first { $0.zeit == auswahl }
    }

    /// Tippen wählt den nächsten Punkt; derselbe Punkt nochmal hebt die Auswahl auf.
    private var auswahlBindung: Binding<Date?> {
        Binding(get: { auswahl }, set: { neu in
            guard let neu else { return }
            let naechster = reihe.min { abs($0.zeit.timeIntervalSince(neu)) < abs($1.zeit.timeIntervalSince(neu)) }?.zeit
            auswahl = naechster == auswahl ? nil : naechster
        })
    }

    private var achsenFormat: Date.FormatStyle {
        if laenge <= 2 * 86_400 { return Date.FormatStyle().hour().minute() }
        if laenge <= 8 * 86_400 { return Date.FormatStyle().weekday(.abbreviated) }
        return Date.FormatStyle().day().month(.twoDigits)
    }

    private var farbe: Color { groesse.farbe }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if reihe.isEmpty {
                Group {
                    if grob.isEmpty, !geladen || hub.ladeFehler[.verlauf] != nil {
                        LadeZeile(fehler: hub.ladeFehler[.verlauf]) { await hub.ladeVerlauf(zeitraum) }
                    } else {
                        Text(grob.isEmpty ? "Noch keine Aufzeichnung." : "Für diesen Messwert gibt es keine Daten.")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 170)
            } else {
                diagramm
            }

            details
        }
        .task(id: zeitraum) {
            geladen = false
            await hub.ladeVerlauf(zeitraum)
            if !Task.isCancelled { geladen = true }
        }
        .task(id: feinSchluessel) { await ladeFein() }
        .task(id: detailSchluessel) { await ladeDetails() }
        .onChange(of: zeitraum) { _, _ in
            zuruecksetzen()
            auswahl = nil
        }
        .onChange(of: gezoomt) { _, neu in
            if !neu, sichtbar != nil { withAnimation(.snappy) { zuruecksetzen() } }
        }
    }

    private var diagramm: some View {
        Chart {
            ForEach(Array(reihe.enumerated()), id: \.offset) { _, punkt in
                AreaMark(x: .value("Zeit", punkt.zeit), y: .value("Wert", punkt.wert))
                    .foregroundStyle(LinearGradient(colors: [farbe.opacity(0.35), farbe.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Zeit", punkt.zeit), y: .value("Wert", punkt.wert))
                    .foregroundStyle(farbe)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.monotone)
            }
            if let gewaehlt {
                RuleMark(x: .value("Zeit", gewaehlt.zeit))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Zeit", gewaehlt.zeit), y: .value("Wert", gewaehlt.wert))
                    .foregroundStyle(farbe)
                    .symbolSize(70)
            }
        }
        .chartXScale(domain: bereich)
        .chartYScale(domain: skala)
        .chartXSelection(value: auswahlBindung)
        .chartGesture { proxy in
            SpatialTapGesture().onEnded { proxy.selectXValue(at: $0.location.x) }
        }
        .chartScrollableAxes(sichtbar == nil ? [] : .horizontal)
        .chartXVisibleDomain(length: laenge)
        .chartScrollPosition(x: $position)
        .simultaneousGesture(zoomGeste)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { wert in
                AxisGridLine().foregroundStyle(.white.opacity(0.08))
                AxisValueLabel {
                    if let zahl = wert.as(Double.self) {
                        Text(groesse.achse(zahl))
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { marke in
                // Ganz rechts wäre die Uhrzeit abgeschnitten („1“ statt „13:00“).
                if let zeit = marke.as(Date.self), ausschnitt.upperBound.timeIntervalSince(zeit) > laenge * 0.12 {
                    AxisValueLabel(format: achsenFormat)
                }
            }
        }
        .frame(height: 170)
    }

    // MARK: Zoom

    private var zoomGeste: some Gesture {
        MagnifyGesture()
            .onChanged { geste in
                let basis = zoomBasis ?? laenge
                if zoomBasis == nil { zoomBasis = basis }
                let mitte = ausschnitt.lowerBound.addingTimeInterval(laenge / 2)
                setze(laenge: min(gesamt, max(Self.kleinsteLaenge, basis / Double(geste.magnification))), mitte: mitte)
            }
            .onEnded { _ in zoomBasis = nil }
    }

    private func setze(laenge neu: TimeInterval, mitte: Date) {
        guard neu < gesamt * 0.98 else { zuruecksetzen(); return }
        sichtbar = neu
        gezoomt = true
        let spaetester = bereich.upperBound.addingTimeInterval(-neu)
        position = min(max(mitte.addingTimeInterval(-neu / 2), bereich.lowerBound), spaetester)
    }

    private func zuruecksetzen() {
        sichtbar = nil
        gezoomt = false
        fein = nil
        position = bereich.lowerBound
    }

    private var feinSchluessel: String {
        guard let sichtbar else { return "ganz" }
        let raster = max(60, sichtbar / 4)
        return "\(zeitraum.rawValue)-\(Int(sichtbar))-\(Int(position.timeIntervalSince1970 / raster))"
    }

    private func ladeFein() async {
        guard let sichtbar else { fein = nil; return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let von = Int(position.timeIntervalSince1970 - sichtbar)
        let bis = Int(position.timeIntervalSince1970 + 2 * sichtbar)
        if let neu = try? await hub.frisch("/api/metrics/history?from=\(von)&to=\(bis)&points=360", als: Messverlauf.self),
           !Task.isCancelled, !neu.points.isEmpty {
            fein = neu
        }
    }

    // MARK: Was lief da

    private var detailZeitraum: (von: Int, bis: Int) {
        if let gewaehlt {
            let halb = max(60, schritt(bei: gewaehlt.zeit) / 2)
            let mitte = gewaehlt.zeit.timeIntervalSince1970
            return (Int(mitte - halb), Int(mitte + halb))
        }
        let raster: TimeInterval = 60
        return (Int((ausschnitt.lowerBound.timeIntervalSince1970 / raster).rounded() * raster),
                Int((ausschnitt.upperBound.timeIntervalSince1970 / raster).rounded() * raster))
    }

    private var detailSchluessel: String { "\(detailZeitraum.von)-\(detailZeitraum.bis)" }

    private func ladeDetails() async {
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let zeitraum = detailZeitraum
        if let neu = try? await hub.frisch("/api/metrics/top?from=\(zeitraum.von)&to=\(zeitraum.bis)", als: LastFenster.self),
           !Task.isCancelled {
            fenster = neu
        }
    }

    private var verbraucher: [LastFenster.Verbraucher] {
        Array(((groesse == .speicher ? fenster?.memory : fenster?.cpu) ?? []).prefix(Self.plaetze))
    }

    private var detailTitel: String {
        if let gewaehlt {
            let format: Date.FormatStyle = gesamt > 2 * 86_400
                ? Date.FormatStyle().weekday(.abbreviated).day().month(.twoDigits).hour().minute()
                : Date.FormatStyle().hour().minute()
            return gewaehlt.zeit.formatted(format)
        }
        if sichtbar != nil {
            return "\(ausschnitt.lowerBound.formatted(achsenFormat)) – \(ausschnitt.upperBound.formatted(achsenFormat))"
        }
        return "Letzte \(zeitraum.titel)"
    }

    private var detailWert: String {
        if let gewaehlt {
            if let hoch = spitze(gewaehlt.punkt), hoch - gewaehlt.wert >= 5 {
                return "\(groesse.text(gewaehlt.wert)) · Spitze \(groesse.text(hoch))"
            }
            return groesse.text(gewaehlt.wert)
        }
        let werte = fenster?.summary
        let (mittel, hoch): (Double?, Double?) = switch groesse {
        case .prozessor: (werte?.cpuAvg, werte?.cpuMax)
        case .speicher: (werte?.memoryAvg, werte?.memoryMax)
        case .temperatur: (werte?.temperatureAvg, werte?.temperatureMax)
        case .leistung: (werte?.powerAvg, werte?.powerMax)
        }
        guard mittel != nil else { return "" }
        return "Ø \(groesse.text(mittel)) · max \(groesse.text(hoch))"
    }

    private func anteil(_ eintrag: LastFenster.Verbraucher) -> String {
        if groesse == .speicher { return Format.bytes(eintrag.bytes.map { Int64($0) }) }
        guard let cpu = eintrag.cpu else { return "–" }
        return "\(cpu.formatted(.number.precision(.fractionLength(cpu < 10 ? 1 : 0)))) %"
    }

    private var details: some View {
        let liste = verbraucher
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(detailTitel).font(.subheadline.weight(.semibold))
                Spacer()
                Text(detailWert).font(.subheadline.monospacedDigit()).foregroundStyle(farbe)
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: 7) {
                ForEach(0..<Self.plaetze, id: \.self) { stelle in
                    if stelle < liste.count {
                        HStack(spacing: 8) {
                            AufgabenName(name: liste[stelle].name, detail: liste[stelle].detail)
                            Spacer(minLength: 8)
                            Text(anteil(liste[stelle])).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                        }
                    } else {
                        Text(verbatim: " ").accessibilityHidden(true)
                    }
                }
            }
            .font(.footnote)
            .overlay(alignment: .topLeading) {
                if fenster?.minutes == 0 {
                    Text("Für diese Zeit gibt es noch keine Aufzeichnung.").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .animation(.snappy, value: liste)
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

            if hub.netzwerk != nil {
                Section("Geräte") {
                    if geraete.isEmpty {
                        Text(suche.isEmpty ? "Keine Geräte." : "Kein Gerät passt zu „\(suche)“.").foregroundStyle(.secondary)
                    }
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
            }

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
        .overlay { if hub.netzwerk == nil { LadeStand(fehler: hub.ladeFehler[.netzwerk]) { await hub.ladeNetzwerk() } } }
    }
}

struct GeraetAnsicht: View {
    @Environment(HubStore.self) private var hub
    let geraet: Netzwerk.Geraet
    @State private var name = ""
    @State private var gespeichert = ""
    @State private var gelesen = false

    private var neuerName: String { name.trimmingCharacters(in: .whitespaces) }

    private func speichern() async {
        let neu = neuerName
        guard neu != gespeichert else { return }
        if await hub.aktion("/api/network/alias", body: ["ip": geraet.ip, "name": neu], erfolg: "Name gespeichert.") {
            gespeichert = neu
            await hub.ladeNetzwerk()
        }
    }

    var body: some View {
        List {
            if hub.istAdmin {
                Section("Name") {
                    TextField("Eigener Name", text: $name)
                        .submitLabel(.done)
                        .onSubmit { Task { await speichern() } }
                    if neuerName != gespeichert {
                        ArbeitsKnopf("Speichern") { await speichern() }
                    }
                }
                .glasZeile()
            }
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
        .navigationTitle(gespeichert.isEmpty ? geraet.host ?? geraet.ip : gespeichert)
        .kleinerTitel()
        .onAppear {
            guard !gelesen else { return }
            gelesen = true
            name = geraet.name ?? ""
            gespeichert = name
        }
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
            if daten != nil {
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
            } else {
                Section { LadeZeile(fehler: hub.ladeFehler[.sicherungen]) { await hub.ladeSicherungen() } }.glasZeile()
            }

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

            if let punkte = daten?.points {
                Section("Sicherungspunkte") {
                    if punkte.isEmpty { Text("Noch keine Sicherungen.").foregroundStyle(.secondary) }
                    ForEach(punkte) { punkt in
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
                            if hub.istAdmin { pruefKnopf(punkt.id).tint(HubFarbe.akzent) }
                        }
                        .contextMenu {
                            if hub.istAdmin { pruefKnopf(punkt.id) }
                        }
                    }
                }
                .glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Backup")
        .refreshable { await hub.ladeSicherungen() }
        .task { await hub.ladeSicherungen() }
    }

    private func pruefKnopf(_ id: String) -> some View {
        Button("Prüfen", systemImage: "checkmark.shield") {
            guard prueft == nil else { return }
            prueft = id
            Task {
                await pruefe(id)
                await hub.ladeSicherungen()
                prueft = nil
            }
        }
        .disabled(prueft != nil)
    }

    private struct PruefErgebnis: Decodable { let verification: Sicherungen.Pruefstand? }

    private func pruefe(_ id: String) async {
        do {
            let antwort: PruefErgebnis = try await hub.senden("/api/resilience/backups/\(HubAdresse.pfad(id))/verify")
            let ergebnis = antwort.verification
            switch ergebnis?.status ?? "" {
            case "failed", "error": hub.zeige(ergebnis?.message ?? "Diese Sicherung ist beschädigt.", fehler: true)
            case "partial": hub.zeige(ergebnis?.message ?? "Nur teilweise geprüft.")
            default: hub.zeige(ergebnis?.message ?? "Sicherung ist in Ordnung.")
            }
        } catch {
            hub.melde(error)
        }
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
        .overlay { if hub.landkarte == nil { LadeStand(fehler: hub.ladeFehler[.landkarte]) { await hub.ladeLandkarte() } } }
    }
}

// MARK: - Aktivität

struct AktivitaetsAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var geladen = false

    var body: some View {
        List {
            ForEach(hub.protokoll) { eintrag in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(eintrag.detail ?? eintrag.action ?? "Aktion").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(Format.vor(eintrag.ts)).font(.caption2).foregroundStyle(.tertiary)
                    }
                    Text([eintrag.username ?? "System", eintrag.target ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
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
        .task {
            await hub.ladeProtokoll()
            geladen = true
        }
        .overlay {
            if hub.protokoll.isEmpty {
                if geladen, hub.ladeFehler[.protokoll] == nil {
                    LeerHinweis(titel: "Noch nichts passiert", symbol: "clock")
                } else {
                    LadeStand(fehler: hub.ladeFehler[.protokoll]) { await hub.ladeProtokoll() }
                }
            }
        }
    }
}
