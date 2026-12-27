import SwiftUI

struct PCStand: Decodable, Equatable {
    let configured: Bool?
    let name: String?
    let mac: String?
    let online: Bool?
    let starting: Bool?
}

/// Der eigene PC auf der Startseite: an oder aus, und ein Knopf zum Starten.
struct PCKarte: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.openURL) private var oeffnen
    let pc: PCStand
    @State private var startet = false

    private var laeuftAn: Bool { pc.online != true && (startet || pc.starting == true) }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "desktopcomputer")
                .font(.title3)
                .foregroundStyle(pc.online == true ? HubFarbe.gruen : .secondary)
                .frame(width: 44, height: 44)
                .background((pc.online == true ? HubFarbe.gruen : Color.secondary).opacity(0.16), in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(pc.name ?? "PC").font(.headline).lineLimit(1)
                HStack(spacing: 6) {
                    ZustandsPunkt(farbe: pc.online == true ? HubFarbe.gruen : laeuftAn ? HubFarbe.bernstein : .secondary)
                    Text(pc.online == true ? "Online" : laeuftAn ? "Startet …" : "Aus")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if laeuftAn {
                ProgressView()
            } else if pc.online == true {
                // Öffnet die Claude-App bei den Chats, die der PC freigegeben hat.
                Button("Claude", systemImage: "bubble.left.and.text.bubble.right.fill") {
                    if let url = URL(string: "https://claude.ai/code") { oeffnen(url) }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.glass)
                .accessibilityIdentifier("pc-claude")
            } else {
                Button("Starten", systemImage: "power") {
                    startet = true
                    Task {
                        await hub.pcStarten()
                        startet = false
                    }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.glassProminent)
                .tint(HubFarbe.akzent)
                .accessibilityIdentifier("pc-starten")
            }
        }
        .glasKarte(radius: 22)
        .animation(.snappy, value: pc)
        .animation(.snappy, value: startet)
        .contextMenu {
            Button("Nicht mehr anzeigen", systemImage: "eye.slash") {
                Task {
                    if await hub.aktion("/api/pc", methode: "DELETE") { await hub.ladePC() }
                }
            }
        }
    }
}
