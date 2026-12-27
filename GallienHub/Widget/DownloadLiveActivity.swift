import ActivityKit
import SwiftUI
import WidgetKit

private let akzent = Color(red: 0.49, green: 0.61, blue: 1.0)
private let gruen = Color(red: 0.24, green: 0.86, blue: 0.52)
private let link = URL(string: "gallienhub://downloads")

struct DownloadLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadAktivitaet.self) { context in
            DownloadSperrbild(stand: context.state)
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.6))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(link)
        } dynamicIsland: { context in
            let stand = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: DownloadSperrbild.symbol(stand))
                        .font(.title2)
                        .foregroundStyle(stand.abgeschlossen ? gruen : akzent)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    DownloadRestzeit(stand: stand)
                        .font(.headline.monospacedDigit())
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(stand.titel)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        DownloadBalken(stand: stand)
                        Text(DownloadSperrbild.unterzeile(stand))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: DownloadSperrbild.symbol(stand))
                    .foregroundStyle(stand.abgeschlossen ? gruen : akzent)
            } compactTrailing: {
                DownloadRestzeit(stand: stand, kurz: true)
                    .font(.caption.monospacedDigit())
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: DownloadSperrbild.symbol(stand))
                    .foregroundStyle(stand.abgeschlossen ? gruen : akzent)
            }
            .widgetURL(link)
        }
    }
}

struct DownloadSperrbild: View {
    let stand: DownloadAktivitaet.ContentState

    static func symbol(_ stand: DownloadAktivitaet.ContentState) -> String {
        stand.abgeschlossen ? "checkmark.circle.fill" : stand.phase != nil ? "shippingbox.fill" : stand.pausiert ? "pause.circle.fill" : "arrow.down.circle.fill"
    }

    static func unterzeile(_ stand: DownloadAktivitaet.ContentState) -> String {
        if stand.abgeschlossen { return "Alles heruntergeladen" }
        var teile: [String] = []
        if stand.anzahl > 1 { teile.append("noch \(stand.anzahl - 1) weitere") }
        if stand.pausiert { teile.append("pausiert") } else if !stand.tempo.isEmpty { teile.append(stand.tempo) }
        return teile.isEmpty ? "Gallien Hub" : teile.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(stand.abgeschlossen ? "Downloads fertig" : stand.phase ?? (stand.pausiert ? "Downloads pausiert" : "Lädt herunter"),
                      systemImage: Self.symbol(stand))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(stand.abgeschlossen ? gruen : akzent)
                Spacer()
                DownloadRestzeit(stand: stand)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(stand.titel)
                .font(.headline)
                .lineLimit(1)
            DownloadBalken(stand: stand)
            Text(Self.unterzeile(stand))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// Läuft von allein weiter, solange eine Endzeit bekannt ist.
struct DownloadBalken: View {
    let stand: DownloadAktivitaet.ContentState

    var body: some View {
        if !stand.abgeschlossen, !stand.pausiert, let beginn = stand.beginn, let ende = stand.ende, beginn < ende {
            ProgressView(timerInterval: beginn...ende, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .tint(akzent)
        } else {
            ProgressView(value: min(max(stand.prozent / 100, 0), 1))
                .tint(stand.abgeschlossen ? gruen : akzent)
        }
    }
}

struct DownloadRestzeit: View {
    let stand: DownloadAktivitaet.ContentState
    var kurz = false

    var body: some View {
        if stand.abgeschlossen {
            Image(systemName: "checkmark")
        } else if !stand.pausiert, let ende = stand.ende, ende > .now {
            Text(timerInterval: Date.now...ende, countsDown: true)
                .multilineTextAlignment(.trailing)
        } else if stand.phase != nil, stand.prozent <= 0 {
            Text("…")
        } else {
            Text(kurz ? "\(Int(stand.prozent))%" : "\(Int(stand.prozent)) %")
        }
    }
}
