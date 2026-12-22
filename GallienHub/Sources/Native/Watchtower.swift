import SwiftUI

struct WatchtowerStand: Decodable {
    struct Lauf: Decodable, Hashable {
        struct Problem: Decodable, Hashable {
            let container: String?
            let text: String?
        }
        let ts: Int?
        let scanned: Int?
        let updated: Int?
        let failed: Int?
        let containers: [String]?
        let errors: [Problem]?
    }
    struct Ausnahme: Decodable, Hashable {
        let name: String
        let reason: String?
        let switchable: Bool?
    }
    let installed: Bool
    let running: Bool?
    let time: String?
    let schedule: String?
    let next: Int?
    let paused: Bool?
    let keepImages: Bool?
    let covered: [String]?
    let excluded: [Ausnahme]?
    let runs: [Lauf]?
}

/// Was gerade gewünscht ist, aber vielleicht noch nicht auf dem Server angekommen.
struct WatchtowerWunsch: Equatable {
    var paused: Bool?
    var keepImages: Bool?
    var time: String?

    /// Nur was vom gemeldeten Stand abweicht, muss noch gesendet werden.
    func offen(gegen stand: WatchtowerStand) -> WatchtowerWunsch {
        WatchtowerWunsch(
            paused: paused == (stand.paused ?? false) ? nil : paused,
            keepImages: keepImages == (stand.keepImages ?? false) ? nil : keepImages,
            time: time == stand.time ? nil : time
        )
    }

    var leer: Bool { paused == nil && keepImages == nil && time == nil }

    var body: [String: Any] {
        var felder: [String: Any] = [:]
        if let paused { felder["paused"] = paused }
        if let keepImages { felder["keep_images"] = keepImages }
        if let time { felder["time"] = time }
        return felder
    }
}

/// Watchtower aktualisiert nachts die Container — hier lässt es sich steuern.
struct WatchtowerAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: WatchtowerStand?
    @State private var fehler: String?
    @State private var arbeit: String?
    @State private var ergebnis: HostUebersicht.Auftrag?
    /// Schalter springen sofort um; der Server zieht im Hintergrund nach.
    @State private var wunsch = WatchtowerWunsch()
    @State private var uebernimmt = false

    private var pausiert: Bool { wunsch.paused ?? stand?.paused ?? false }
    private var behaelt: Bool { wunsch.keepImages ?? stand?.keepImages ?? false }

    private var uhrzeit: Binding<Date> {
        Binding {
            let teile = (wunsch.time ?? stand?.time ?? "04:00").split(separator: ":").compactMap { Int($0) }
            return Calendar.current.date(bySettingHour: teile.first ?? 4, minute: teile.last ?? 0, second: 0, of: .now) ?? .now
        } set: { neu in
            let teile = Calendar.current.dateComponents([.hour, .minute], from: neu)
            let text = String(format: "%02d:%02d", teile.hour ?? 4, teile.minute ?? 0)
            guard text != wunsch.time ?? stand?.time else { return }
            wunsch.time = text
            // Beim Drehen am Rad erst senden, wenn die Uhrzeit steht.
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if wunsch.time == text { await uebernehmen() }
            }
        }
    }

    var body: some View {
        List {
            if let arbeit { Section { ArbeitsZeile(text: arbeit) }.glasZeile() }
            if let ergebnis { AuftragsErgebnis(auftrag: ergebnis) }
            if let stand, stand.installed {
                inhalt(stand)
            } else if stand?.installed == false {
                LeerHinweis(titel: "Kein Watchtower", symbol: "moon.zzz", text: "Auf dem Server läuft kein Container namens watchtower.")
                    .listRowBackground(Color.clear)
            } else {
                Section { if let fehler { Text(fehler).foregroundStyle(.secondary) } else { ProgressView() } }.glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Watchtower")
        .task { await laden() }
        .refreshable { await laden() }
    }

    @ViewBuilder
    private func inhalt(_ stand: WatchtowerStand) -> some View {
        Section {
            Toggle("Nachts aktualisieren", isOn: Binding(
                get: { !pausiert },
                set: { an in
                    wunsch.paused = !an
                    Task { await uebernehmen() }
                }
            ))
            if stand.time != nil {
                DatePicker("Uhrzeit", selection: uhrzeit, displayedComponents: .hourAndMinute)
                    .disabled(pausiert)
            } else if let plan = stand.schedule {
                LabeledContent("Zeitplan", value: plan)
            }
            Toggle("Alte Images behalten", isOn: Binding(
                get: { behaelt },
                set: { an in
                    wunsch.keepImages = an
                    Task { await uebernehmen() }
                }
            ))
        } footer: {
            if uebernimmt {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Der Server übernimmt es gerade.")
                }
            } else if stand.running != true {
                Text("Der Watchtower-Container läuft gerade nicht.")
            } else if stand.paused == true {
                Text("Pausiert: Watchtower meldet neue Images nur noch, aktualisiert aber nichts.")
            } else if let naechster = stand.next {
                Text("Nächster Lauf \(Date(timeIntervalSince1970: TimeInterval(naechster)).formatted(date: .abbreviated, time: .shortened)). Mit „Alte Images behalten“ lässt sich ein Watchtower-Update unter Updates zurücknehmen; der Server räumt alte Images später selbst auf.")
            }
        }
        .disabled(arbeit != nil)
        .glasZeile()

        Section {
            Button { Task { await lauf("/api/watchtower/run", ["container": ""], "Watchtower prüft alle Container …") } } label: {
                Label("Jetzt ausführen", systemImage: "play.circle")
            }
            .disabled(arbeit != nil || uebernimmt || stand.running != true)
        } footer: {
            Text("Läuft auch, wenn Watchtower pausiert ist. Einzelne Container: unter Updates lange tippen.")
        }
        .glasZeile()

        Section {
            if (stand.runs ?? []).isEmpty {
                Text("Noch keine Läufe im Protokoll.").foregroundStyle(.secondary)
            }
            ForEach(Array((stand.runs ?? []).prefix(7).enumerated()), id: \.offset) { _, lauf in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(lauf.ts.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(date: .abbreviated, time: .shortened) } ?? "Lauf")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text((lauf.updated ?? 0) > 0 ? "\(lauf.updated ?? 0) aktualisiert" : "nichts Neues")
                            .font(.caption)
                            .foregroundStyle((lauf.updated ?? 0) > 0 ? HubFarbe.akzent : .secondary)
                    }
                    if let neu = lauf.containers, !neu.isEmpty {
                        Text(neu.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(Array((lauf.errors ?? []).enumerated()), id: \.offset) { _, problem in
                        Label("\(problem.container ?? ""): \(problem.text ?? "")", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(HubFarbe.bernstein)
                            .lineLimit(2)
                    }
                }
            }
        } header: {
            Text("Letzte Läufe")
        }
        .glasZeile()

        Section {
            LabeledContent("Wird aktualisiert", value: "\((stand.covered ?? []).count) Container")
            ForEach(stand.excluded ?? [], id: \.name) { ausnahme in
                LabeledContent(ausnahme.name, value: ausnahme.reason ?? "ausgenommen")
            }
        } header: {
            Text("Container")
        } footer: {
            Text("Ausnehmen und aufnehmen: unter Updates lange tippen. Mit Label ausgenommene Dienste (Hub, Authentik …) regelt die Compose-Datei.")
        }
        .glasZeile()
    }

    private func laden() async {
        do {
            stand = try await hub.frisch("/api/watchtower", als: WatchtowerStand.self)
            fehler = nil
        } catch {
            fehler = error.localizedDescription
        }
    }

    /// Schickt den Wunsch, bis Server und Schalter übereinstimmen. Wer währenddessen
    /// noch einmal umschaltet, löst danach einen weiteren Durchgang aus.
    private func uebernehmen() async {
        guard !uebernimmt else { return }
        uebernimmt = true
        ergebnis = nil
        defer {
            wunsch = WatchtowerWunsch()
            uebernimmt = false
        }
        var zuletzt: WatchtowerWunsch?
        while let stand {
            let offen = wunsch.offen(gegen: stand)
            if offen.leer { return }
            if offen == zuletzt {
                hub.zeige("Watchtower hat die Einstellung nicht übernommen.", fehler: true)
                return
            }
            zuletzt = offen
            guard let id = await HostAuftrag.starte(hub, "/api/watchtower", methode: "PATCH", body: offen.body) else {
                await laden()
                return
            }
            let auftrag = await HostAuftrag.ergebnis(hub, id: id)
            await laden()
            if let auftrag, auftrag.ok != true {
                ergebnis = auftrag
                return
            }
        }
    }

    private func lauf(_ pfad: String, methode: String = "POST", _ body: [String: Any], _ text: String) async {
        ergebnis = nil
        arbeit = text
        defer { arbeit = nil }
        guard let id = await HostAuftrag.starte(hub, pfad, methode: methode, body: body) else {
            await laden()
            return
        }
        ergebnis = await HostAuftrag.ergebnis(hub, id: id, hoechstens: .seconds(2_400))
        await laden()
        await hub.ladeAktualisierungen()
    }
}
