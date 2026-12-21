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
    let tariff: Tarif
    let now: Jetzt?
    let avgWatts: Double?
    let today: Tag?
    let yesterday: Tag?
    let month: Monat?
    let yearForecastEur: Double?
    let days: [Tag]?
    let recordedSince: String?
}

struct StromAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: StromStand?
    @State private var fehler: String?
    @State private var tarif: StromStand.Tarif?
    @State private var tag: Date?

    var body: some View {
        List {
            if let stand {
                kennzahlen(stand)
                verlauf(stand)
                if hub.istAdmin, tarif != nil { tarifAbschnitt(stand) }
            } else {
                Section { if let fehler { Text(fehler).foregroundStyle(.secondary) } else { ProgressView() } }.glasZeile()
            }
        }
        .hubGrund()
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
                Text("Prozessor gemessen \(Self.watt(cpu)), dazu \(Self.watt(stand.tariff.extraWatts)) geschätzt für Platten, Board und Netzteil.")
            }
        }
        .glasZeile()
    }

    private func verlauf(_ stand: StromStand) -> some View {
        let tage = stand.days ?? []
        let gewaehlt = tag.flatMap { t in tage.first { Calendar.current.isDate($0.datum, inSameDayAs: t) } }
        return Section {
            HStack(alignment: .firstTextBaseline) {
                Text(gewaehlt.map { $0.datum.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) } ?? "Letzte 30 Tage")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(gewaehlt.map { "\(Self.kwh($0.kwh)) · \(Self.euro($0.eur))" } ?? Self.euro(tage.reduce(0) { $0 + $1.eur }))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(HubFarbe.bernstein)
            }
            if tage.isEmpty {
                Text("Noch keine Messwerte.").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 150)
            } else {
                Chart(tage) { eintrag in
                    BarMark(x: .value("Tag", eintrag.datum, unit: .day), y: .value("Euro", eintrag.eur))
                        .foregroundStyle(gewaehlt == nil || gewaehlt == eintrag ? HubFarbe.bernstein : HubFarbe.bernstein.opacity(0.35))
                        .cornerRadius(3)
                }
                .chartXSelection(value: Binding(get: { tag }, set: { neu in
                    guard let neu else { return }
                    tag = tag.map { Calendar.current.isDate($0, inSameDayAs: neu) } == true ? nil : neu
                }))
                .chartGesture { proxy in
                    SpatialTapGesture().onEnded { proxy.selectXValue(at: $0.location.x) }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { wert in
                        AxisGridLine().foregroundStyle(.white.opacity(0.08))
                        AxisValueLabel {
                            if let zahl = wert.as(Double.self) { Text(zahl.formatted(.currency(code: "EUR").precision(.fractionLength(2)))) }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: max(1, tage.count / 5))) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.twoDigits))
                    }
                }
                .frame(height: 160)
            }
            Group {
                if let gewaehlt, stand.tariff.mode == "dubbel" {
                    Text("Normaal \(Self.kwh(gewaehlt.normaalKwh ?? 0)) · Dal \(Self.kwh(gewaehlt.dalKwh ?? 0))")
                } else {
                    Text(" ")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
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
            if tarif != stand.tariff {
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
            Text("Gemessen wird nur der Prozessor. Der Zuschlag schätzt den Rest des Servers — mit einem Steckdosen-Messgerät lässt er sich genau einstellen.")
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
            if stand == nil { fehler = error.localizedDescription }
        }
    }

    private func speichern() async {
        guard let tarif else { return }
        if await hub.aktion("/api/power/settings", methode: "PATCH", body: tarif.json, erfolg: "Tarif gespeichert.") {
            stand = nil
            self.tarif = nil
            await laden()
        }
    }

    // MARK: Format

    static func euro(_ wert: Double?) -> String {
        guard let wert else { return "–" }
        return wert.formatted(.currency(code: "EUR").precision(.fractionLength(2)))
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
