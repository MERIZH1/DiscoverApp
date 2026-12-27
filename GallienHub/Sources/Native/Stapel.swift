import SwiftUI

struct StapelListe: Decodable {
    struct Stapel: Decodable, Identifiable, Hashable {
        struct Teil: Decodable, Hashable {
            let name: String
            let displayName: String?
            let state: String?
            let status: String?
            let oneshot: Bool?
        }
        let project: String
        let name: String
        let state: String
        let running: Int?
        let total: Int?
        let protected: Bool?
        let containers: [Teil]?
        var id: String { project }

        var laeuft: Bool { state != "stopped" }
        var farbe: Color {
            switch state {
            case "running": HubFarbe.gruen
            case "partial": HubFarbe.bernstein
            default: Color.secondary.opacity(0.5)
            }
        }
        var zustand: String {
            switch state {
            case "running": "läuft"
            case "partial": "\(running ?? 0) von \(total ?? 0) laufen"
            default: "gestoppt"
            }
        }
    }
    let stacks: [Stapel]
}

/// Ganze Compose-Projekte (AzerothCore, Seafile, Paperless …) auf einmal schalten.
struct StapelAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: StapelListe?
    @State private var fehler: String?
    @State private var arbeit: String?
    @State private var ergebnis: HostUebersicht.Auftrag?
    @State private var stoppen: StapelListe.Stapel?

    var body: some View {
        List {
            if let arbeit { Section { ArbeitsZeile(text: arbeit) }.glasZeile() }
            if let ergebnis { AuftragsErgebnis(auftrag: ergebnis) }
            if let stand {
                Section {
                    ForEach(stand.stacks.filter { $0.protected != true }) { zeile($0) }
                }
                .glasZeile()
                Section("Bleiben an") {
                    ForEach(stand.stacks.filter { $0.protected == true }) { stapel in
                        HStack(spacing: 12) {
                            Circle().fill(stapel.farbe).frame(width: 8, height: 8)
                            Text(stapel.name)
                            Spacer()
                            Image(systemName: "lock.fill").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
                .glasZeile()
            } else {
                Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Stacks")
        .task { await laden() }
        .refreshable { await laden() }
        .rueckfrage("\(stoppen?.name ?? "") stoppen?", isPresented: Binding(get: { stoppen != nil }, set: { if !$0 { stoppen = nil } }),
                            presenting: stoppen) { stapel in
            Button("Stoppen", role: .destructive) {
                Task { await schalten(stapel, an: false) }
            }
        } message: { stapel in
            Text("Alle \(stapel.total ?? 0) Container bleiben aus, bis du den Stack wieder startest.")
        }
    }

    private func zeile(_ stapel: StapelListe.Stapel) -> some View {
        HStack(spacing: 12) {
            Circle().fill(stapel.farbe).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(stapel.name).font(.subheadline.weight(.semibold))
                Text("\(stapel.zustand) · \((stapel.containers ?? []).map(\.name).joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            // Läuft nur ein Teil, ist meistens Starten gemeint; Stoppen gibt es dann per langem Druck.
            let starten = stapel.state != "running"
            Button {
                if starten { Task { await schalten(stapel, an: true) } } else { stoppen = stapel }
            } label: {
                Text(starten ? "Starten" : "Stoppen").font(.caption.weight(.semibold))
            }
            .buttonStyle(.glass)
            .tint(starten ? HubFarbe.gruen : HubFarbe.rot)
            .disabled(arbeit != nil)
        }
        .contextMenu {
            if arbeit == nil {
                if stapel.state != "running" {
                    Button("Starten", systemImage: "play.fill") { Task { await schalten(stapel, an: true) } }
                }
                if stapel.laeuft {
                    Button("Stoppen …", systemImage: "stop.fill", role: .destructive) { stoppen = stapel }
                }
            }
        }
    }

    private func schalten(_ stapel: StapelListe.Stapel, an: Bool) async {
        ergebnis = nil
        arbeit = an ? "\(stapel.name) startet …" : "\(stapel.name) wird gestoppt …"
        defer { arbeit = nil }
        guard let id = await HostAuftrag.starte(hub, "/api/stacks/\(HubAdresse.pfad(stapel.project))", body: ["action": an ? "start" : "stop"]) else {
            await laden()
            return
        }
        ergebnis = await HostAuftrag.ergebnis(hub, id: id, hoechstens: .seconds(960))
        await laden()
        await hub.ladeContainer()
    }

    private func laden() async {
        do {
            stand = try await hub.frisch("/api/stacks", als: StapelListe.self)
            fehler = nil
        } catch {
            if !error.istAbbruch { fehler = error.localizedDescription }
        }
    }
}
