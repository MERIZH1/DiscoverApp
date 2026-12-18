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
        let process: String?
        let cpu: Double?
        var id: String { "\(container ?? "host")/\(process ?? name ?? "")" }
    }

    let available: Bool?
    let ts: Double?
    let powerWatts: Double?
    let cpuPercent: Double?
    let history: [Punkt]?
    let top: [Verbraucher]?
}

/// Leistung live: Wert mit fließendem Übergang, Kurve, und wer gerade rechnet.
struct LiveLeistung: View {
    @Environment(HubStore.self) private var hub
    @State private var messung: LiveMessung?

    private var punkte: [LiveMessung.Punkt] { (messung?.history ?? []).filter { $0.w != nil } }
    private var watt: Double { messung?.powerWatts ?? hub.messwerte?.powerWatts ?? 0 }
    private var ende: Date { punkte.last?.zeit ?? .now }
    private var hoechstwert: Double { max(10, (punkte.compactMap(\.w).max() ?? 0) * 1.15) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label("Leistung", systemImage: "bolt.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HubFarbe.bernstein)
                Spacer()
                Text(watt, format: .number.precision(.fractionLength(1)))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: watt))
                Text("W")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .animation(.smooth(duration: 0.6), value: watt)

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
                    AxisValueLabel { Text("\(Int(wert.as(Double.self) ?? 0)) W").font(.caption2) }
                }
            }
            .frame(height: 110)
            .animation(.linear(duration: 1), value: punkte.last?.t)
            .accessibilityLabel("Leistung der letzten zwei Minuten")

            Text("Prozessor-Paket (RAPL) · Wert: Mittel der letzten 5 s, wie am PC-Widget · Kurve: jede Sekunde")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Divider().opacity(0.4)

            Text("Gerade am meisten beschäftigt")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if let top = messung?.top, !top.isEmpty {
                ForEach(top.prefix(4)) { eintrag in
                    VerbraucherZeile(eintrag: eintrag)
                }
            } else {
                Text(messung == nil ? "Wird gemessen …" : "Nichts Auffälliges — der Server ruht.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .animation(.smooth, value: messung?.top?.map(\.id) ?? [])
        .task {
            while !Task.isCancelled {
                if let neu: LiveMessung = try? await hub.laden("/api/metrics/live"), neu.available != false {
                    messung = neu
                }
                try? await Task.sleep(for: .seconds(1))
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
                Text(eintrag.name ?? "Unbekannt")
                    .font(.subheadline.weight(.medium))
                if let prozess = eintrag.process, prozess.lowercased() != (eintrag.name ?? "").lowercased() {
                    Text(prozess)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("\(anteil, format: .number.precision(.fractionLength(anteil < 10 ? 1 : 0))) %")
                    .font(.subheadline.monospacedDigit())
                    .contentTransition(.numericText(value: anteil))
            }
            ProgressView(value: min(max(anteil / 100, 0), 1))
                .tint(HubFarbe.last(anteil))
                .animation(.smooth, value: anteil)
        }
    }
}
