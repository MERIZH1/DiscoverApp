import SwiftUI
import UniformTypeIdentifiers

// MARK: - Modelle

struct KontenStand: Decodable {
    let ready: Bool
    let me: String?
    let users: [Konto]
    let groups: [KontoGruppe]
    let serviceAccounts: Int?
}

struct KontoGruppe: Decodable, Hashable, Identifiable {
    let pk: String
    let name: String
    let superuser: Bool?
    let members: Int?
    var id: String { pk }
}

struct Konto: Decodable, Hashable, Identifiable {
    struct GruppenVerweis: Decodable, Hashable {
        let pk: String
        let name: String?
    }
    struct Geraet: Decodable, Hashable {
        let name: String?
        let kind: String?
        let label: String?
        let lastUsed: Int?
    }
    struct Sitzung: Decodable, Hashable {
        let uuid: String?
        let ip: String?
        let used: Int?
        let agent: String?
    }
    let pk: Int
    let username: String
    let name: String?
    let email: String?
    let active: Bool
    let superuser: Bool?
    let lastLogin: Int?
    let groups: [GruppenVerweis]?
    let devices: [Geraet]?
    let sessions: [Sitzung]?
    var id: Int { pk }
    var titel: String { (name ?? "").isEmpty ? username : name! }
    var gruppenNamen: String { (groups ?? []).compactMap(\.name).joined(separator: ", ") }
}

private struct NeuesKontoAntwort: Decodable {
    let user: Konto
    let password: String
}

private struct PasswortAntwort: Decodable {
    let password: String
}

private struct KontoMeldung: Decodable {
    let message: String?
    let account: Konto?
}

/// Ein Passwort, das nur einmal angezeigt wird.
struct EinmalPasswort: Identifiable {
    let id = UUID()
    let benutzer: String
    let wert: String
}

// MARK: - Liste

struct KontenAnsicht: View {
    @Environment(HubStore.self) private var hub
    @State private var stand: KontenStand?
    @State private var fehler: String?
    @State private var neuOffen = false
    @State private var passwort: EinmalPasswort?
    /// Wartet, bis das Blatt „Neues Konto“ ganz zu ist — sonst ginge das nächste gar nicht auf.
    @State private var wartend: EinmalPasswort?

    var body: some View {
        List {
            if let stand, !stand.ready {
                LeerHinweis(titel: "Noch nicht eingerichtet", symbol: "person.2.slash",
                            text: "Der Hub hat noch keinen Schlüssel für Authentik.")
                    .listRowBackground(Color.clear)
            } else if let stand {
                let aktiv = stand.users.filter(\.active)
                let gesperrt = stand.users.filter { !$0.active }
                Section {
                    ForEach(aktiv) { konto in zeile(konto, stand) }
                } header: {
                    Text("\(aktiv.count) Konten")
                } footer: {
                    if let dienste = stand.serviceAccounts, dienste > 0 {
                        Text("\(dienste) Dienstkonten ausgeblendet.")
                    }
                }
                .glasZeile()
                if !gesperrt.isEmpty {
                    Section("Gesperrt") {
                        ForEach(gesperrt) { konto in zeile(konto, stand) }
                    }
                    .glasZeile()
                }
            } else {
                Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle("Konten")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { neuOffen = true } label: { Image(systemName: "person.badge.plus") }
                    .disabled(stand?.ready != true)
                    .accessibilityLabel("Konto anlegen")
            }
        }
        .task { await laden() }
        .refreshable { await laden() }
        .sheet(isPresented: $neuOffen, onDismiss: {
            passwort = wartend
            wartend = nil
        }) {
            NavigationStack {
                NeuesKontoAnsicht(gruppen: stand?.groups ?? []) { neu in
                    wartend = neu
                    neuOffen = false
                    Task { await laden() }
                }
            }
            .mitHinweisen()
        }
        .sheet(item: $passwort) { PasswortAnzeige(passwort: $0) }
    }

    private func zeile(_ konto: Konto, _ stand: KontenStand) -> some View {
        NavigationLink {
            KontoDetail(pk: konto.pk, gruppen: stand.groups, ich: stand.me ?? "") { await laden() }
        } label: {
            HStack(spacing: 12) {
                Text(String(konto.titel.prefix(1)).uppercased())
                    .font(.headline)
                    .frame(width: 36, height: 36)
                    .background((konto.superuser == true ? HubFarbe.rot : HubFarbe.akzent).opacity(0.25), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(konto.titel).font(.subheadline.weight(.semibold))
                        if konto.username == stand.me {
                            Text("du").font(.caption2.weight(.bold)).foregroundStyle(HubFarbe.akzent)
                        }
                    }
                    Text(konto.gruppenNamen.isEmpty ? konto.username : konto.gruppenNamen)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if let zuletzt = konto.lastLogin {
                    Text(Format.vor(zuletzt)).font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func laden() async {
        do {
            stand = try await hub.frisch("/api/accounts", als: KontenStand.self)
            fehler = nil
        } catch {
            guard !error.istAbbruch else { return }
            fehler = error.localizedDescription
            if stand != nil { hub.melde(error) }
        }
    }
}

// MARK: - Einzelnes Konto

struct KontoDetail: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.dismiss) private var dismiss
    let pk: Int
    let gruppen: [KontoGruppe]
    let ich: String
    let geaendert: () async -> Void

    @State private var konto: Konto?
    @State private var fehler: String?
    @State private var name = ""
    @State private var email = ""
    @State private var arbeit = false
    @State private var frage: Frage?
    @State private var passwort: EinmalPasswort?

    enum Frage: String, Identifiable {
        case passwort, abmelden, faktoren, loeschen
        var id: String { rawValue }
    }

    private var eigenes: Bool { konto?.username.lowercased() == ich.lowercased() }

    var body: some View {
        List {
            if let konto {
                Section {
                    LabeledContent("Benutzername", value: konto.username)
                    if let zuletzt = konto.lastLogin {
                        LabeledContent("Zuletzt angemeldet", value: Format.vor(zuletzt))
                    } else {
                        LabeledContent("Zuletzt angemeldet", value: "noch nie")
                    }
                    if konto.superuser == true {
                        Label("Verwalter in Authentik", systemImage: "crown.fill").foregroundStyle(HubFarbe.bernstein)
                    }
                }
                .glasZeile()

                Section {
                    TextField("Name", text: $name)
                    TextField("E-Mail", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if name != (konto.name ?? "") || email != (konto.email ?? "") {
                        Button("Angaben speichern") { Task { await aendern(["name": name, "email": email]) } }
                            .disabled(arbeit)
                    }
                } header: {
                    Text("Angaben")
                }
                .glasZeile()

                Section {
                    ForEach(gruppen) { gruppe in
                        SofortSchalter(an: (konto.groups ?? []).contains { $0.pk == gruppe.pk }, sichern: { an in
                            await gruppeSetzen(gruppe, an)
                        }) {
                            HStack(spacing: 6) {
                                Text(gruppe.name)
                                if gruppe.superuser == true {
                                    Image(systemName: "crown.fill").font(.caption).foregroundStyle(HubFarbe.bernstein)
                                }
                            }
                        }
                        .disabled(arbeit)
                    }
                } header: {
                    Text("Gruppen")
                } footer: {
                    Text("Gruppen mit Krone machen zum Verwalter.")
                }
                .glasZeile()

                Section {
                    SofortSchalter("Konto aktiv", an: konto.active) { an in await aendern(["active": an]) }
                        .disabled(arbeit || eigenes)
                    Button { frage = .passwort } label: { Label("Neues Passwort", systemImage: "key.fill") }
                    Button { frage = .abmelden } label: {
                        Label("Überall abmelden (\((konto.sessions ?? []).count))", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .disabled((konto.sessions ?? []).isEmpty)
                    Button { frage = .faktoren } label: {
                        Label("Zweiten Faktor zurücksetzen (\((konto.devices ?? []).count))", systemImage: "lock.rotation")
                    }
                    .disabled((konto.devices ?? []).isEmpty)
                } header: {
                    Text("Zugang")
                } footer: {
                    Text(eigenes ? "Das eigene Konto lässt sich hier nicht sperren." : "Sperren beendet auch alle laufenden Sitzungen.")
                }
                .disabled(arbeit)
                .glasZeile()

                if let geraete = konto.devices, !geraete.isEmpty {
                    Section("Anmeldegeräte") {
                        ForEach(Array(geraete.enumerated()), id: \.offset) { _, geraet in
                            LabeledContent(geraet.name ?? "Gerät", value: geraet.label ?? "")
                        }
                    }
                    .glasZeile()
                }
                if let sitzungen = konto.sessions, !sitzungen.isEmpty {
                    Section("Sitzungen") {
                        ForEach(Array(sitzungen.enumerated()), id: \.offset) { _, sitzung in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sitzung.agent ?? "Browser").font(.subheadline)
                                Text([sitzung.ip, sitzung.used.map { Format.vor($0) }].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .glasZeile()
                }

                if !eigenes {
                    Section {
                        Button(role: .destructive) { frage = .loeschen } label: { RotesLabel("Konto löschen", symbol: "trash") }
                            .tint(.red)
                    }
                    .disabled(arbeit)
                    .glasZeile()
                }
            } else {
                Section { LadeZeile(fehler: fehler) { await laden() } }.glasZeile()
            }
        }
        .hubGrund()
        .navigationTitle(konto?.titel ?? "Konto")
        .kleinerTitel()
        .task { await laden() }
        .refreshable { await laden() }
        .sheet(item: $passwort) { PasswortAnzeige(passwort: $0) }
        .rueckfrage(titel(frage), isPresented: Binding(get: { frage != nil }, set: { if !$0 { frage = nil } }),
                            presenting: frage) { art in
            switch art {
            case .passwort: Button("Neues Passwort setzen") { Task { await neuesPasswort() } }
            case .abmelden: Button("Abmelden", role: .destructive) { Task { await post("logout") } }
            case .faktoren: Button("Zurücksetzen", role: .destructive) { Task { await post("mfa-reset") } }
            case .loeschen: Button("Endgültig löschen", role: .destructive) { Task { await loeschen() } }
            }
        } message: { art in
            switch art {
            case .passwort: Text("Das alte Passwort gilt sofort nicht mehr. Das neue siehst du einmal.")
            case .abmelden: Text("Alle Browser und Apps müssen sich neu anmelden.")
            case .faktoren: Text("Authenticator-Apps und Schlüssel werden entfernt. Bei der nächsten Anmeldung richtet das Konto sie neu ein.")
            case .loeschen: Text("Das Konto verschwindet aus Authentik. Das lässt sich nicht rückgängig machen — Sperren wäre die sanftere Wahl.")
            }
        }
    }

    private func titel(_ art: Frage?) -> String {
        let wer = konto?.titel ?? "Konto"
        switch art {
        case .passwort: return "Neues Passwort für \(wer)?"
        case .abmelden: return "\(wer) überall abmelden?"
        case .faktoren: return "Zweiten Faktor von \(wer) zurücksetzen?"
        case .loeschen: return "\(wer) löschen?"
        case nil: return ""
        }
    }

    /// Was du bei Name und E-Mail schon getippt, aber nicht gespeichert hast, bleibt stehen.
    private func uebernehmen(_ neu: Konto, gespeichert: Bool = false) {
        let getippt = konto.map { name != ($0.name ?? "") || email != ($0.email ?? "") } ?? false
        konto = neu
        if getippt, !gespeichert { return }
        name = neu.name ?? ""
        email = neu.email ?? ""
    }

    private func laden() async {
        do {
            uebernehmen(try await hub.frisch("/api/accounts/\(pk)", als: Konto.self))
            fehler = nil
        } catch {
            guard !error.istAbbruch else { return }
            fehler = error.localizedDescription
            if konto != nil { hub.melde(error) }
        }
    }

    private func aendern(_ werte: [String: Any]) async {
        arbeit = true
        defer { arbeit = false }
        do {
            uebernehmen(try await hub.senden("/api/accounts/\(pk)", methode: "PATCH", body: werte, als: Konto.self),
                        gespeichert: werte["name"] != nil)
            hub.zeige("Gespeichert.")
            await geaendert()
        } catch {
            hub.melde(error)
            await laden()
        }
    }

    private func gruppeSetzen(_ gruppe: KontoGruppe, _ an: Bool) async {
        var auswahl = Set((konto?.groups ?? []).map(\.pk))
        if an { auswahl.insert(gruppe.pk) } else { auswahl.remove(gruppe.pk) }
        await aendern(["groups": Array(auswahl)])
    }

    private func neuesPasswort() async {
        arbeit = true
        defer { arbeit = false }
        do {
            let antwort = try await hub.senden("/api/accounts/\(pk)/password", als: PasswortAntwort.self)
            passwort = EinmalPasswort(benutzer: konto?.username ?? "", wert: antwort.password)
        } catch {
            hub.melde(error)
        }
    }

    private func post(_ was: String) async {
        arbeit = true
        defer { arbeit = false }
        do {
            let antwort = try await hub.senden("/api/accounts/\(pk)/\(was)", als: KontoMeldung.self)
            if let neu = antwort.account { uebernehmen(neu) }
            hub.zeige(antwort.message ?? "Erledigt.")
        } catch {
            hub.melde(error)
        }
    }

    private func loeschen() async {
        arbeit = true
        defer { arbeit = false }
        if await hub.aktion("/api/accounts/\(pk)", methode: "DELETE") {
            await geaendert()
            dismiss()
        }
    }
}

// MARK: - Neues Konto

struct NeuesKontoAnsicht: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.dismiss) private var dismiss
    let gruppen: [KontoGruppe]
    let fertig: (EinmalPasswort) -> Void
    @State private var benutzername = ""
    @State private var name = ""
    @State private var email = ""
    @State private var auswahl: Set<String> = []
    @State private var arbeit = false

    private var gueltig: Bool {
        benutzername.range(of: "^[A-Za-z0-9][A-Za-z0-9_.@+-]{0,149}$", options: .regularExpression) != nil
    }

    var body: some View {
        Form {
            Section {
                TextField("Benutzername", text: $benutzername)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Name", text: $name)
                TextField("E-Mail (optional)", text: $email)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("Das Passwort siehst du nach dem Anlegen.")
            }
            Section("Gruppen") {
                ForEach(gruppen) { gruppe in
                    Toggle(isOn: Binding(
                        get: { auswahl.contains(gruppe.pk) },
                        set: { an in if an { auswahl.insert(gruppe.pk) } else { auswahl.remove(gruppe.pk) } }
                    )) {
                        HStack(spacing: 6) {
                            Text(gruppe.name)
                            if gruppe.superuser == true {
                                Image(systemName: "crown.fill").font(.caption).foregroundStyle(HubFarbe.bernstein)
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .hubGrund()
        .navigationTitle("Neues Konto")
        .kleinerTitel()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if arbeit { ProgressView() } else {
                    Button("Anlegen") { Task { await anlegen() } }.disabled(!gueltig)
                }
            }
        }
    }

    private func anlegen() async {
        arbeit = true
        defer { arbeit = false }
        do {
            let antwort = try await hub.senden("/api/accounts", body: [
                "username": benutzername, "name": name, "email": email, "groups": Array(auswahl),
            ], als: NeuesKontoAntwort.self)
            fertig(EinmalPasswort(benutzer: antwort.user.username, wert: antwort.password))
        } catch {
            hub.melde(error)
        }
    }
}

// MARK: - Passwort einmal zeigen

struct PasswortAnzeige: View {
    @Environment(\.dismiss) private var dismiss
    let passwort: EinmalPasswort
    @State private var kopiert = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "key.fill").font(.system(size: 40)).foregroundStyle(HubFarbe.bernstein)
                Text(passwort.benutzer).font(.headline)
                Text(passwort.wert)
                    .font(.title2.monospaced().weight(.semibold))
                    .textSelection(.enabled)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16))
                Button {
                    // Nur auf diesem Gerät und nach zwei Minuten wieder weg.
                    UIPasteboard.general.setItems([[UTType.plainText.identifier: passwort.wert]],
                                                  options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    kopiert = true
                } label: {
                    Label(kopiert ? "Kopiert" : "Kopieren", systemImage: kopiert ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.glassProminent)
                .tint(HubFarbe.akzent)
                Text("Wird nur jetzt angezeigt. Nach der ersten Anmeldung kann das Konto es in Authentik selbst ändern.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .hubGrund()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
        .interactiveDismissDisabled()
    }
}
