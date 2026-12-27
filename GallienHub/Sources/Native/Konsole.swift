import LocalAuthentication
import SwiftUI

// MARK: - Root-Konsole

struct KonsolenErgebnis: Decodable {
    let done: Bool
    let ok: Bool?
    let output: String?
    let exit: Int?
    let cwd: String?
    let duration: Double?
    let timeout: Bool?
}

enum Entsperren {
    /// Face ID oder Gerätecode. Ohne eingerichteten Gerätecode bleibt die Konsole zu.
    nonisolated static func pruefe(_ grund: String) async -> Bool {
        let kontext = LAContext()
        var fehler: NSError?
        guard kontext.canEvaluatePolicy(.deviceOwnerAuthentication, error: &fehler) else { return false }
        return (try? await kontext.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: grund)) ?? false
    }
}

struct KonsoleAnsicht: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.scenePhase) private var phase
    @State private var entsperrt = false
    @State private var abgelehnt = false
    @State private var eintraege: [Eintrag] = []
    @State private var eingabe = ""
    @State private var cwd = "/root"
    @State private var laeuft = false
    @State private var verlauf: [String] = []
    @State private var verlaufStelle: Int?
    @AppStorage("konsole.frist") private var frist = 300
    @FocusState private var fokus: Bool

    struct Eintrag: Identifiable, Equatable {
        let id = UUID()
        let cwd: String
        let befehl: String
        var ausgabe = ""
        var exit: Int?
        var fertig = false
        var dauer: Double?
    }

    private static let schnell: [(String, String)] = [
        ("Belegung", "df -h -x tmpfs -x overlay"),
        ("Speicher", "free -h"),
        ("Container", "docker ps --format 'table {{.Names}}\\t{{.Status}}'"),
        ("Fehlgeschlagene Units", "systemctl --failed --no-legend"),
        ("Fehler im Journal", "journalctl -p err -n 40 --no-pager"),
        ("Last", "uptime"),
        ("Größte Ordner hier", "du -xh --max-depth=1 . 2>/dev/null | sort -h | tail -15"),
    ]

    var body: some View {
        Group {
            if entsperrt { konsole } else { schloss }
        }
        .hubGrund()
        .navigationTitle("Root-Konsole")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: phase) { _, neu in
            // Wer die App verlässt, muss beim Zurückkommen neu entsperren.
            if neu != .active && !hub.demo { entsperrt = false }
        }
        .task { if !entsperrt { await entsperren() } }
    }

    private var schloss: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 52))
                .foregroundStyle(HubFarbe.rot)
            Text("Volle Rechte auf dem Server").font(.title3.weight(.semibold))
            Text(abgelehnt ? "Nicht entsperrt. Ohne eingerichteten Gerätecode bleibt die Konsole zu."
                 : "Jeder Befehl läuft als root und landet im Protokoll. Beim Öffnen bekommst du eine Mitteilung.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { Task { await entsperren() } } label: {
                Label("Entsperren", systemImage: "faceid").frame(maxWidth: 240)
            }
            .buttonStyle(.glassProminent)
            .tint(HubFarbe.rot)
            .controlSize(.large)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var konsole: some View {
        ScrollViewReader { leser in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if eintraege.isEmpty {
                        Text("Befehle laufen einzeln, ohne Eingabe, als root. `cd` gilt für die nächsten Befehle. Hintergrundprozesse enden mit dem Befehl — für Dauerläufer `systemd-run` nehmen.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(eintraege) { eintrag in
                        zeile(eintrag).id(eintrag.id)
                    }
                    Color.clear.frame(height: 1).id("ende")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            // Nur beim neuen Befehl. Läuft die Ausgabe weiter, darf man oben in Ruhe lesen.
            .onChange(of: eintraege.count) { _, _ in
                withAnimation(.snappy) { leser.scrollTo("ende", anchor: .bottom) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { eingabeLeiste }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Frist", selection: $frist) {
                        Text("1 Minute").tag(60)
                        Text("5 Minuten").tag(300)
                        Text("30 Minuten").tag(1800)
                    }
                    Button("Alles kopieren", systemImage: "doc.on.doc") { kopiere(Self.abschrift(eintraege)) }
                        .disabled(eintraege.isEmpty)
                    if !eintraege.isEmpty {
                        ShareLink(item: Self.abschrift(eintraege)) { Label("Teilen", systemImage: "square.and.arrow.up") }
                    }
                    Button("Ausgabe leeren", systemImage: "trash") { eintraege.removeAll() }
                    Button("Sperren", systemImage: "lock") { entsperrt = false }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    private func zeile(_ eintrag: Eintrag) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(Self.kurz(eintrag.cwd)) #").foregroundStyle(HubFarbe.rot)
                Text(eintrag.befehl).foregroundStyle(.primary).textSelection(.enabled)
                Spacer(minLength: 0)
                if !eintrag.fertig {
                    ProgressView().controlSize(.mini)
                } else if let code = eintrag.exit, code != 0 {
                    Text("\(code)").font(.caption2.monospacedDigit().weight(.bold))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(HubFarbe.rot.opacity(0.25), in: .capsule)
                        .foregroundStyle(HubFarbe.rot)
                }
                if eintrag.fertig {
                    Menu {
                        Button("Befehl kopieren", systemImage: "doc.on.doc") { kopiere(eintrag.befehl) }
                        if !eintrag.ausgabe.isEmpty {
                            Button("Ausgabe kopieren", systemImage: "doc.on.clipboard") { kopiere(eintrag.ausgabe) }
                            Button("Beides kopieren", systemImage: "doc.on.doc.fill") { kopiere(Self.abschrift([eintrag])) }
                        }
                        Button("Nochmal ausführen", systemImage: "arrow.clockwise") {
                            eingabe = eintrag.befehl
                            Task { await ausfuehren() }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 20)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Befehl \(eintrag.befehl)")
                }
            }
            .font(.footnote.monospaced().weight(.semibold))
            if !eintrag.ausgabe.isEmpty {
                // Lange drücken markiert ein Wort, die Griffe ziehen die Auswahl auf — wie in Notizen.
                MarkierbarerText(text: eintrag.ausgabe)
            }
        }
    }

    private func kopiere(_ text: String) {
        UIPasteboard.general.string = text
        hub.zeige("Kopiert.")
    }

    /// Wie im Terminal: Eingabezeile, darunter die Ausgabe.
    static func abschrift(_ eintraege: [Eintrag]) -> String {
        eintraege
            .map { "\(kurz($0.cwd)) # \($0.befehl)" + ($0.ausgabe.isEmpty ? "" : "\n\($0.ausgabe)") }
            .joined(separator: "\n\n")
    }

    private var eingabeLeiste: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(Self.schnell, id: \.1) { titel, befehl in
                    Button(titel) { eingabe = befehl; fokus = true }
                }
            } label: {
                Image(systemName: "bolt.fill").frame(width: 30, height: 30)
            }
            .accessibilityLabel("Häufige Befehle")
            Button { zurueckImVerlauf() } label: {
                Image(systemName: "chevron.up").frame(width: 30, height: 30)
            }
            .disabled(verlauf.isEmpty)
            .accessibilityLabel("Vorheriger Befehl")
            TextField("Befehl", text: $eingabe, axis: .vertical)
                .font(.footnote.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .lineLimit(1...4)
                .focused($fokus)
                .submitLabel(.send)
                .onSubmit { Task { await ausfuehren() } }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
            Button { Task { await ausfuehren() } } label: {
                if laeuft { ProgressView().frame(width: 30, height: 30) } else {
                    Image(systemName: "return").frame(width: 30, height: 30)
                }
            }
            .buttonStyle(.glassProminent)
            .tint(HubFarbe.rot)
            .disabled(laeuft || eingabe.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Ausführen")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    static func kurz(_ pfad: String) -> String {
        if pfad == "/root" { return "~" }
        if pfad.hasPrefix("/root/") { return "~" + pfad.dropFirst(5) }
        return pfad
    }

    private func zurueckImVerlauf() {
        guard !verlauf.isEmpty else { return }
        let stelle = max(0, (verlaufStelle ?? verlauf.count) - 1)
        verlaufStelle = stelle
        eingabe = verlauf[stelle]
        fokus = true
    }

    private func entsperren() async {
        if hub.demo {
            entsperrt = true
            return
        }
        let ok = await Entsperren.pruefe("Root-Konsole öffnen")
        entsperrt = ok
        abgelehnt = !ok
        if ok { fokus = true }
    }

    private func ausfuehren() async {
        let befehl = eingabe.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !befehl.isEmpty, !laeuft else { return }
        eingabe = ""
        verlaufStelle = nil
        if verlauf.last != befehl { verlauf.append(befehl) }
        if verlauf.count > 50 { verlauf.removeFirst(verlauf.count - 50) }
        if befehl == "clear" {
            eintraege.removeAll()
            return
        }
        let eintrag = Eintrag(cwd: cwd, befehl: befehl)
        eintraege.append(eintrag)
        if eintraege.count > 200 { eintraege.removeFirst(eintraege.count - 200) }
        laeuft = true
        defer { laeuft = false }
        do {
            let start = try await hub.senden("/api/host/console", body: ["command": befehl, "cwd": cwd, "timeout": frist],
                                             als: AuftragStart.self)
            guard let id = start.id else { throw HubFehler.unerwartet }
            let ende = Date().addingTimeInterval(TimeInterval(frist + 30))
            var pause = 300
            while Date() < ende {
                try await Task.sleep(for: .milliseconds(pause))
                pause = min(pause + 200, 1_500)
                let stand: KonsolenErgebnis
                do {
                    stand = try await hub.frisch("/api/host/console/\(id)")
                } catch HubFehler.offline {
                    // Kurz kein Empfang: Der Befehl läuft auf dem Server weiter.
                    continue
                } catch HubFehler.keineAntwort {
                    continue
                }
                guard stand.done else { continue }
                setze(eintrag.id) {
                    $0.ausgabe = (stand.output ?? "").trimmingCharacters(in: .newlines)
                    $0.exit = stand.exit
                    $0.dauer = stand.duration
                    $0.fertig = true
                }
                if let neu = stand.cwd, neu.hasPrefix("/") { cwd = neu }
                return
            }
            setze(eintrag.id) { $0.ausgabe = "Keine Antwort vom Server."; $0.fertig = true }
        } catch {
            setze(eintrag.id) { $0.ausgabe = error.localizedDescription; $0.exit = -1; $0.fertig = true }
        }
    }

    private func setze(_ id: UUID, _ aendern: (inout Eintrag) -> Void) {
        guard let stelle = eintraege.firstIndex(where: { $0.id == id }) else { return }
        aendern(&eintraege[stelle])
    }
}
