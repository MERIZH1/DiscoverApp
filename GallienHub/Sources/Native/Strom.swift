import Charts
import SwiftUI

struct StromStand: Decodable {
    struct Tarif: Decodable, Hashable {
        var mode: String
        var enkel: Double
        var normaal: Double
        var dal: Double
        var dalFrom: Int
        var dalTo: Int
        var weekendDal: Bool
        var holidayDal: Bool
        var extraWatts: Double

        var json: [String: Any] {
            ["mode": mode, "enkel": enkel, "normaal": normaal, "dal": dal, "dal_from": dalFrom, "dal_to": dalTo,
             "weekend_dal": weekendDal, "holiday_dal": holidayDal, "extra_watts": extraWatts]
        }
    }
    struct Jetzt: Decodable, Hashable {
        let cpuWatts: Double?
        let watts: Double?
    }
    struct Tag: Decodable, Hashable, Identifiable {
        let date: String
        let kwh: Double
        let eur: Double
        let normaalKwh: Double?
        let dalKwh: Double?
        let hours: Double?
        var id: String { date }

        var datum: Date {
            let teile = date.split(separator: "-").compactMap { Int($0) }
            guard teile.count == 3 else { return .now }
            return Calendar.current.date(from: DateComponents(year: teile[0], month: teile[1], day: teile[2], hour: 12)) ?? .now
        }
    }
    struct Monat: Decodable, Hashable {
        let kwh: Double?
        let eur: Double?
        let forecastEur: Double?
    }
    struct Stunde: Decodable, Hashable {
        let ts: Int
        let kwh: Double
        let eur: Double
        let dal: Bool?
    }
    let tariff: Tarif
    let now: Jetzt?
    let avgWatts: Double?
    let today: Tag?
    let yesterday: Tag?
    let month: Monat?
    let yearForecastEur: Double?
    let days: [Tag]?
    /// Die letzten 24 Stunden einzeln.
    let hours: [Stunde]?
    let recordedSince: String?
}

/// Ein Balken im Diagramm: eine Stunde oder ein Tag.
private struct Balken: Hashable, Identifiable {
    let datum: Date
    let kwh: Double
    let eur: Double
    let normaalKwh: Double
    let dalKwh: Double
    var id: Date { datum }
}

struct StromAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: StromStand?
    @State private var fehler: String?
    @State private var tarif: StromStand.Tarif?
    @State private var auswahl: Date?
    @AppStorage("gallienHub.zeitraum.strom") private var zeitraum = Zeitraum.monat

    var body: some View {
        List {
            if let stand {
                kennzahlen(stand)
                verlauf(stand)
                if hub.istAdmin { tarifAbschnitt(stand) }
            } else {
                Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
            }
        }
        .hubGrund()
        .tastaturFertig()
        .navigationTitle("Strom")
        .task { await laden() }
        .refreshable { await laden() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                await laden()
            }
        }
    }

    // MARK: Abschnitte

    private func kennzahlen(_ stand: StromStand) -> some View {
        Section {
            HStack {
                Kennzahl(wert: Self.watt(stand.now?.watts), titel: "Gerade")
                Kennzahl(wert: Self.euro(stand.today?.eur), titel: "Heute")
                Kennzahl(wert: Self.euro(stand.month?.eur), titel: "Monat bisher")
            }
            LabeledContent("Prognose für den Monat", value: stand.month?.forecastEur.map { "≈ " + Self.euro($0) } ?? "–")
            LabeledContent("Aufs Jahr gerechnet", value: stand.yearForecastEur.map { "≈ " + Self.euro($0) } ?? "–")
            LabeledContent("Ø Leistung, 7 Tage", value: Self.watt(stand.avgWatts))
            if let gestern = stand.yesterday, gestern.kwh > 0 {
                LabeledContent("Gestern", value: "\(Self.kwh(gestern.kwh)) · \(Self.euro(gestern.eur))")
            }
        } footer: {
            if let jetzt = stand.now, let cpu = jetzt.cpuWatts {
                Text("Prozessor gemessen \(Self.watt(cpu)), dazu \(Self.watt(stand.tariff.extraWatts)) geschätzt für den Rest.")
            }
        }
        .glasZeile()
    }

    /// Stunden für „24 Std.“, sonst Tage.
    private var einheit: Calendar.Component { zeitraum == .tag ? .hour : .day }

    private func balken(_ stand: StromStand) -> [Balken] {
        if zeitraum == .tag {
            return (stand.hours ?? []).map {
                Balken(datum: Date(timeIntervalSince1970: TimeInterval($0.ts)), kwh: $0.kwh, eur: $0.eur,
                       normaalKwh: $0.dal == true ? 0 : $0.kwh, dalKwh: $0.dal == true ? $0.kwh : 0)
            }
        }
        let tage = stand.days ?? []
        return (zeitraum == .woche ? tage.suffix(7) : tage[...]).map {
            Balken(datum: $0.datum, kwh: $0.kwh, eur: $0.eur, normaalKwh: $0.normaalKwh ?? 0, dalKwh: $0.dalKwh ?? 0)
        }
    }

    private func beschriftung(_ balken: Balken) -> String {
        zeitraum == .tag
            ? balken.datum.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            : balken.datum.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private func verlauf(_ stand: StromStand) -> some View {
        let tage = balken(stand)
        let gewaehlt = auswahl.flatMap { zeit in tage.first { Calendar.current.isDate($0.datum, equalTo: zeit, toGranularity: einheit) } }
        let kwh = gewaehlt?.kwh ?? tage.reduce(0) { $0 + $1.kwh }
        let eur = gewaehlt?.eur ?? tage.reduce(0) { $0 + $1.eur }
        return Section {
            ZeitraumWahl(zeitraum: $zeitraum)
                .onChange(of: zeitraum) { _, _ in auswahl = nil }
            HStack(alignment: .firstTextBaseline) {
                Text(gewaehlt.map { beschriftung($0) } ?? "Letzte \(zeitraum.titel)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Self.kwh(kwh)) · \(Self.geld(eur))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(HubFarbe.bernstein)
            }
            if tage.isEmpty {
                Text("Noch keine Messwerte.").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 150)
            } else {
                Chart(tage) { eintrag in
                    BarMark(x: .value("Zeit", eintrag.datum, unit: einheit), y: .value("Euro", eintrag.eur))
                        .foregroundStyle(gewaehlt == nil || gewaehlt == eintrag ? HubFarbe.bernstein : HubFarbe.bernstein.opacity(0.35))
                        .cornerRadius(3)
                }
                .chartXSelection(value: Binding(get: { auswahl }, set: { neu in
                    guard let neu else { return }
                    auswahl = auswahl.map { Calendar.current.isDate($0, equalTo: neu, toGranularity: einheit) } == true ? nil : neu
                }))
                .chartGesture { proxy in
                    SpatialTapGesture().onEnded { proxy.selectXValue(at: $0.location.x) }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { wert in
                        AxisGridLine().foregroundStyle(.white.opacity(0.08))
                        AxisValueLabel {
                            if let zahl = wert.as(Double.self) { Text(zeitraum == .tag ? Self.cent(zahl) : Self.euro(zahl)) }
                        }
                    }
                }
                .chartXAxis {
                    switch zeitraum {
                    case .tag:
                        AxisMarks(values: .stride(by: .hour, count: 6)) { _ in AxisValueLabel(format: .dateTime.hour().minute()) }
                    case .woche:
                        AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true) }
                    default:
                        AxisMarks(values: .stride(by: .day, count: max(1, tage.count / 5))) { _ in
                            AxisValueLabel(format: .dateTime.day().month(.twoDigits))
                        }
                    }
                }
                .frame(height: 160)
            }
            if stand.tariff.mode == "dubbel", !tage.isEmpty {
                let gezeigt = gewaehlt.map { [$0] } ?? tage
                Text("Normaal \(Self.kwh(gezeigt.reduce(0) { $0 + $1.normaalKwh })) · Dal \(Self.kwh(gezeigt.reduce(0) { $0 + $1.dalKwh }))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            if let seit = stand.recordedSince {
                Text("Aufgezeichnet seit \(StromStand.Tag(date: seit, kwh: 0, eur: 0, normaalKwh: nil, dalKwh: nil, hours: nil).datum.formatted(date: .abbreviated, time: .omitted)).")
            }
        }
        .glasZeile()
    }

    private func tarifAbschnitt(_ stand: StromStand) -> some View {
        let bindung = Binding(get: { tarif ?? stand.tariff }, set: { tarif = $0 })
        return Section {
            Picker("Tarif", selection: bindung.mode) {
                Text("Enkel").tag("enkel")
                Text("Normaal + Dal").tag("dubbel")
            }
            .pickerStyle(.segmented)
            if bindung.wrappedValue.mode == "enkel" {
                PreisFeld(titel: "Enkel", wert: bindung.enkel)
            } else {
                PreisFeld(titel: "Normaal", wert: bindung.normaal)
                PreisFeld(titel: "Dal", wert: bindung.dal)
                Picker("Dal ab", selection: bindung.dalFrom) {
                    ForEach(0..<24, id: \.self) { Text("\($0) Uhr").tag($0) }
                }
                Picker("Dal bis", selection: bindung.dalTo) {
                    ForEach(0..<24, id: \.self) { Text("\($0) Uhr").tag($0) }
                }
                Toggle("Wochenende Dal", isOn: bindung.weekendDal)
                Toggle("Feiertage Dal", isOn: bindung.holidayDal)
            }
            Stepper(value: bindung.extraWatts, in: 0...60, step: 1) {
                LabeledContent("Zuschlag", value: Self.watt(bindung.wrappedValue.extraWatts))
            }
            if let tarif, tarif != stand.tariff {
                ArbeitsKnopf {
                    await speichern()
                } label: {
                    Text("Speichern").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
            }
        } header: {
            Text("Tarif je kWh")
        } footer: {
            Text("Der Zuschlag steht für alles außer dem Prozessor.")
        }
        .glasZeile()
    }

    // MARK: Laden und Speichern

    private func laden() async {
        do {
            let neu = try await hub.frisch("/api/power", als: StromStand.self)
            let unveraendert = tarif == nil || tarif == stand?.tariff
            stand = neu
            if unveraendert { tarif = neu.tariff }
            fehler = nil
        } catch {
            if stand == nil, !error.istAbbruch { fehler = error.localizedDescription }
        }
    }

    private func speichern() async {
        guard let tarif else { return }
        if await hub.aktion("/api/power/settings", methode: "PATCH", body: tarif.json, erfolg: "Tarif gespeichert.") {
            self.tarif = nil
            await laden()
        }
    }

    // MARK: Format

    static func euro(_ wert: Double?) -> String {
        guard let wert else { return "–" }
        return wert.formatted(.currency(code: "EUR").precision(.fractionLength(2)))
    }

    /// Unter zehn Cent sagt „0,01 €“ nichts mehr aus.
    static func geld(_ wert: Double) -> String { wert < 0.1 ? cent(wert) : euro(wert) }

    static func cent(_ wert: Double) -> String {
        "\((wert * 100).formatted(.number.precision(.fractionLength(0...1)))) ct"
    }

    static func watt(_ wert: Double?) -> String {
        guard let wert else { return "–" }
        return "\(wert.formatted(.number.precision(.fractionLength(wert < 100 ? 1 : 0)))) W"
    }

    static func kwh(_ wert: Double) -> String {
        "\(wert.formatted(.number.precision(.fractionLength(2)))) kWh"
    }
}

private struct PreisFeld: View {
    let titel: String
    @Binding var wert: Double

    var body: some View {
        LabeledContent(titel) {
            HStack(spacing: 4) {
                TextField(titel, value: $wert, format: .number.precision(.fractionLength(5)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                Text("€").foregroundStyle(.secondary)
            }
            .frame(maxWidth: 150)
        }
    }
}
