import SwiftUI

struct HeimnetzStand: Decodable {
    struct Geraet: Decodable, Identifiable, Hashable {
        let id: Int
        let mac: String
        let ip: String
        let name: String?
        let vendor: String?
        let online: Bool?
        let known: Bool?
        let new: Bool?
        let firstSeen: Int?

        var titel: String {
            if let name, !name.isEmpty { return name }
            if let vendor, !vendor.isEmpty { return vendor }
            return ip
        }
        /// Für die Liste: Hersteller statt MAC — außer er steht schon als Name darüber.
        var kurz: String {
            let hersteller = vendor ?? ""
            return [ip, hersteller.isEmpty || hersteller == titel ? mac : hersteller].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        var zeile: String {
            [ip, mac, vendor ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }
    let available: Bool?
    let devices: [Geraet]?
}

/// Geräte im LAN aus WatchYourLAN, für die Sicherheitsseite.
struct HeimnetzAbschnitt: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: HeimnetzStand?
    @State private var alle = false
    @State private var benennen: HeimnetzStand.Geraet?
    @State private var name = ""

    private var geraete: [HeimnetzStand.Geraet] { stand?.devices ?? [] }

    var body: some View {
        Section {
            if stand?.available != true {
                LadeZeile(fehler: stand == nil ? nil : "WatchYourLAN antwortet gerade nicht.") { await laden() }
            } else {
                if geraete.isEmpty { Text("Keine Geräte gefunden.").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(alle ? geraete : Array(geraete.prefix(10))) { zeile($0) }
                if geraete.count > 10 {
                    Button(alle ? "Weniger zeigen" : "Alle \(geraete.count) zeigen") {
                        withAnimation(.snappy) { alle.toggle() }
                    }
                    .font(.subheadline)
                }
            }
        } header: {
            Text("Heimnetz · \(geraete.filter { $0.online == true }.count) online")
        }
        .glasZeile()
        .task { await laden() }
        .alert(benennen?.known == true ? "Umbenennen" : "Als bekannt markieren",
               isPresented: Binding(get: { benennen != nil }, set: { if !$0 { benennen = nil } }),
               presenting: benennen) { geraet in
            TextField("Name", text: $name)
            Button(geraet.known == true ? "Speichern" : "Bekannt") {
                Task { await markieren(geraet) }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { geraet in
            Text(geraet.zeile)
        }
    }

    private func zeile(_ geraet: HeimnetzStand.Geraet) -> some View {
        HStack(spacing: 12) {
            Circle().fill(geraet.online == true ? HubFarbe.gruen : Color.secondary.opacity(0.4)).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(geraet.titel).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if geraet.new == true {
                        Text("neu")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(HubFarbe.bernstein.opacity(0.25), in: .capsule)
                            .foregroundStyle(HubFarbe.bernstein)
                    }
                }
                Text(geraet.kurz).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer()
            if geraet.known != true {
                Button {
                    name = geraet.name ?? ""
                    benennen = geraet
                } label: {
                    Text("Bekannt").font(.caption.weight(.semibold))
                }
                .buttonStyle(.glass)
                .tint(geraet.new == true ? HubFarbe.bernstein : .secondary)
            }
        }
        .contextMenu {
            Button("Umbenennen", systemImage: "pencil") {
                name = geraet.name ?? ""
                benennen = geraet
            }
            if hub.pc?.mac?.lowercased() != geraet.mac.lowercased() {
                Button("Als mein PC festlegen", systemImage: "desktopcomputer") {
                    Task {
                        if await hub.aktion("/api/pc", methode: "PUT", body: ["mac": geraet.mac, "name": geraet.name ?? ""]) { await hub.ladePC() }
                    }
                }
            }
            Button("IP kopieren", systemImage: "doc.on.doc") { UIPasteboard.general.string = geraet.ip }
            Button("MAC kopieren", systemImage: "doc.on.doc") { UIPasteboard.general.string = geraet.mac }
        }
    }

    private func markieren(_ geraet: HeimnetzStand.Geraet) async {
        let pfad = "/api/security/lan/\(HubAdresse.pfad(geraet.mac))/known"
        if await hub.aktion(pfad, body: ["name": name.trimmingCharacters(in: .whitespaces)]) {
            await laden()
            await hub.ladeEreignisse()
        }
    }

    private func laden() async {
        stand = (try? await hub.frisch("/api/security/lan", als: HeimnetzStand.self)) ?? HeimnetzStand(available: false, devices: [])
    }
}
