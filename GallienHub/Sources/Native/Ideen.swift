import SwiftUI
import UIKit

struct IdeenStand: Decodable {
    struct Idee: Decodable, Identifiable, Hashable {
        let id: String
        let text: String
        let project: String
        let createdAt: Int?
        let doneAt: Int?

        var erledigt: Bool { doneAt != nil }
    }
    let projects: [String]
    let ideas: [Idee]
}

/// Ideen-Eingang: schnell notieren, Projekt dazu, später abhaken.
struct IdeenAnsicht: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.dismiss) private var schliessen
    @AppStorage("gallienHub.ideenProjekt") private var projekt = ""
    @State private var stand: IdeenStand?
    @State private var fehler: String?
    /// Bleibt liegen, wenn man mittendrin schließt.
    @AppStorage("gallienHub.ideenEntwurf") private var text = ""
    @State private var speichert = false
    @State private var neuesProjekt = false
    @State private var projektName = ""
    @State private var bearbeiten: IdeenStand.Idee?
    @State private var neuerText = ""
    @FocusState private var schreibt: Bool

    private var projekte: [String] { stand?.projects ?? [] }
    private var offen: [IdeenStand.Idee] { (stand?.ideas ?? []).filter { !$0.erledigt } }
    private var erledigt: [IdeenStand.Idee] { (stand?.ideas ?? []).filter(\.erledigt) }
    private var leer: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            List {
                if stand == nil, let fehler {
                    Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
                }
                Section {
                    TextField("Neue Idee", text: $text, axis: .vertical)
                        .lineLimit(2...8)
                        .focused($schreibt)
                        .accessibilityIdentifier("idee-text")
                    Picker("Projekt", selection: $projekt) {
                        ForEach(projekte, id: \.self) { Text($0).tag($0) }
                    }
                    Button { Task { await notieren() } } label: {
                        Label("Notieren", systemImage: "plus.circle.fill").font(.body.weight(.semibold))
                    }
                    .disabled(leer || speichert || projekt.isEmpty)
                }
                .glasZeile()

                ForEach(projekte, id: \.self) { name in
                    let ideen = offen.filter { $0.project == name }
                    if !ideen.isEmpty {
                        Section {
                            ForEach(ideen) { zeile($0) }
                        } header: {
                            HStack {
                                Text(name)
                                Spacer()
                                Button {
                                    UIPasteboard.general.string = ideen.map { "- \($0.text)" }.joined(separator: "\n")
                                    hub.zeige("\(ideen.count == 1 ? "1 Idee" : "\(ideen.count) Ideen") kopiert.")
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .accessibilityLabel("Ideen zu \(name) kopieren")
                            }
                        }
                        .glasZeile()
                    }
                }

                if !erledigt.isEmpty {
                    Section("Erledigt") {
                        ForEach(erledigt.prefix(30)) { zeile($0) }
                    }
                    .glasZeile()
                }
            }
            .hubGrund()
            .navigationTitle("Ideen")
            .kleinerTitel()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fertig") { schliessen() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Neues Projekt", systemImage: "folder.badge.plus") {
                            projektName = ""
                            neuesProjekt = true
                        }
                        let unbenutzt = projekte.filter { name in !(stand?.ideas ?? []).contains { $0.project == name } }
                        if projekte.count > 1, !unbenutzt.isEmpty {
                            Menu("Projekt entfernen", systemImage: "folder.badge.minus") {
                                ForEach(unbenutzt, id: \.self) { name in
                                    Button(name) { Task { await sende("/api/ideas/projects/delete", ["name": name]) } }
                                }
                            }
                        }
                    } label: {
                        Label("Projekte", systemImage: "ellipsis")
                    }
                }
            }
            .refreshable { await laden() }
            .task {
                await laden()
                if stand != nil, offen.isEmpty { schreibt = true }
            }
            .alert("Neues Projekt", isPresented: $neuesProjekt) {
                TextField("Name", text: $projektName)
                Button("Hinzufügen") {
                    let name = projektName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    // Angelegt wird es mit der ersten Idee darin.
                    if !projekte.contains(name) { stand = IdeenStand(projects: projekte + [name], ideas: stand?.ideas ?? []) }
                    projekt = name
                    schreibt = true
                }
                Button("Abbrechen", role: .cancel) {}
            }
            .alert("Idee bearbeiten", isPresented: Binding(get: { bearbeiten != nil }, set: { if !$0 { bearbeiten = nil } }),
                   presenting: bearbeiten) { idee in
                TextField("Idee", text: $neuerText, axis: .vertical)
                Button("Speichern") {
                    guard !neuerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    Task { await aendern(idee, ["text": neuerText]) }
                }
                Button("Abbrechen", role: .cancel) {}
            }
        }
    }

    private func zeile(_ idee: IdeenStand.Idee) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button { Task { await aendern(idee, ["done": !idee.erledigt]) } } label: {
                Image(systemName: idee.erledigt ? "checkmark.circle.fill" : "circle")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.title3)
                    .foregroundStyle(idee.erledigt ? HubFarbe.gruen : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(idee.erledigt ? "Wieder öffnen" : "Abhaken")
            VStack(alignment: .leading, spacing: 3) {
                Text(idee.text)
                    .strikethrough(idee.erledigt)
                    .foregroundStyle(idee.erledigt ? .secondary : .primary)
                Text(idee.erledigt ? "\(idee.project) · \(Format.vor(idee.doneAt))" : Format.vor(idee.createdAt))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .contextMenu {
            Button("Kopieren", systemImage: "doc.on.doc") { UIPasteboard.general.string = idee.text }
            Button("Bearbeiten", systemImage: "pencil") {
                neuerText = idee.text
                bearbeiten = idee
            }
            Menu("Verschieben nach", systemImage: "folder") {
                ForEach(projekte.filter { $0 != idee.project }, id: \.self) { name in
                    Button(name) { Task { await aendern(idee, ["project": name]) } }
                }
            }
            Button("Löschen", systemImage: "trash", role: .destructive) { Task { await loeschen(idee) } }
        }
        .swipeActions(allowsFullSwipe: false) {
            Button("Löschen", systemImage: "trash") { Task { await loeschen(idee) } }.tint(.red)
        }
    }

    private func laden() async {
        do {
            let neu: IdeenStand = try await hub.laden("/api/ideas")
            withAnimation(.snappy) { stand = neu }
            fehler = nil
            if !neu.projects.contains(projekt) { projekt = neu.projects.first ?? "" }
        } catch {
            guard !error.istAbbruch else { return }
            fehler = error.localizedDescription
            if stand != nil { hub.melde(error) }
        }
    }

    private func notieren() async {
        speichert = true
        defer { speichert = false }
        if await hub.aktion("/api/ideas", body: ["text": text, "project": projekt]) {
            text = ""
            await laden()
        }
    }

    private func aendern(_ idee: IdeenStand.Idee, _ werte: [String: Any]) async {
        if await hub.aktion("/api/ideas/\(idee.id)", methode: "PATCH", body: werte) { await laden() }
    }

    private func loeschen(_ idee: IdeenStand.Idee) async {
        if await hub.aktion("/api/ideas/\(idee.id)", methode: "DELETE") { await laden() }
    }

    private func sende(_ pfad: String, _ werte: [String: Any]) async {
        if await hub.aktion(pfad, body: werte) { await laden() }
    }
}
