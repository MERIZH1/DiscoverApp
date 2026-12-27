import SwiftUI

/// Eine Suche für alles: Dienste, Wünsche, neue Filme und Serien, Bereiche.
struct SuchAnsicht: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.openURL) private var oeffnen
    @State private var text = ""
    @State private var funde: [Fundstueck] = []
    /// Der Begriff, zu dem `funde` gehört.
    @State private var gesucht: String?
    @State private var fehler: String?
    @State private var angefragt: Set<String> = []
    @State private var unterwegs: Set<String> = []

    private var begriff: String { text.trimmingCharacters(in: .whitespaces) }

    private var dienste: [Container] {
        guard !begriff.isEmpty else { return [] }
        return hub.container.filter {
            $0.titel.localizedCaseInsensitiveContains(begriff) ||
            ($0.description ?? "").localizedCaseInsensitiveContains(begriff) ||
            ($0.name ?? "").localizedCaseInsensitiveContains(begriff)
        }
    }

    private var wuensche: [MedienWunsch] {
        guard !begriff.isEmpty else { return [] }
        return (hub.medien?.items ?? []).filter { $0.namen.contains { $0.localizedCaseInsensitiveContains(begriff) } }
    }

    /// Ohne das, was darüber schon unter den eigenen Wünschen steht.
    private var weitere: [Fundstueck] {
        let gezeigt = Set(wuensche.prefix(6).map { "\($0.mediaType ?? "x")-\($0.tmdbId ?? 0)" })
        return funde.filter { !gezeigt.contains($0.id) }
    }

    private struct Ziel: Identifiable {
        let id: String
        let titel: String
        let symbol: String
        var auch = ""
        let aktion: (HubStore) -> Void
    }

    private var zuletzt: [Container] {
        Array(hub.zuletzt.compactMap { hub.dienst(namens: $0.containerName) }.prefix(5))
    }

    private func suchen(sofort: Bool = false) async {
        let text = begriff
        fehler = nil
        guard text.count >= 2 else {
            funde = []
            gesucht = nil
            return
        }
        if !sofort { try? await Task.sleep(for: .milliseconds(400)) }
        guard !Task.isCancelled else { return }
        do {
            let antwort: Suchergebnis = try await hub.laden("/api/media/discover?q=\(HubAdresse.wert(text))")
            guard !Task.isCancelled else { return }
            funde = antwort.results
            gesucht = text
        } catch {
            guard !Task.isCancelled, !error.istAbbruch else { return }
            funde = []
            fehler = error.localizedDescription
        }
    }

    private func frageAn(_ fund: Fundstueck) async {
        guard unterwegs.insert(fund.id).inserted else { return }
        defer { unterwegs.remove(fund.id) }
        if await hub.aktion("/api/media/request", body: ["tmdb_id": fund.tmdbId, "media_type": "movie", "title": fund.title ?? ""]) {
            angefragt.insert(fund.id)
            await hub.ladeMedien(neu: true)
        }
    }

    private var ziele: [Ziel] {
        let alle = [
            Ziel(id: "zentrale", titel: "Zentrale", symbol: "bell") { $0.bereich = .start; $0.zentraleOffen = true },
            Ziel(id: "downloads", titel: "Downloads", symbol: "arrow.down.circle") { $0.medienAbschnitt = 1; $0.bereich = .medien },
            Ziel(id: "qualitaet", titel: "Qualität", symbol: "sparkles.tv") { $0.medienAbschnitt = 2; $0.bereich = .medien },
            Ziel(id: "appstore", titel: "App-Store", symbol: "bag") { $0.diensteAbschnitt = 1; $0.bereich = .dienste },
            Ziel(id: "updates", titel: "Updates", symbol: "arrow.triangle.2.circlepath") { $0.diensteAbschnitt = 2; $0.bereich = .dienste },
            Ziel(id: "dateien", titel: "Dateien", symbol: "folder") { $0.vorfuehren("dateien") },
            Ziel(id: "server", titel: "Server", symbol: "cpu", auch: "Hardware") { $0.bereich = .server },
        ]
            .filter { $0.id != "dateien" || hub.istAdmin }
        guard !begriff.isEmpty else { return alle }
        return alle.filter { $0.titel.localizedCaseInsensitiveContains(begriff) || $0.auch.localizedCaseInsensitiveContains(begriff) }
    }

    var body: some View {
        NavigationStack {
            List {
                if begriff.isEmpty, !zuletzt.isEmpty {
                    Section("Zuletzt geöffnet") {
                        ForEach(zuletzt) { DienstTreffer(dienst: $0) }
                    }
                    .glasZeile()
                }

                if !dienste.isEmpty {
                    Section("Dienste") {
                        ForEach(dienste.prefix(8)) { DienstTreffer(dienst: $0) }
                    }
                    .glasZeile()
                }

                if !wuensche.isEmpty {
                    Section("Deine Wünsche") {
                        ForEach(wuensche.prefix(6)) { wunsch in
                            NavigationLink { WunschZiel(wunsch: wunsch) } label: { WunschZeile(wunsch: wunsch) }
                        }
                    }
                    .glasZeile()
                }

                if !weitere.isEmpty {
                    Section("Filme und Serien") {
                        ForEach(weitere.prefix(12)) { fund in
                            if fund.known == true {
                                NavigationLink { TitelNachTmdb(fund: fund) } label: { FundZeile(fund: fund, angefragt: false) }
                            } else if fund.istSerie {
                                NavigationLink {
                                    StaffelAuswahl(fund: fund) { angefragt.insert(fund.id) }
                                } label: {
                                    FundZeile(fund: fund, angefragt: angefragt.contains(fund.id))
                                }
                                .disabled(angefragt.contains(fund.id))
                            } else {
                                Button { Task { await frageAn(fund) } } label: {
                                    FundZeile(fund: fund, angefragt: angefragt.contains(fund.id), laeuft: unterwegs.contains(fund.id))
                                }
                                .buttonStyle(.plain)
                                .disabled(angefragt.contains(fund.id) || unterwegs.contains(fund.id))
                            }
                        }
                    }
                    .glasZeile()
                }

                if begriff.count >= 2, gesucht != begriff {
                    Section("Filme und Serien") { LadeZeile(fehler: fehler) { await suchen(sofort: true) } }.glasZeile()
                }

                if !ziele.isEmpty {
                    Section(begriff.isEmpty ? "Schnell zu" : "Bereiche") {
                        ForEach(ziele) { ziel in
                            Button { ziel.aktion(hub) } label: {
                                Label(ziel.titel, systemImage: ziel.symbol)
                            }
                        }
                    }
                    .glasZeile()
                }
            }
            .hubGrund()
            .overlay {
                if !begriff.isEmpty, gesucht == begriff || begriff.count < 2,
                   dienste.isEmpty, wuensche.isEmpty, funde.isEmpty, ziele.isEmpty {
                    ContentUnavailableView.search(text: begriff)
                }
            }
            .navigationTitle("Suche")
            .toolbarTitleDisplayMode(.inlineLarge)
            .searchable(text: $text, prompt: "Dienste, Filme, Serien …")
            .task(id: begriff) {
                // Zurück aus einer Unterseite: Die Treffer stehen noch.
                if gesucht != begriff { await suchen() }
            }
        }
    }
}

private struct DienstTreffer: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.openURL) private var oeffnen
    let dienst: Container

    var body: some View {
        Button {
            Task { await hub.oeffne(dienst, mit: oeffnen) }
        } label: {
            HStack(spacing: 12) {
                DienstSymbol(icon: dienst.icon, schluessel: dienst.name ?? dienst.id, groesse: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(dienst.titel).font(.subheadline.weight(.semibold))
                    Text(dienst.description ?? dienst.zustandText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.up.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { DienstMenue(dienst: dienst) }
    }
}
