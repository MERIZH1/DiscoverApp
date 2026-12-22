import SwiftUI
import WidgetKit

// Serverstatus für Home- und Sperrbildschirm. Holt alle 15 Minuten selbst
// den Stand vom Hub (Anmeldung aus dem gemeinsamen Schlüsselbund) und fällt
// sonst auf den Stand zurück, den die App zuletzt hinterlegt hat.

struct StandEintrag: TimelineEntry {
    let date: Date
    let stand: WidgetStand?
    let frisch: Bool
}

struct StandQuelle: TimelineProvider {
    func placeholder(in context: Context) -> StandEintrag {
        StandEintrag(date: .now, stand: .beispiel, frisch: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (StandEintrag) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        let fertig = Rueckruf(completion)
        Task { fertig.aufrufen(await Self.eintrag()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StandEintrag>) -> Void) {
        let fertig = Rueckruf(completion)
        Task {
            let eintrag = await Self.eintrag()
            fertig.aufrufen(Timeline(entries: [eintrag], policy: .after(.now.addingTimeInterval(15 * 60))))
        }
    }

    private static func eintrag() async -> StandEintrag {
        if let neu = await WidgetStand.holen() {
            neu.merken()
            return StandEintrag(date: .now, stand: neu, frisch: true)
        }
        return StandEintrag(date: .now, stand: WidgetStand.gemerkt(), frisch: false)
    }
}

/// WidgetKit reicht Rückrufe ohne Sendable-Kennzeichnung herein, erlaubt
/// aber den Aufruf aus jedem Thread — das hier sagt es dem Compiler.
private struct Rueckruf<Wert>: @unchecked Sendable {
    private let funktion: (Wert) -> Void
    init(_ funktion: @escaping (Wert) -> Void) { self.funktion = funktion }
    func aufrufen(_ wert: Wert) { funktion(wert) }
}

private enum Farbe {
    static let akzent = Color(red: 0.49, green: 0.61, blue: 1.0)
    static let gruen = Color(red: 0.24, green: 0.86, blue: 0.52)
    static let bernstein = Color(red: 1.0, green: 0.72, blue: 0.30)
    static let rot = Color(red: 1.0, green: 0.37, blue: 0.42)

    static func lage(_ lage: WidgetStand.Lage) -> Color {
        switch lage {
        case .gut: gruen
        case .hinweis: bernstein
        case .stoerung: rot
        }
    }

    static func symbol(_ lage: WidgetStand.Lage) -> String {
        switch lage {
        case .gut: "checkmark.seal.fill"
        case .hinweis: "exclamationmark.circle.fill"
        case .stoerung: "exclamationmark.triangle.fill"
        }
    }
}

struct StandAnsicht: View {
    @Environment(\.widgetFamily) private var familie
    let eintrag: StandEintrag

    var body: some View {
        Group {
            if let stand = eintrag.stand {
                switch familie {
                case .accessoryCircular: rund(stand)
                case .accessoryRectangular: schmal(stand)
                case .accessoryInline: Label(stand.titel, systemImage: Farbe.symbol(stand.lage))
                case .systemMedium: mittel(stand)
                default: klein(stand)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Image(systemName: "person.crop.circle.badge.exclamationmark")
                        .font(.title3)
                    Text("In der App anmelden")
                        .font(.caption.weight(.semibold))
                }
            }
        }
        .widgetURL(URL(string: (eintrag.stand?.lage ?? .gut) == .gut ? "gallienhub://start" : "gallienhub://zentrale"))
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(red: 0.10, green: 0.09, blue: 0.22), Color(red: 0.03, green: 0.05, blue: 0.09)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private func kopf(_ stand: WidgetStand, mitLeistung: Bool) -> some View {
        HStack(alignment: .top) {
            Image(systemName: Farbe.symbol(stand.lage))
                .font(.title3)
                .foregroundStyle(Farbe.lage(stand.lage))
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(eintrag.frisch ? stand.zeit.formatted(date: .omitted, time: .shortened) : "Stand " + stand.zeit.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if mitLeistung, let watt = stand.power {
                    Label(WidgetStand.watt(watt), systemImage: "bolt.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Farbe.bernstein)
                }
            }
        }
    }

    private func klein(_ stand: WidgetStand, mitLeistung: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            kopf(stand, mitLeistung: mitLeistung)
            Spacer(minLength: 0)
            Text(stand.titel)
                .font(.headline)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text(stand.diensteText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(stand.downloadText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .foregroundStyle(.white)
    }

    private func mittel(_ stand: WidgetStand) -> some View {
        HStack(spacing: 16) {
            klein(stand, mitLeistung: false)
            VStack(alignment: .leading, spacing: 6) {
                wert("Prozessor", stand.cpu, symbol: "cpu")
                wert("Speicher", stand.memory, symbol: "memorychip")
                wert("Platte", stand.disk, symbol: "internaldrive")
                zeile("Leistung", stand.power.map(WidgetStand.watt), symbol: "bolt.fill", farbe: Farbe.bernstein)
                if let grad = stand.temperature {
                    zeile("Temperatur", "\(Int(grad.rounded())) °C", symbol: "thermometer.medium",
                          farbe: grad >= 80 ? Farbe.rot : grad >= 70 ? Farbe.bernstein : .white)
                }
                if stand.downloads.count > 0, let anteil = stand.downloads.progress {
                    ProgressView(value: min(max(anteil / 100, 0), 1))
                        .tint(Farbe.akzent)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
    }

    private func wert(_ titel: String, _ prozent: Double?, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(titel)
                .font(.caption)
            Spacer(minLength: 4)
            Text(prozent.map { "\(Int($0.rounded())) %" } ?? "–")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle((prozent ?? 0) >= 85 ? Farbe.rot : (prozent ?? 0) >= 70 ? Farbe.bernstein : .white)
        }
    }

    private func zeile(_ titel: String, _ text: String?, symbol: String, farbe: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(titel)
                .font(.caption)
            Spacer(minLength: 4)
            Text(text ?? "–")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(farbe)
        }
    }

    private func schmal(_ stand: WidgetStand) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(stand.titel, systemImage: Farbe.symbol(stand.lage))
                .font(.headline)
                .widgetAccentable()
            Text(stand.diensteText)
                .font(.caption)
            if let watt = stand.power {
                Text("\(stand.downloadText) · \(WidgetStand.watt(watt))")
                    .font(.caption)
            } else {
                Text(stand.downloadText)
                    .font(.caption)
            }
        }
    }

    private func rund(_ stand: WidgetStand) -> some View {
        Gauge(value: Double(stand.services.running), in: 0...Double(max(stand.services.active, 1))) {
            Image(systemName: "server.rack")
        } currentValueLabel: {
            Text("\(stand.services.running)")
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetAccentable()
    }
}

struct ServerStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GallienServerStatus", provider: StandQuelle()) { eintrag in
            StandAnsicht(eintrag: eintrag)
        }
        .configurationDisplayName("Serverstatus")
        .description("Ob alles läuft, Auslastung, Stromverbrauch und Downloads.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: - Strom

/// Watt und Kosten von heute. Nutzt denselben Abruf wie der Serverstatus.
struct StromAnsichtWidget: View {
    @Environment(\.widgetFamily) private var familie
    let eintrag: StandEintrag

    private var energie: WidgetStand.Energie? { eintrag.stand?.energy }
    private var watt: String { energie?.watts.map(WidgetStand.watt) ?? "– W" }
    private var heute: String { energie?.todayEur.map(WidgetStand.euro) ?? "–" }

    var body: some View {
        Group {
            if eintrag.stand == nil {
                Label("In der App anmelden", systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.caption.weight(.semibold))
            } else {
                switch familie {
                case .accessoryInline: Label("\(watt) · \(heute) heute", systemImage: "bolt.fill")
                case .accessoryCircular: rund
                case .accessoryRectangular: schmal
                default: klein
                }
            }
        }
        .widgetURL(URL(string: "gallienhub://server"))
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(red: 0.20, green: 0.13, blue: 0.05), Color(red: 0.05, green: 0.05, blue: 0.09)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private var klein: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "bolt.fill")
                    .font(.title3)
                    .foregroundStyle(Farbe.bernstein)
                Spacer()
                if let stand = eintrag.stand {
                    Text((eintrag.frisch ? "" : "Stand ") + stand.zeit.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Text(watt)
                .font(.title2.weight(.bold).monospacedDigit())
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            betrag("Heute", energie?.todayEur)
            betrag("Monat", energie?.monthEur)
            betrag("Prognose", energie?.monthForecastEur)
        }
        .foregroundStyle(.white)
    }

    private func betrag(_ titel: String, _ wert: Double?) -> some View {
        HStack {
            Text(titel)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(wert.map(WidgetStand.euro) ?? "–")
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .font(.caption)
        .lineLimit(1)
    }

    private var schmal: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(watt, systemImage: "bolt.fill")
                .font(.headline)
                .widgetAccentable()
            Text("Heute \(heute)")
                .font(.caption)
            Text("Prognose \(energie?.monthForecastEur.map(WidgetStand.euro) ?? "–") im Monat")
                .font(.caption)
        }
    }

    private var rund: some View {
        VStack(spacing: 0) {
            Image(systemName: "bolt.fill")
                .font(.caption2)
                .widgetAccentable()
            Text(watt)
                .font(.caption.weight(.bold).monospacedDigit())
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(heute)
                .font(.caption2)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
        }
    }
}

struct StromWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GallienStrom", provider: StandQuelle()) { eintrag in
            StromAnsichtWidget(eintrag: eintrag)
        }
        .configurationDisplayName("Strom")
        .description("Verbrauch des Servers und was er heute und im Monat kostet.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

@main
struct GallienWidgets: WidgetBundle {
    var body: some Widget {
        ServerStatusWidget()
        StromWidget()
        DownloadLiveActivity()
    }
}
