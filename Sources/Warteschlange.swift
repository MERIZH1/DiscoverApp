import SwiftUI

// Warteschlange als Bogen (23.12.2026, Wunsch Max: „auf dem PC sieht super aus mit so einer Schallplattenrundung“).
// Gleiche Form wie am PC (static/js/warteschlange.js): 4 Songs davor, der laufende, 4 danach als Ausschnitt eines
// Kreises; je weiter vom laufenden, desto weiter eingerückt, kleiner und durchsichtiger. Gedreht wird mit dem Finger,
// nach 6 s Ruhe dreht der Bogen zum laufenden Song zurück.

/// Ein Song im Bogen. `id` ist die URI plus wievielter mit dieser URI, darum gleitet eine Karte beim Songwechsel
/// auf ihren neuen Platz, statt neu zu erscheinen.
struct SchlangenEintrag: Identifiable, Equatable {
    enum Platz: Equatable {
        case vorher(Int)        // Platz in `queue`
        case jetzt
        case danach(Int)        // Platz in `upNext`
    }
    let id: String
    let track: Track
    let platz: Platz
    let eingereiht: Bool        // „Als Nächstes“ oder „Einreihen“
}

extension PlayerController {
    /// Ausschnitt rund um den laufenden Song: Bei Playlists mit Tausenden Songs wäre alles unnötig viel.
    /// Der Anfang springt nur alle 50 Songs, sonst fiele bei jedem Songwechsel oben eine Karte heraus.
    var schlange: [SchlangenEintrag] {
        guard !isRadio, let c = current else { return [] }
        var zahl: [String: Int] = [:]
        func eintrag(_ t: Track, _ p: SchlangenEintrag.Platz, _ eingereiht: Bool = false) -> SchlangenEintrag {
            let n = (zahl[t.id] ?? 0) + 1
            zahl[t.id] = n
            return SchlangenEintrag(id: "\(t.id)#\(n)", track: t, platz: p, eingereiht: eingereiht)
        }
        var l: [SchlangenEintrag] = []
        for i in max(0, index / 50 * 50 - 50)..<index { l.append(eintrag(queue[i], .vorher(i))) }
        l.append(eintrag(c, .jetzt))
        for (i, t) in manualQueue.enumerated() { l.append(eintrag(t, .danach(i), true)) }
        for (i, t) in queue.dropFirst(index + 1).prefix(400).enumerated() {
            l.append(eintrag(t, .danach(manualQueue.count + i)))
        }
        return l
    }
}

/// Maße des Bogens und die Lage einer Karte, dieselbe Rechnung wie `_qrMasse` und `_qrGeo` am PC.
struct BogenMass: Sendable {
    let hoehe: CGFloat, breite: CGFloat
    let abstand: CGFloat        // von Karte zu Karte in der Mitte
    private let radius: CGFloat
    var karte: CGFloat { abstand - 8 }

    init(hoehe: CGFloat, breite: CGFloat) {
        self.hoehe = hoehe
        self.breite = max(1, breite)
        abstand = min(78, max(58, (hoehe / 2 - 34) / Self.weg(4)))
        let rand = abstand * Self.weg(4), einzug = min(52, self.breite * 0.14)
        radius = (rand * rand + einzug * einzug) / (2 * einzug)
    }
    /// Nach außen etwas enger, wie auf einem Rad.
    private static func weg(_ k: CGFloat) -> CGFloat { k - 0.025 * k * k }

    func lage(_ k: CGFloat) -> (y: CGFloat, mass: CGFloat, deckkraft: Double) {
        let a = min(6, abs(k))
        let y = abstand * Self.weg(a)
        let x = radius - max(0, radius * radius - y * y).squareRoot()
        let mass = max(0.6, (breite - x) / breite)
        let stufen: [Double] = [1, 0.8, 0.64, 0.5, 0.38, 0, 0, 0]
        let i = Int(a), rest = Double(a) - Double(i)
        // Im halben Blatt ist weniger Platz: Was an den Rand stößt, ist weg, bevor es unter Titel und Knöpfe gerät
        let luft = hoehe / 2 - y - karte * mass / 2
        let rand = Double(min(1, max(0, luft / 20)))
        return (k < 0 ? -y : y, mass, (stufen[i] + (stufen[i + 1] - stufen[i]) * rest) * rand)
    }
}

/// Der Bogen selbst. `offen` fächert ihn aus der Mitte auf, sobald die Seite zu sehen ist.
private struct SchlangenBogen: View {
    let eintraege: [SchlangenEintrag]
    let jetzt: String
    let offen: Bool
    @EnvironmentObject private var player: PlayerController
    @State private var stelle = ScrollPosition(idType: String.self)
    @State private var steht = false            // laufender Song liegt in der Mitte, vorher ist der Bogen unsichtbar
    @State private var amFinger = false
    @State private var zurueck: Task<Void, Never>?
    @State private var messung = Messung()
    private static let rand: CGFloat = 16
    @State private var legen: Task<Void, Never>?
    /// Abstand jeder Karte zur Mitte. Eigenes Objekt: Beim Drehen soll sich nichts neu zeichnen.
    private final class Messung { var versatz: [String: CGFloat] = [:] }

    var body: some View {
        ScrollViewReader { leser in bogen(leser) }
    }

    private func bogen(_ leser: ScrollViewProxy) -> some View {
        GeometryReader { geo in
            let mass = BogenMass(hoehe: geo.size.height, breite: geo.size.width - 2 * Self.rand)
            let auf: CGFloat = offen && steht ? 1 : 0
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(eintraege) { e in
                        SchlangenKarte(eintrag: e, hoehe: mass.karte)
                            .frame(height: mass.abstand)
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("bogen")).midY - mass.hoehe / 2 } action: { v in
                                messung.versatz[e.id] = v
                            }
                            .visualEffect { inhalt, proxy in
                                let y = proxy.frame(in: .named("bogen")).midY - mass.hoehe / 2
                                let l = mass.lage(y / mass.abstand)
                                // Zugeklappt liegt nur der laufende Song da, die anderen kommen darunter hervor
                                let da: CGFloat = abs(y) < mass.abstand / 2 ? 1 : auf
                                return inhalt
                                    .scaleEffect(1 + (l.mass - 1) * auf, anchor: .trailing)
                                    .offset(y: l.y * auf - y)
                                    .opacity(l.deckkraft * Double(da))
                            }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Self.rand)
            }
            .contentMargins(.vertical, max(0, (geo.size.height - mass.abstand) / 2), for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition($stelle, anchor: .center)
            .scrollEdgeEffectHidden(true, for: .all)
            .onScrollPhaseChange { _, phase in
                amFinger = phase == .tracking || phase == .interacting || phase == .decelerating
                zurueck?.cancel()
                if phase == .idle { spaeterZurueck() }
            }
            .onChange(of: geo.size.height) { _, _ in hinstellen(leser) }      // halbes Blatt groß gezogen
        }
        .coordinateSpace(.named("bogen"))
        .opacity(steht ? 1 : 0)
        .onAppear { hinstellen(leser) }
        .sensoryFeedback(.selection, trigger: stelle.viewID(type: String.self)) { _, _ in amFinger }
        .onChange(of: jetzt) { _, _ in
            legen?.cancel(); zurueck?.cancel()          // beide kennen noch den alten Song
            zeigen()
            drehen()
        }
        .onChange(of: offen) { _, an in if an { hinstellen(leser) } }
        .onDisappear { zurueck?.cancel(); legen?.cancel() }
    }

    /// Laufenden Song in die Mitte legen, bevor der Bogen zu sehen ist. Beim ersten Layout legt iOS die Stelle nicht
    /// zuverlässig fest (23.12.2026: Karten lagen zu tief oder Song 1 in der Mitte), darum nachmessen und richten,
    /// höchstens 6-mal in 2 s. Fasst jemand den Bogen an, ist Schluss.
    private func hinstellen(_ leser: ScrollViewProxy) {
        legen?.cancel()
        legen = Task {
            for (n, pause) in [40, 120, 180, 300, 500, 800].enumerated() {
                try? await Task.sleep(for: .milliseconds(pause))
                if Task.isCancelled || amFinger { break }
                let passt = messung.versatz[jetzt].map { abs($0) < 4 } ?? false
                if passt || n == 3 { zeigen() }
                if passt { continue }
                withAnimation(.linear(duration: 0.06)) {
                    if n % 2 == 0 { stelle.scrollTo(id: jetzt, anchor: .center) } else { leser.scrollTo(jetzt, anchor: .center) }
                }
            }
            if !Task.isCancelled { zeigen() }
        }
    }
    private func zeigen() {
        if !steht { withAnimation(.spring(duration: 0.62, bounce: 0.2)) { steht = true } }
    }
    private func drehen() {
        withAnimation(Motion.spring) { stelle.scrollTo(id: jetzt, anchor: .center) }
    }
    /// Einmal nach 6 s Ruhe; steht der laufende Song schon in der Mitte, passiert nichts.
    private func spaeterZurueck() {
        zurueck = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, stelle.viewID(type: String.self) != jetzt else { return }
            drehen()
        }
    }
}

private struct SchlangenKarte: View {
    let eintrag: SchlangenEintrag
    let hoehe: CGFloat
    @EnvironmentObject private var player: PlayerController
    private var laeuft: Bool { eintrag.platz == .jetzt }
    private var kommt: Bool { if case .danach = eintrag.platz { true } else { false } }
    private var form: RoundedRectangle { RoundedRectangle(cornerRadius: Ecke.gross, style: .continuous) }

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: eintrag.track.image, size: hoehe - 16, corner: Ecke.mittel)
            VStack(alignment: .leading, spacing: 2) {
                Text(eintrag.track.name).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(laeuft ? Theme.accent : Theme.text).lineLimit(1)
                Text(eintrag.track.artist).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if eintrag.eingereiht {
                Button(action: weg) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                        .frame(width: 36, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Aus Warteschlange entfernen")
            }
        }
        .padding(.leading, 8).padding(.trailing, eintrag.eingereiht ? 4 : 14)
        .frame(height: hoehe)
        // Kein echtes Glas: Der Hintergrund ist schon weichgezeichnet, und Glas auf Glas meidet auch Apple
        .background {
            form.fill(LinearGradient(colors: [.white.opacity(laeuft ? 0.22 : 0.13), .white.opacity(laeuft ? 0.12 : 0.07)],
                                     startPoint: .top, endPoint: .bottom))
            form.strokeBorder(LinearGradient(colors: [.white.opacity(laeuft ? 0.34 : 0.22), .white.opacity(0.08)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .contentShape(form)
        .contentShape(.contextMenuPreview, form)
        .onTapGesture(perform: spielen)
        .trackContextMenu(eintrag.track, ausSchlange: kommt ? { weg() } : nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(laeuft ? "schlange.jetzt" : "schlange.karte")
    }

    private func spielen() {
        switch eintrag.platz {
        case .vorher(let i): player.playAt(i)
        case .danach(let i): player.playUpNext(i)
        case .jetzt: return
        }
        Haptics.tap()
    }
    private func weg() {
        guard case .danach(let i) = eintrag.platz else { return }
        withAnimation(Motion.spring) { player.removeUpNext(at: i) }
        Haptics.tap()
    }
}

/// „Reihenfolge ändern“: die kommenden Songs als Liste mit den Griffen von iOS.
private struct SchlangenListe: View {
    @EnvironmentObject private var player: PlayerController
    private var zeilen: [(id: String, track: Track)] {
        var zahl: [String: Int] = [:]
        return player.upNext.map { t in
            let n = (zahl[t.id] ?? 0) + 1
            zahl[t.id] = n
            return ("\(t.id)#\(n)", t)
        }
    }
    var body: some View {
        List {
            ForEach(zeilen, id: \.id) { z in
                HStack(spacing: 12) {
                    Artwork(url: z.track.image, size: 44, corner: Ecke.klein)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(z.track.name).font(.system(size: 16)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(z.track.artist).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                }
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .combine)
            }
            .onMove { von, nach in player.moveUpNext(from: von, to: nach); Haptics.tap(.medium) }
            .onDelete { weg in for i in weg.sorted(by: >) { player.removeUpNext(at: i) } }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
    }
}

/// Bogen oder Liste zum Sortieren; Kopf und Knöpfe stellt die Seite, in der er steht.
private struct SchlangenInhalt: View {
    @EnvironmentObject private var player: PlayerController
    let sortieren: Bool
    let offen: Bool
    var body: some View {
        let l = player.schlange
        if sortieren {
            SchlangenListe()
        } else if let j = l.first(where: { $0.platz == .jetzt }) {
            SchlangenBogen(eintraege: l, jetzt: j.id, offen: offen)
        } else {
            Text("Nichts in der Warteschlange").font(.system(size: 15)).foregroundStyle(Theme.sub)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Seite neben dem großen Player. Der Kopf sitzt genau wie der des Players: Knopf links, Titel, Gruppe rechts.
struct QueuePage: View {
    @EnvironmentObject var player: PlayerController
    @Binding var page: Int
    @State private var sortieren = false
    @State private var offen = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Text("Warteschlange").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                HStack {
                    Button { withAnimation { page = 0 } } label: {
                        Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
                            .glasKreis()
                    }
                    .accessibilityLabel("Zurück zum Player").accessibilityIdentifier("schlange.zurueck")
                    Spacer()
                    if sortieren {
                        Button { withAnimation(Motion.quick) { sortieren = false } } label: {
                            Text("Fertig").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                                .padding(.horizontal, 14).frame(height: 40).glasKnopf(Capsule())
                        }.accessibilityIdentifier("schlange.fertig")
                    } else if !player.upNext.isEmpty {
                        HStack(spacing: 0) {
                            Button { withAnimation(Motion.quick) { sortieren = true } } label: {
                                Image(systemName: "arrow.up.arrow.down").font(.system(size: 15, weight: .semibold))
                                    .frame(width: 38, height: 40).contentShape(Rectangle())
                            }.accessibilityLabel("Reihenfolge ändern").accessibilityIdentifier("schlange.sortieren")
                            Button { leeren() } label: {
                                Text("Leeren").font(.system(size: 15, weight: .semibold))
                                    .padding(.trailing, 9).frame(height: 40).contentShape(Rectangle())
                            }.accessibilityIdentifier("schlange.leeren")
                        }
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 5)
                        .glasKnopf(Capsule())
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 24)
            SchlangenInhalt(sortieren: sortieren, offen: offen)
        }
        .onAppear { offen = page == 1 }
        .onChange(of: page) { _, p in
            if p == 1 { withAnimation(.spring(duration: 0.62, bounce: 0.2)) { offen = true } }
            else { offen = false; sortieren = false }
        }
        .onChange(of: player.upNext.isEmpty) { _, leer in if leer { sortieren = false } }
    }
    private func leeren() {
        withAnimation(Motion.spring) { player.clearUpNext() }
        Haptics.tap()
    }
}

/// Lange auf den Mini-Player drücken: dieselbe Warteschlange als Blatt, Titel und Knöpfe in der Titelleiste von iOS.
struct MiniQueueSheet: View {
    @EnvironmentObject var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @State private var sortieren = false
    @State private var offen = false
    var body: some View {
        NavigationStack {
            SchlangenInhalt(sortieren: sortieren, offen: offen)
                .navigationTitle("Warteschlange").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if sortieren {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Fertig") { withAnimation(Motion.quick) { sortieren = false } }
                        }
                    } else {
                        if !player.upNext.isEmpty {
                            ToolbarItemGroup(placement: .topBarLeading) {
                                Button("Reihenfolge ändern", systemImage: "arrow.up.arrow.down") {
                                    withAnimation(Motion.quick) { sortieren = true }
                                }
                                Button("Leeren", systemImage: "text.badge.xmark") {
                                    withAnimation(Motion.spring) { player.clearUpNext() }; Haptics.tap()
                                }
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.scrolls)      // im halben Blatt dreht der Finger den Bogen
        .presentationBackground { CoverHintergrund(url: player.displayImage) }
        .onAppear { withAnimation(.spring(duration: 0.62, bounce: 0.2).delay(0.12)) { offen = true } }
        .onChange(of: player.upNext.isEmpty) { _, leer in if leer { sortieren = false } }
    }
}
