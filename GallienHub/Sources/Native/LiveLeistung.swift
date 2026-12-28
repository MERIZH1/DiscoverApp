import Charts
import SwiftUI

/// Antwort von `/api/metrics/live`: die letzten zwei Minuten im Sekundentakt.
struct LiveMessung: Decodable {
    struct Punkt: Decodable, Identifiable {
        let t: Double
        let w: Double?
        let c: Double?
        var id: Double { t }
        var zeit: Date { Date(timeIntervalSince1970: t) }
    }

    struct Verbraucher: Decodable, Identifiable {
        let name: String?
        let container: String?
        let detail: String?
        let cpu: Double?
        var id: String { "\(container ?? "host")/\(name ?? "")" }
    }

    let available: Bool?
    let ts: Double?
    let powerWatts: Double?
    let cpuPercent: Double?
    let history: [Punkt]?
    let top: [Verbraucher]?
}

/// Leistung: Wert mit fließendem Übergang, Kurve live oder über Tage, und wer rechnet.
struct LiveLeistung: View {
    @Environment(HubStore.self) private var hub
    @State private var messung: LiveMessung?
    @State private var beschaeftigt: [LiveMessung.Verbraucher] = []
    @State private var gezoomt = false
    @AppStorage("gallienHub.zeitraum.leistung") private var zeitraum = Zeitraum.live

    private var punkte: [LiveMessung.Punkt] { (messung?.history ?? []).filter { $0.w != nil } }
    private var watt: Double? { messung?.powerWatts ?? hub.messwerte?.powerWatts }
    private var ende: Date { punkte.last?.zeit ?? .now }
    /// Auf volle 10 W gerundet: Die Skala wechselt nur, wenn die Kurve wirklich anstößt.
    private var hoechstwert: Double { max(10, ((punkte.compactMap(\.w).max() ?? 0) * 1.15 / 10).rounded(.up) * 10) }
    /// Immer vier Plätze — wechselt die Zahl der Rechnenden, bleibt die Höhe gleich.
    private static let plaetze = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label("Leistung", systemImage: "bolt.fill")
                    .labelStyle(.kompakt)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HubFarbe.bernstein)
                Spacer()
                Text(watt.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "–")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: watt ?? 0))
                Text("W")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .animation(.smooth(duration: 0.6), value: watt)

            HStack {
                ZeitraumWahl(zeitraum: $zeitraum, mitLive: true)
                if gezoomt { ZoomZurueck(gezoomt: $gezoomt) }
            }

            if zeitraum == .live {
                live
            } else {
                VerlaufDiagramm(groesse: .leistung, zeitraum: zeitraum, gezoomt: $gezoomt)
            }
        }
        .onChange(of: zeitraum) { _, _ in gezoomt = false }
        .task {
            var runde = 0
            while !Task.isCancelled {
                if let neu: LiveMessung = try? await hub.laden("/api/metrics/live"), neu.available != false {
                    messung = neu
                    // Die Namen wechseln langsamer als die Kurve, sonst kann man sie nicht lesen.
                    if runde % 3 == 0 || beschaeftigt.isEmpty { beschaeftigt = neu.top ?? [] }
                    runde += 1
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var live: some View {
        VStack(alignment: .leading, spacing: 12) {
            Chart(punkte) { punkt in
                if let w = punkt.w {
                    AreaMark(x: .value("Zeit", punkt.zeit), y: .value("Watt", w))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(colors: [HubFarbe.bernstein.opacity(0.45), HubFarbe.bernstein.opacity(0.02)],
                                           startPoint: .top, endPoint: .bottom)
                        )
                    LineMark(x: .value("Zeit", punkt.zeit), y: .value("Watt", w))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(HubFarbe.bernstein)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
            .chartXScale(domain: ende.addingTimeInterval(-120)...ende)
            .chartYScale(domain: 0...hoechstwert)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { wert in
                    AxisGridLine().foregroundStyle(.white.opacity(0.08))
                    AxisValueLabel {
                        Text("\(Int(wert.as(Double.self) ?? 0)) W")
                            .font(.caption2.monospacedDigit())
                            .frame(width: 38, alignment: .trailing)
                    }
                }
            }
            .frame(height: 110)
            .animation(.linear(duration: 1), value: punkte.last?.t)
            .accessibilityLabel("Leistung der letzten zwei Minuten")

            Divider().opacity(0.4)

            Text("Gerade am meisten beschäftigt")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            let top = Array(beschaeftigt.prefix(Self.plaetze))
            VStack(alignment: .leading, spacing: 10) {
                ForEach(0..<Self.plaetze, id: \.self) { stelle in
                    if stelle < top.count {
                        VerbraucherZeile(eintrag: top[stelle])
                    } else {
                        // Unsichtbarer Platzhalter mit derselben Höhe wie eine echte Zeile.
                        VerbraucherZeile(eintrag: .init(name: " ", container: nil, detail: nil, cpu: 0)).hidden()
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if top.isEmpty {
                    Text(messung == nil ? "Wird gemessen …" : "Nichts Auffälliges — der Server ruht.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct VerbraucherZeile: View {
    let eintrag: LiveMessung.Verbraucher

    var body: some View {
        let anteil = eintrag.cpu ?? 0
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: eintrag.container == nil ? "server.rack" : "shippingbox.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                AufgabenName(name: eintrag.name ?? "Unbekannt", detail: eintrag.detail)
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 8)
                Text("\(anteil, format: .number.precision(.fractionLength(anteil < 10 ? 1 : 0))) %")
                    .font(.subheadline.monospacedDigit())
                    .contentTransition(.numericText(value: anteil))
                    .fixedSize()
            }
            ProgressView(value: min(max(anteil / 100, 0), 1))
                .tint(HubFarbe.last(anteil))
                .animation(.smooth, value: anteil)
        }
    }
}
