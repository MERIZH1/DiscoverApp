import os
import SwiftUI

// MARK: - Farben

enum HubFarbe {
    static let grund = Color(red: 0.024, green: 0.027, blue: 0.043)
    static let akzent = Color(red: 0.49, green: 0.61, blue: 1.0)
    static let gruen = Color(red: 0.24, green: 0.86, blue: 0.52)
    static let bernstein = Color(red: 1.0, green: 0.72, blue: 0.30)
    static let rot = Color(red: 1.0, green: 0.37, blue: 0.42)
    static let tuerkis = Color(red: 0.25, green: 0.86, blue: 0.78)
    static let violett = Color(red: 0.71, green: 0.55, blue: 1.0)

    static func ton(_ wert: String?) -> Color {
        switch wert ?? "" {
        case "success", "ok", "available", "running": gruen
        case "warning", "attention", "pending": bernstein
        case "danger", "critical", "error", "failed": rot
        case "active", "info", "downloading": akzent
        default: .secondary
        }
    }

    /// Ampel für Auslastungen: ruhig bis 70 %, Warnung ab 85 %.
    static func last(_ prozent: Double) -> Color {
        prozent >= 85 ? rot : prozent >= 70 ? bernstein : akzent
    }
}

// MARK: - Hintergrund

/// Dunkler Grund mit drei weichen Farbfeldern — dasselbe Bild wie im Web.
/// Glas braucht etwas, das durchscheint; auf reinem Schwarz wäre es grau.
struct HubHintergrund: View {
    var body: some View {
        ZStack {
            HubFarbe.grund
            RadialGradient(colors: [Color(red: 0.32, green: 0.46, blue: 1.0).opacity(0.42), .clear],
                           center: UnitPoint(x: 0.0, y: -0.05), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Color(red: 0.66, green: 0.41, blue: 1.0).opacity(0.28), .clear],
                           center: UnitPoint(x: 1.05, y: 0.25), startRadius: 0, endRadius: 460)
            RadialGradient(colors: [Color(red: 0.14, green: 0.77, blue: 0.73).opacity(0.20), .clear],
                           center: UnitPoint(x: 0.35, y: 1.1), startRadius: 0, endRadius: 520)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Inhalt auf dem gemeinsamen Farbgrund, Listen ohne eigene Fläche.
    func hubGrund() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(HubHintergrund())
            // Weich ausgeblendet schimmert der Inhalt durch Titel und Umschaltleiste.
            .scrollEdgeEffectStyle(.hard, for: .top)
            .scrollDismissesKeyboard(.interactively)
    }

    /// Rückfrage mitten auf dem Schirm, „Abbrechen“ ist immer dabei. `confirmationDialog`
    /// hängt sich seit iOS 26 als Sprechblase an die Liste und zeigt dann auf irgendetwas.
    func rueckfrage<Knoepfe: View, Nachricht: View>(
        _ titel: String, isPresented: Binding<Bool>,
        @ViewBuilder actions: () -> Knoepfe, @ViewBuilder message: () -> Nachricht
    ) -> some View {
        alert(titel, isPresented: isPresented) {
            actions()
            Button("Abbrechen", role: .cancel) {}
        } message: {
            message()
        }
    }

    func rueckfrage<Knoepfe: View>(
        _ titel: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> Knoepfe
    ) -> some View {
        rueckfrage(titel, isPresented: isPresented, actions: actions) { EmptyView() }
    }

    func rueckfrage<Wert, Knoepfe: View, Nachricht: View>(
        _ titel: String, isPresented: Binding<Bool>, presenting wert: Wert?,
        @ViewBuilder actions: @escaping (Wert) -> Knoepfe, @ViewBuilder message: @escaping (Wert) -> Nachricht
    ) -> some View {
        alert(titel, isPresented: isPresented, presenting: wert) { wert in
            actions(wert)
            Button("Abbrechen", role: .cancel) {}
        } message: { wert in
            message(wert)
        }
    }

    /// Zifferntastaturen haben keine Eingabetaste.
    func tastaturFertig() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Fertig") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }

    /// Ein Blatt verdeckt die Meldungen der App darunter, deshalb zeigt es sie selbst.
    func mitHinweisen() -> some View {
        overlay { HinweisLeiste(unten: 28, haptik: false) }
    }

    /// Unterseite mit kleinem Titel: ohne die große Lücke darunter.
    func kleinerTitel() -> some View {
        self
            .navigationBarTitleDisplayMode(.inline)
            .contentMargins(.top, 12, for: .scrollContent)
    }

    /// Steht der Name schon groß auf der Seite, erscheint er im Balken erst beim Rollen.
    func titelBeimRollen(_ titel: String) -> some View { modifier(TitelBeimRollen(titel: titel)) }

    /// Blendet aus, was unter die durchsichtige Titelleiste rollt. Sonst
    /// scheint es hinter dem eingeblendeten Titel durch.
    func verblasstUnterDerLeiste() -> some View {
        visualEffect { inhalt, geometrie in
            inhalt.opacity(min(1, max(0, (geometrie.frame(in: .global).minY - 110) / 40)))
        }
    }

    /// Karte aus Glas. Für hervorgehobene Inhalte — normale Listen bleiben
    /// schlicht, sonst verliert das Glas seine Wirkung.
    func glasKarte(radius: CGFloat = 24, tint: Color? = nil) -> some View {
        self
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(tint.map { Glass.regular.tint($0.opacity(0.18)) } ?? .regular, in: .rect(cornerRadius: radius))
    }

    /// Zeilenhintergrund für Listen auf dem Farbgrund.
    func glasZeile() -> some View {
        listRowBackground(ZeilenGrund())
    }
}

/// Beim Wischen rückt die Zeile zur Seite; dann bekommt sie runde Ecken,
/// statt mitten im Bild gerade abgeschnitten zu sein.
private struct ZeilenGrund: View {
    @State private var gewischt = false

    var body: some View {
        Color.white.opacity(0.07)
            .clipShape(.rect(cornerRadius: gewischt ? 24 : 0, style: .continuous))
            .background { WischMelder(gewischt: $gewischt) }
    }
}

/// SwiftUI verrät nicht, ob eine Listenzeile gerade weggewischt ist. Die Zelle darunter schon.
private struct WischMelder: UIViewRepresentable {
    @Binding var gewischt: Bool

    func makeUIView(context: Context) -> WischFuehler { WischFuehler() }

    func updateUIView(_ fuehler: WischFuehler, context: Context) {
        let ziel = $gewischt
        fuehler.melde = { neu in
            withAnimation(.snappy(duration: 0.2)) { ziel.wrappedValue = neu }
        }
    }
}

private final class WischFuehler: UIView {
    var melde: (@MainActor (Bool) -> Void)?
    private weak var zelle: UICollectionViewCell?
    private var beobachter: [NSKeyValueObservation] = []
    private var zuletzt = false
    private var nachpruefung: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("nicht vorgesehen") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        verbinde()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        verbinde()
    }

    private func verbinde() {
        guard window != nil else {
            beobachter = []
            zelle = nil
            setze(false)
            return
        }
        if let zelle, isDescendant(of: zelle) { return }
        beobachter = []
        var sicht = superview
        while let hier = sicht, !(hier is UICollectionViewCell) { sicht = hier.superview }
        guard let gefunden = sicht as? UICollectionViewCell else {
            zelle = nil
            WischProtokoll.notiere("keine Zelle gefunden")
            return
        }
        zelle = gefunden
        WischWache.an(gefunden).fuehler = self
        beobachter = [
            gefunden.layer.observe(\.position) { [weak self] _, _ in Task { @MainActor [weak self] in self?.pruefe("Lage") } },
            gefunden.layer.observe(\.transform) { [weak self] _, _ in Task { @MainActor [weak self] in self?.pruefe("Verschiebung") } },
        ]
        pruefe("Start")
    }

    func pruefe(_ anlass: String) {
        guard let zelle else { return setze(false) }
        let neu = zelle.configurationState.isSwiped || istVerschoben(zelle)
        if neu != zuletzt {
            WischProtokoll.notiere("\(anlass): isSwiped \(zelle.configurationState.isSwiped), verschoben \(istVerschoben(zelle))")
        }
        setze(neu)
        // Das Zurückgleiten meldet nicht jede Zelle; solange sie offen steht, ab und zu nachsehen.
        guard neu, nachpruefung == nil else { return }
        nachpruefung = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            self?.nachpruefung = nil
            self?.pruefe("Nachsehen")
        }
    }

    /// Nur wo links und rechts gleich viel Rand ist, steht eine ruhende Zeile genau mittig.
    private func istVerschoben(_ zelle: UICollectionViewCell) -> Bool {
        var sicht = zelle.superview
        while let hier = sicht, !(hier is UICollectionView) { sicht = hier.superview }
        guard let liste = sicht, liste.safeAreaInsets.left == liste.safeAreaInsets.right else { return false }
        return abs(zelle.convert(zelle.bounds, to: liste).midX - liste.bounds.midX) > 12
    }

    private func setze(_ neu: Bool) {
        guard neu != zuletzt else { return }
        zuletzt = neu
        // Erst nach dem laufenden Aufbau melden, sonst ändert sich der Zustand mitten darin.
        Task { [weak self] in self?.melde?(neu) }
    }
}

/// Hängt sich einmal je Zelle an deren Zustandswechsel. Zellen werden wiederverwendet, der Fühler wechselt.
@MainActor
private final class WischWache {
    private static let alle = NSMapTable<UICollectionViewCell, WischWache>.weakToStrongObjects()
    weak var fuehler: WischFuehler?

    static func an(_ zelle: UICollectionViewCell) -> WischWache {
        if let schonDa = alle.object(forKey: zelle) { return schonDa }
        let wache = WischWache()
        let vorher = zelle.configurationUpdateHandler
        zelle.configurationUpdateHandler = { zelle, zustand in
            vorher?(zelle, zustand)
            wache.fuehler?.pruefe("Zustand")
        }
        alle.setObject(wache, forKey: zelle)
        return wache
    }
}

/// Nur für den Prüflauf im Simulator.
private enum WischProtokoll {
    static func notiere(_ text: String) {
        #if DEBUG
        Logger(subsystem: "com.gallien.hub", category: "wischen").notice("\(text, privacy: .public)")
        #endif
    }
}

private struct TitelBeimRollen: ViewModifier {
    let titel: String
    @State private var sichtbar = false

    func body(content: Content) -> some View {
        content
            .navigationTitle(titel)
            .kleinerTitel()
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(titel).font(.headline).lineLimit(1)
                        .opacity(sichtbar ? 1 : 0)
                        .accessibilityHidden(!sichtbar)
                }
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 130 } action: { _, neu in
                withAnimation(.easeOut(duration: 0.2)) { sichtbar = neu }
            }
    }
}

// MARK: - Symbole

enum HubSymbol {
    /// Übersetzt die Icon-Namen des Servers in SF Symbols.
    static func fuer(_ name: String?) -> String {
        switch name ?? "" {
        case "home": "house.fill"
        case "grid", "hub": "square.grid.2x2.fill"
        case "activity": "waveform.path.ecg"
        case "search": "magnifyingglass"
        case "download": "arrow.down.circle.fill"
        case "server": "server.rack"
        case "cpu": "cpu"
        case "memory": "memorychip"
        case "harddrive": "internaldrive.fill"
        case "star": "star.fill"
        case "box": "shippingbox.fill"
        case "play": "play.rectangle.fill"
        case "sparkles": "sparkles"
        case "music": "music.note"
        case "tv": "tv.fill"
        case "film": "film.fill"
        case "captions": "captions.bubble.fill"
        case "file": "doc.text.fill"
        case "cloud": "cloud.fill"
        case "folder": "folder.fill"
        case "layout": "rectangle.3.group.fill"
        case "eye": "eye.fill"
        case "bell": "bell.fill"
        case "network": "point.3.connected.trianglepath.dotted"
        case "radio": "antenna.radiowaves.left.and.right"
        case "chart": "chart.bar.fill"
        case "shield": "checkmark.shield.fill"
        case "terminal": "terminal.fill"
        case "lock": "lock.fill"
        case "key": "key.fill"
        case "database": "cylinder.split.1x2.fill"
        case "phone": "iphone"
        default: "shippingbox.fill"
        }
    }

    static let farben: [Color] = [HubFarbe.akzent, HubFarbe.tuerkis, HubFarbe.gruen, HubFarbe.bernstein, HubFarbe.violett,
                                  Color(red: 1.0, green: 0.53, blue: 0.75)]

    /// Gleiche Farbe für denselben Dienst auf jedem Gerät.
    static func farbe(fuer schluessel: String) -> Color {
        let summe = schluessel.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return farben[summe % farben.count]
    }
}

/// App-Symbol eines Dienstes: farbige, abgerundete Kachel wie auf dem Homescreen.
struct DienstSymbol: View {
    let icon: String?
    let schluessel: String
    var groesse: CGFloat = 44

    var body: some View {
        let farbe = HubSymbol.farbe(fuer: schluessel)
        Image(systemName: HubSymbol.fuer(icon))
            .font(.system(size: groesse * 0.44, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: groesse, height: groesse)
            .background(
                LinearGradient(colors: [farbe, farbe.opacity(0.62)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: .rect(cornerRadius: groesse * 0.26)
            )
            .overlay(RoundedRectangle(cornerRadius: groesse * 0.26).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
    }
}

/// Zustandspunkt mit sanftem Leuchten.
struct ZustandsPunkt: View {
    let farbe: Color
    var body: some View {
        Circle()
            .fill(farbe)
            .frame(width: 8, height: 8)
            .shadow(color: farbe.opacity(0.8), radius: 4)
            .accessibilityHidden(true)
    }
}

/// Das Gallien-Zeichen (Sechseck mit Gipfel) als echte Form, gestochen scharf in jeder Größe.
struct GallienZeichen: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 520
        let dx = rect.midX - 512 * s
        let dy = rect.midY - 504 * s
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s + dx, y: y * s + dy) }
        var pfad = Path()
        // Gipfel
        pfad.move(to: p(374, 618))
        pfad.addLine(to: p(512, 378))
        pfad.addLine(to: p(650, 618))
        pfad.addLine(to: p(554, 618))
        pfad.addLine(to: p(512, 544))
        pfad.addLine(to: p(470, 618))
        pfad.closeSubpath()
        return pfad
    }
}

struct GallienSechseck: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 520
        let dx = rect.midX - 512 * s
        let dy = rect.midY - 504 * s
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s + dx, y: y * s + dy) }
        var pfad = Path()
        pfad.move(to: p(512, 246))
        pfad.addLine(to: p(736, 374))
        pfad.addLine(to: p(736, 634))
        pfad.addLine(to: p(512, 762))
        pfad.addLine(to: p(288, 634))
        pfad.addLine(to: p(288, 374))
        pfad.closeSubpath()
        return pfad
    }
}

struct GallienLogo: View {
    var groesse: CGFloat = 96
    var body: some View {
        ZStack {
            GallienSechseck().stroke(.white, style: StrokeStyle(lineWidth: groesse * 0.075, lineJoin: .round))
            GallienZeichen().fill(.white)
        }
        .frame(width: groesse * 0.62, height: groesse * 0.62)
        .frame(width: groesse, height: groesse)
        .glassEffect(.regular, in: .rect(cornerRadius: groesse * 0.27))
    }
}

// MARK: - Formatierung

enum Format {
    /// „1 Folge“, „3 Folgen“.
    static func anzahl(_ wert: Int, _ eins: String, _ viele: String) -> String {
        "\(wert) \(wert == 1 ? eins : viele)"
    }

    static func bytes(_ wert: Int64?) -> String {
        guard let wert else { return "–" }
        return ByteCountFormatter.string(fromByteCount: wert, countStyle: .binary)
    }

    /// SABnzbd schickt fertige Texte mit Dezimalpunkt: „38.4 M“ → „38,4 M“.
    static func deutsch(_ text: String?) -> String {
        guard let text, !text.isEmpty else { return "–" }
        return text.replacing(/(\d)\.(\d)/) { "\($0.output.1),\($0.output.2)" }
    }

    /// Tempo von SABnzbd: „38.4 M“ → „38,4 MB/s“, „0“ → „0 B/s“.
    static func tempo(_ text: String?) -> String {
        guard let roh = text?.trimmingCharacters(in: .whitespaces), !roh.isEmpty else { return "–" }
        return deutsch(roh) + (roh.last?.isLetter == true ? "B/s" : " B/s")
    }

    /// Docker schreibt „6.2GB (33%)“ → „6,2 GB (33 %)“.
    static func dockerGroesse(_ text: String) -> String {
        deutsch(text)
            .replacing(/(\d)([kKMGT]?B)/) { "\($0.output.1) \($0.output.2)" }
            .replacing(/(\d)%/) { "\($0.output.1) %" }
    }

    /// „Up 3 days (healthy)“ → „seit 3 Tagen“, „Exited (1) 2 hours ago“ → „vor 2 Stunden · Fehlercode 1“.
    static func dockerStatus(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        let einheiten = ["second": ("Sekunde", "Sekunden"), "minute": ("Minute", "Minuten"), "hour": ("Stunde", "Stunden"), "day": ("Tag", "Tagen"),
                         "week": ("Woche", "Wochen"), "month": ("Monat", "Monaten"), "year": ("Jahr", "Jahren")]
        func zeitraum(_ rest: String) -> String? {
            if rest.hasPrefix("Less than a second") { return "wenigen Sekunden" }
            if rest.hasPrefix("About a minute") { return "einer Minute" }
            if rest.hasPrefix("About an hour") { return "einer Stunde" }
            guard let treffer = rest.firstMatch(of: /^(?:About )?(\d+) (second|minute|hour|day|week|month|year)s?/),
                  let name = einheiten[String(treffer.output.2)] else { return nil }
            return "\(treffer.output.1) \(treffer.output.1 == "1" ? name.0 : name.1)"
        }
        if text.hasPrefix("Up "), let dauer = zeitraum(String(text.dropFirst(3))) { return "seit \(dauer)" }
        if let treffer = text.firstMatch(of: /^(?:Exited|Restarting) \((\d+)\) (.+)$/), let dauer = zeitraum(String(treffer.output.2)) {
            return "vor \(dauer)" + (treffer.output.1 == "0" ? "" : " · Fehlercode \(treffer.output.1)")
        }
        return ["Created", "Dead"].contains(text) ? nil : text
    }

    static func rate(_ wert: Double?) -> String {
        guard let wert else { return "–" }
        return ByteCountFormatter.string(fromByteCount: Int64(wert), countStyle: .binary) + "/s"
    }

    static func prozent(_ wert: Double?) -> String {
        guard let wert else { return "–" }
        // 9,96 würde sonst zu „10,0 %“.
        return wert.formatted(.number.precision(.fractionLength(wert < 9.95 ? 1 : 0))) + " %"
    }

    /// `nachSeit`: „seit 3 Tagen“ statt „3 Tage“.
    static func laufzeit(_ sekunden: Double?, nachSeit: Bool = false) -> String {
        guard let sekunden, sekunden > 0 else { return "–" }
        let tage = Int(sekunden) / 86_400
        let stunden = (Int(sekunden) % 86_400) / 3_600
        if tage > 0 { return "\(anzahl(tage, "Tag", nachSeit ? "Tagen" : "Tage")), \(stunden) Std." }
        let minuten = (Int(sekunden) % 3_600) / 60
        return stunden > 0 ? "\(stunden) Std., \(minuten) Min." : "\(minuten) Min."
    }

    static func vor(_ zeitstempel: Int?) -> String {
        guard let zeitstempel, zeitstempel > 0 else { return "–" }
        let datum = Date(timeIntervalSince1970: TimeInterval(zeitstempel))
        return datum.formatted(.relative(presentation: .named, unitsStyle: .wide))
    }

    static func alter(stunden: Double?) -> String {
        guard let stunden else { return "–" }
        if stunden < 1 { return "unter 1 Std." }
        if stunden < 48 { return "\(Int(stunden)) Std." }
        return "\(Int(stunden / 24)) Tage"
    }
}

// MARK: - Knöpfe für Serveraktionen

/// Knopf für Serveraktionen: zeigt einen Ladekreis, solange die Aktion
/// läuft, und lässt sich währenddessen nicht noch einmal auslösen.
struct ArbeitsKnopf<Inhalt: View>: View {
    enum Stil { case daneben, anstelle }

    private let role: ButtonRole?
    private let stil: Stil
    private let aktion: () async -> Void
    private let inhalt: Inhalt
    @State private var laeuft = false

    init(role: ButtonRole? = nil, stil: Stil = .daneben, aktion: @escaping () async -> Void, @ViewBuilder label: () -> Inhalt) {
        self.role = role
        self.stil = stil
        self.aktion = aktion
        self.inhalt = label()
    }

    var body: some View {
        Button(role: role) {
            guard !laeuft else { return }
            laeuft = true
            Task {
                await aktion()
                laeuft = false
            }
        } label: {
            switch stil {
            case .daneben:
                HStack(spacing: 8) {
                    inhalt.opacity(laeuft ? 0.45 : 1)
                    if laeuft { ProgressView().controlSize(.small) }
                }
            case .anstelle:
                inhalt
                    .opacity(laeuft ? 0 : 1)
                    .overlay { if laeuft { ProgressView().controlSize(.small) } }
            }
        }
        .disabled(laeuft)
        .animation(.snappy, value: laeuft)
        .sensoryFeedback(.impact(weight: .light), trigger: laeuft) { _, neu in neu }
    }
}

extension ArbeitsKnopf where Inhalt == Text {
    init(_ titel: String, role: ButtonRole? = nil, stil: Stil = .daneben, aktion: @escaping () async -> Void) {
        self.init(role: role, stil: stil, aktion: aktion) { Text(titel) }
    }
}

/// Laufende Arbeit an einem Dienst oder Update: Ladekreis und kurzer Text.
struct ArbeitsZeile: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .contentTransition(.opacity)
        }
    }
}

/// Kacheln und Plakate geben unter dem Finger leicht nach.
struct DruckStil: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Flaeche(configuration: configuration) }

    private struct Flaeche: View {
        @Environment(\.accessibilityReduceMotion) private var wenigBewegung
        let configuration: ButtonStyleConfiguration

        var body: some View {
            configuration.label
                .contentShape(.rect)
                .scaleEffect(configuration.isPressed && !wenigBewegung ? 0.97 : 1)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .animation(.snappy(duration: 0.2), value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == DruckStil {
    static var druck: DruckStil { DruckStil() }
}

// MARK: - Startbild

/// Beim App-Start: Das Sechseck zeichnet sich, der Gipfel steigt auf,
/// dahinter atmet ein Lichtschein — bis die App darunter bereit ist.
struct StartBild: View {
    @Environment(\.accessibilityReduceMotion) private var wenigBewegung
    @State private var sichtbar = false
    @State private var gezeichnet: CGFloat = 0
    @State private var gipfel = false
    @State private var atmet = false

    var body: some View {
        ZStack {
            HubHintergrund()
            Circle()
                .fill(RadialGradient(colors: [HubFarbe.akzent.opacity(0.5), HubFarbe.violett.opacity(0.18), .clear],
                                     center: .center, startRadius: 0, endRadius: 170))
                .frame(width: 340, height: 340)
                .scaleEffect(atmet ? 1.15 : 0.85)
                .opacity(sichtbar ? 1 : 0)
                .blur(radius: 24)
            VStack(spacing: 20) {
                ZStack {
                    GallienSechseck()
                        .trim(from: 0, to: gezeichnet)
                        .stroke(.white, style: StrokeStyle(lineWidth: 7.2, lineCap: .round, lineJoin: .round))
                    GallienZeichen()
                        .fill(.white)
                        .scaleEffect(gipfel ? 1 : 0.3, anchor: .bottom)
                        .opacity(gipfel ? 1 : 0)
                }
                .frame(width: 60, height: 60)
                .frame(width: 96, height: 96)
                .glassEffect(.regular, in: .rect(cornerRadius: 26))
                .scaleEffect(sichtbar ? 1 : 0.7)
                .opacity(sichtbar ? 1 : 0)
                Text("Gallien Hub")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .opacity(gipfel ? 1 : 0)
                    .offset(y: gipfel ? 0 : 10)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Gallien Hub startet")
        .task {
            guard !wenigBewegung else {
                sichtbar = true; gezeichnet = 1; gipfel = true
                return
            }
            withAnimation(.spring(duration: 0.5, bounce: 0.3)) { sichtbar = true }
            withAnimation(.easeInOut(duration: 0.65).delay(0.1)) { gezeichnet = 1 }
            withAnimation(.spring(duration: 0.45, bounce: 0.4).delay(0.5)) { gipfel = true }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true).delay(0.4)) { atmet = true }
        }
    }
}

// MARK: - Neustart

/// Solange der Server neu startet: kreisender Pfeil, Phase und Uhr.
struct NeustartAnzeige: View {
    @Environment(HubStore.self) private var hub
    let seit: Date

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.4))
                .ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(HubFarbe.akzent)
                    .symbolEffect(.rotate, options: .repeat(.continuous))
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
                Text("Server startet neu")
                    .font(.title3.weight(.bold))
                Text(hub.neustartPhase == .herunter ? "Fährt herunter …" : "Fährt wieder hoch …")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                TimelineView(.periodic(from: seit, by: 1)) { kontext in
                    let s = max(0, Int(kontext.date.timeIntervalSince(seit)))
                    Text(String(format: "%d:%02d", s / 60, s % 60))
                        .font(.largeTitle.weight(.semibold).monospacedDigit())
                        .contentTransition(.numericText())
                }
                Text("Meist ein bis zwei Minuten. Die App meldet sich, sobald er wieder da ist.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Ausblenden") { hub.neustartVerdeckt = true }
                    .buttonStyle(.glass)
                    .padding(.top, 6)
            }
            .padding(28)
            .frame(maxWidth: 330)
            .glassEffect(.regular, in: .rect(cornerRadius: 30))
            .padding(24)
        }
    }
}

// MARK: - Rückmeldung

/// Glaspille am unteren Rand, verschwindet nach ein paar Sekunden.
struct HinweisLeiste: View {
    @Environment(HubStore.self) private var hub
    var unten: CGFloat = 96
    var haptik = true

    var body: some View {
        let gefuehl: SensoryFeedback? = haptik ? hub.hinweis.map { $0.fehler ? SensoryFeedback.error : SensoryFeedback.success } : nil
        VStack {
            Spacer()
            if let hinweis = hub.hinweis {
                Label(hinweis.text, systemImage: hinweis.fehler ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(hinweis.fehler ? HubFarbe.rot : .primary)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal, 24)
                    .padding(.bottom, unten)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: hinweis.id) {
                        // Im Vorführmodus länger, damit die Tests sie in Ruhe finden.
                        try? await Task.sleep(for: .seconds(hub.demo ? 9 : hinweis.fehler ? 5 : 3))
                        guard !Task.isCancelled else { return }
                        withAnimation(.snappy) { if hub.hinweis?.id == hinweis.id { hub.hinweis = nil } }
                    }
                    .onTapGesture { withAnimation(.snappy) { hub.hinweis = nil } }
                    .gesture(DragGesture(minimumDistance: 8).onEnded { zug in
                        if zug.translation.height > 0 { withAnimation(.snappy) { hub.hinweis = nil } }
                    })
            }
        }
        .allowsHitTesting(hub.hinweis != nil)
        // An der Pille selbst käme das Gefühl nie: Beim Erscheinen gibt es noch keinen Wechsel.
        .sensoryFeedback(trigger: hub.hinweis?.id) { _, neu in neu == nil ? nil : gefuehl }
    }
}

/// Einheitlicher Leerzustand.
struct LeerHinweis: View {
    let titel: String
    let symbol: String
    var text: String? = nil

    var body: some View {
        ContentUnavailableView {
            Label(titel, systemImage: symbol)
        } description: {
            if let text { Text(text) }
        }
    }
}

/// Platzhalter, solange nichts da ist: Entweder lädt es noch, oder es ging
/// schief — dann mit Grund und Knopf statt eines endlosen Ladekreises.
struct LadeStand: View {
    let fehler: String?
    let nochmal: () async -> Void

    var body: some View {
        if let fehler {
            ContentUnavailableView {
                Label("Nicht geladen", systemImage: "wifi.exclamationmark")
            } description: {
                Text(fehler)
            } actions: {
                ArbeitsKnopf("Nochmal versuchen") { await nochmal() }.buttonStyle(.glass)
            }
        } else {
            ProgressView()
        }
    }
}

/// Dasselbe als Zeile einer Liste.
struct LadeZeile: View {
    let fehler: String?
    let nochmal: () async -> Void

    var body: some View {
        if let fehler {
            VStack(alignment: .leading, spacing: 10) {
                Text(fehler).foregroundStyle(.secondary)
                ArbeitsKnopf("Nochmal versuchen") { await nochmal() }.buttonStyle(.borderless)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }
}

/// Schalter, der sofort umspringt und danach am Server speichert. Bis die
/// Antwort da ist, bleibt er in der neuen Stellung; lehnt der Server ab,
/// springt er auf den echten Stand zurück.
struct SofortSchalter<Inhalt: View>: View {
    private let an: Bool
    private let sichern: @MainActor (Bool) async -> Void
    private let inhalt: Inhalt
    @State private var gewollt: Bool?

    init(an: Bool, sichern: @escaping @MainActor (Bool) async -> Void, @ViewBuilder label: () -> Inhalt) {
        self.an = an
        self.sichern = sichern
        inhalt = label()
    }

    var body: some View {
        Toggle(isOn: Binding(get: { gewollt ?? an }, set: { neu in
            guard gewollt == nil else { return }
            gewollt = neu
            Task { @MainActor in
                await sichern(neu)
                gewollt = nil
            }
        })) { inhalt }
    }
}

extension SofortSchalter where Inhalt == Text {
    init(_ titel: String, an: Bool, sichern: @escaping @MainActor (Bool) async -> Void) {
        self.init(an: an, sichern: sichern) { Text(titel) }
    }
}

/// Beschriftung für Löschen und Stoppen: In Listen bliebe das Symbol sonst weiß.
struct RotesLabel: View {
    let titel: String
    let symbol: String

    init(_ titel: String, symbol: String) {
        self.titel = titel
        self.symbol = symbol
    }

    var body: some View {
        Label { Text(titel) } icon: { Image(systemName: symbol).foregroundStyle(.red) }
    }
}

/// Symbol dicht am Text. Listen rücken Beschriftungen sonst so weit ein,
/// als wären sie eigene Zeilen.
struct KompaktLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            configuration.icon
            configuration.title
        }
    }
}

extension LabelStyle where Self == KompaktLabel {
    static var kompakt: KompaktLabel { KompaktLabel() }
}

/// Kleine Kennzahl mit Beschriftung darunter.
struct Kennzahl: View {
    let wert: String
    let titel: String
    var farbe: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(wert)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(farbe)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .animation(.snappy, value: wert)
            Text(titel)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // VoiceOver liest „15 laufen“ als eine Aussage, nicht in zwei Teilen.
        .accessibilityElement(children: .combine)
    }
}

/// Geladene Plakate bleiben im Speicher. Sonst blitzt beim Rollen jedes Mal der Platzhalter auf.
@MainActor
private enum PlakatSpeicher {
    private static let bilder: NSCache<NSURL, UIImage> = {
        let speicher = NSCache<NSURL, UIImage>()
        speicher.totalCostLimit = 80 * 1024 * 1024
        return speicher
    }()

    static func bild(_ adresse: URL) -> UIImage? { bilder.object(forKey: adresse as NSURL) }

    static func laden(_ adresse: URL) async -> UIImage? {
        guard let (daten, _) = try? await URLSession.shared.data(from: adresse), let roh = UIImage(data: daten) else { return nil }
        let fertig = await roh.byPreparingForDisplay() ?? roh
        bilder.setObject(fertig, forKey: adresse as NSURL, cost: Int(fertig.size.width * fertig.scale * fertig.size.height * fertig.scale * 4))
        return fertig
    }
}

private struct PlakatBild: View {
    let adresse: URL
    @State private var geladen: UIImage?

    var body: some View {
        ZStack {
            if let bild = geladen ?? PlakatSpeicher.bild(adresse) {
                Image(uiImage: bild).resizable().scaledToFill().transition(.opacity)
            }
        }
        .task {
            guard PlakatSpeicher.bild(adresse) == nil, let neu = await PlakatSpeicher.laden(adresse) else { return }
            withAnimation(.easeOut(duration: 0.2)) { geladen = neu }
        }
    }
}

/// Film- oder Serienplakat im 2:3-Format. Ohne Bild (oder ohne Netz zu TMDB)
/// ein ruhiger Farbverlauf, der für jeden Titel gleich bleibt.
struct Plakat: View {
    let adresse: URL?
    let titel: String
    var serie = false
    var breite: CGFloat = 44
    var symbol: String?

    private static let verlaeufe: [(Color, Color)] = [
        (HubFarbe.akzent, HubFarbe.violett), (HubFarbe.tuerkis, HubFarbe.akzent), (HubFarbe.violett, HubFarbe.rot),
        (HubFarbe.bernstein, HubFarbe.rot), (HubFarbe.gruen, HubFarbe.tuerkis), (HubFarbe.akzent, HubFarbe.tuerkis),
    ]

    var body: some View {
        let form = RoundedRectangle(cornerRadius: max(6, breite * 0.12), style: .continuous)
        ZStack {
            platzhalter
            if let adresse { PlakatBild(adresse: adresse).id(adresse) }
        }
        .frame(width: breite, height: breite * 1.5)
        .clipShape(form)
        .overlay(form.strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .accessibilityHidden(true)
    }

    private var platzhalter: some View {
        // Stabil über App-Starts hinweg (hashValue ist es nicht).
        let summe = titel.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        let farben = Self.verlaeufe[summe % Self.verlaeufe.count]
        return LinearGradient(colors: [farben.0.opacity(0.85), farben.1.opacity(0.55)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                VStack(spacing: breite > 70 ? 8 : 0) {
                    Image(systemName: symbol ?? (serie ? "tv" : "film"))
                        .font(breite > 70 ? .title2 : .footnote)
                    if breite > 70 {
                        Text(titel)
                            .font(.caption.weight(.bold))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 8)
                    }
                }
                .foregroundStyle(.white.opacity(0.9))
            }
    }
}
